import 'dart:async';

import 'models/credentials.dart';
import 'models/api_response.dart';
import 'models/query_options.dart';
import 'models/query_result.dart';
import 'models/collection_event.dart';
import 'models/flexdocs_exception.dart';
import 'api_client.dart';
import 'socket_service.dart';
import 'document_ref.dart';
import 'logger.dart';
import 'url_utils.dart';

/// Reference to a collection in FlexDocs with a fluent query builder.
///
/// All query methods return `this` for chaining:
/// ```dart
/// final results = await db.col('users')
///   .where('age', WhereFilter(isGreaterThan: 18))
///   .sort('createdAt', SortDirection.descending)
///   .limit(20)
///   .get();
/// ```
class CollectionRef {
  /// The API clamps/validates page size to this ceiling; sending more is a 400.
  static const int maxLimit = 500;

  final Credentials _credentials;
  final String _colPath;
  final ApiClient _apiClient;
  final SocketService _socketService;

  // Query state
  // ignore: prefer_final_fields
  Map<String, dynamic> _query = {};
  Map<String, int> _sort = {'createdAt': -1};
  dynamic _selectedFields;
  int _limit = 100;
  int _skip = 0;
  int? _page;
  int _itemsPerPage = 20;
  String? _cursor;
  bool _cursorMode = false;

  CollectionRef({
    required Credentials credentials,
    required String colPath,
    required ApiClient apiClient,
    required SocketService socketService,
  }) : _credentials = credentials,
       _colPath = _normalizePath(colPath),
       _apiClient = apiClient,
       _socketService = socketService;

  static String _normalizePath(String path) {
    var p = path;
    while (p.startsWith('/')) {
      p = p.substring(1);
    }
    while (p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  /// The API URL for this collection.
  String get url =>
      '/projects/${_credentials.projectCode}/db/${encodePath(_colPath)}';

  // ---------------------------------------------------------------------------
  // Query builder (fluent, returns this)
  // ---------------------------------------------------------------------------

  /// Add a filter condition using a field name and [WhereFilter].
  CollectionRef where(String field, WhereFilter filter) {
    _query[field] = filter.toFilterValue();
    return this;
  }

  /// Add a raw MongoDB-style filter map.
  ///
  /// Useful for `$and`, `$or`, and complex nested queries:
  /// ```dart
  /// col.whereRaw({'\$or': [{'role': 'admin'}, {'isMod': true}]});
  /// ```
  CollectionRef whereRaw(Map<String, dynamic> filter) {
    _query.addAll(filter);
    return this;
  }

  /// Set the sort order, replacing any previously configured sort.
  CollectionRef sort(String field, SortDirection direction) {
    _sort = {field: direction.value};
    return this;
  }

  /// Add another sort field without replacing the existing ones.
  ///
  /// The API accepts a multi-field sort map; use [sort] for the primary field
  /// and [orderBy] for tie-breakers:
  /// ```dart
  /// col.sort('createdAt', SortDirection.descending)
  ///    .orderBy('name', SortDirection.ascending);
  /// ```
  CollectionRef orderBy(String field, SortDirection direction) {
    _sort[field] = direction.value;
    return this;
  }

  /// Select specific fields to return.
  ///
  /// Accepts:
  /// - `Map<String, int>`: `{'name': 1, 'email': 1}`
  /// - `List<String>`: `['name', 'email']`
  /// - `String`: `'name email'` (space or comma separated)
  CollectionRef select(dynamic fields) {
    if (fields is Map) {
      _selectedFields = Map<String, int>.from(fields);
    } else if (fields is List) {
      final map = <String, int>{};
      for (final f in fields) {
        map[f.toString()] = 1;
      }
      _selectedFields = map;
    } else if (fields is String) {
      final parts = fields.split(RegExp(r'[,\s]+'));
      final map = <String, int>{};
      for (final f in parts) {
        if (f.isNotEmpty) map[f] = 1;
      }
      _selectedFields = map;
    }
    return this;
  }

  /// Set the maximum number of documents to return.
  ///
  /// Values are clamped to the API's supported range (1..[maxLimit]).
  CollectionRef limit(int count) {
    if (count < 1) {
      throw ArgumentError('Limit must be >= 1');
    }
    _limit = count > maxLimit ? maxLimit : count;
    return this;
  }

  /// Skip a number of documents (offset-based pagination).
  ///
  /// Setting skip clears any page-based pagination.
  CollectionRef skip(int count) {
    if (count < 0) {
      throw ArgumentError('Skip must be >= 0');
    }
    _skip = count;
    _page = null;
    return this;
  }

  /// Set page-based pagination.
  CollectionRef page(int pageNum, [int itemsPerPage = 20]) {
    if (pageNum < 1) {
      throw ArgumentError('Page number must be >= 1');
    }
    if (itemsPerPage < 1) {
      throw ArgumentError('Items per page must be >= 1');
    }
    _page = pageNum;
    _itemsPerPage = itemsPerPage > maxLimit ? maxLimit : itemsPerPage;
    return this;
  }

  /// Continue from a cursor returned by a previous [QueryResult.nextCursor].
  ///
  /// Switches this query into keyset (cursor) pagination.
  CollectionRef cursor(String cursor) {
    if (cursor.isEmpty) {
      throw ArgumentError('Cursor cannot be empty');
    }
    _cursor = cursor;
    _cursorMode = true;
    return this;
  }

  /// Request cursor pagination for the first page.
  ///
  /// The returned [QueryResult.nextCursor] carries the token for the next page.
  CollectionRef paginateByCursor() {
    _cursorMode = true;
    return this;
  }

  // ---------------------------------------------------------------------------
  // Query execution
  // ---------------------------------------------------------------------------

  /// Build the query body for API requests.
  ///
  /// The database route reads filters from `query` (not `filter`) and the page
  /// size from `limit` (not `ipp`); `filter`/`ipp` are only used by the
  /// update/delete-many and storage routes respectively.
  Map<String, dynamic> _buildQueryBody() {
    final body = <String, dynamic>{'sort': _sort};

    if (_query.isNotEmpty) {
      body['query'] = _query;
    }

    if (_selectedFields != null) {
      body['select'] = _selectedFields;
    }

    if (_cursorMode) {
      body['paginate'] = 'cursor';
      if (_cursor != null) body['cursor'] = _cursor;
    }

    if (_page != null) {
      body['page'] = _page;
      body['limit'] = _itemsPerPage;
    } else {
      body['limit'] = _limit;
      body['skip'] = _skip;
    }

    return body;
  }

  /// Execute the query and return matching documents.
  ///
  /// Throws the matching `FlexDocsException` when the request fails, so a
  /// denied or failed read can never be mistaken for a legitimately empty one.
  /// Use [getPage] when you need the raw status/metadata or prefer a
  /// non-throwing result.
  Future<List<dynamic>> get() async {
    final result = await getPage();
    if (!result.ok) {
      logger.warn('Failed to query collection $_colPath: ${result.error}');
      throw FlexDocsException.fromResponse(result.response);
    }
    return result.docs;
  }

  /// Execute the query and return a [QueryResult] with pagination metadata.
  ///
  /// Unlike [get], this never throws; inspect [QueryResult.ok].
  Future<QueryResult> getPage() async {
    final response = await _apiClient.post(url: url, data: _buildQueryBody());
    if (!response.ok) {
      logger.warn('Failed to query collection $_colPath: ${response.error}');
    }
    return QueryResult.fromResponse(response);
  }

  /// Add a new document to the collection.
  Future<ApiResponse> add(Map<String, dynamic> data) async {
    return _apiClient.post(url: '$url/add', data: data);
  }

  /// Update multiple documents matching the filter.
  ///
  /// The bulk route reads `filter`/`newData` from the body.
  Future<ApiResponse> updateMany({
    required Map<String, dynamic> filter,
    required Map<String, dynamic> newData,
  }) async {
    return _apiClient.put(
      url: url,
      data: {'filter': filter, 'newData': newData},
    );
  }

  /// Delete multiple documents matching the filter.
  ///
  /// The bulk route reads `filter` from the body.
  Future<ApiResponse> deleteMany({required Map<String, dynamic> filter}) async {
    return _apiClient.delete(url: url, data: {'filter': filter});
  }

  /// Get available filter fields for this collection.
  Future<ApiResponse> getFilters() async {
    return _apiClient.get(url: '$url/filters');
  }

  /// Get a [DocumentRef] for a document within this collection.
  DocumentRef doc(String docId) {
    return DocumentRef(
      credentials: _credentials,
      docPath: '$_colPath/$docId',
      apiClient: _apiClient,
      socketService: _socketService,
    );
  }

  /// Watch this collection for real-time changes.
  ///
  /// Returns a [Stream] that first emits the current data snapshot,
  /// then emits change events from the socket.
  Stream<CollectionChangeEvent> watch() {
    // Deliberately single-subscription, not .broadcast(). The snapshot above is
    // added after an async get(), and a broadcast controller drops events with
    // no listener attached — so any consumer that listens even one microtask
    // late silently loses the snapshot this method promises. A single-
    // subscription controller buffers it until someone listens.
    //
    // The cost is that a second listen() throws StateError. That is the
    // pre-existing behaviour, and a loud throw beats the alternative here:
    // making it broadcast also makes cancel-then-relisten hang forever, since
    // onCancel fires when the last listener leaves. Serving several widgets
    // from one watch() needs the last snapshot cached and replayed on listen —
    // a real feature, not a lifecycle fix.
    final controller = StreamController<CollectionChangeEvent>();
    StreamSubscription<CollectionChangeEvent>? subscription;
    var cancelled = false;

    // Assigned before the initial get() is awaited: a consumer that cancels
    // while that fetch is still in flight must still stop us subscribing.
    controller.onCancel = () {
      cancelled = true;
      subscription?.cancel();
      subscription = null;
    };

    // Fetch initial data
    get()
        .then((data) {
          if (cancelled || controller.isClosed) return;

          final docs = data
              .map(
                (e) => e is Map
                    ? Map<String, dynamic>.from(e)
                    : <String, dynamic>{},
              )
              .toList();
          controller.add(CollectionChangeEvent(data: docs));

          subscription = _socketService
              .watchCol(_colPath)
              .listen(
                (event) {
                  if (!controller.isClosed) controller.add(event);
                },
                onError: (Object error) {
                  if (!controller.isClosed) {
                    controller.add(
                      CollectionChangeEvent.error(error.toString()),
                    );
                  }
                },
                onDone: () {
                  if (!controller.isClosed) controller.close();
                },
              );
        })
        .catchError((Object error) {
          if (!controller.isClosed) {
            controller.add(CollectionChangeEvent.error(error.toString()));
            // Nothing was subscribed, so this stream has no further events to give.
            controller.close();
          }
        });

    return controller.stream;
  }
}
