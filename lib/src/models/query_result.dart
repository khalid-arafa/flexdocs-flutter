import 'api_response.dart';

/// Result of a collection query, including pagination metadata when the API
/// returns it.
///
/// The database route answers in three shapes depending on the caller:
/// a bare array (ordinary offset reads), `{docs, nextCursor}` (cursor reads),
/// and `{docs, totalCount, page, ipp, nextCursor}` (admin reads). [QueryResult]
/// normalises all of them so callers do not have to branch on the shape.
class QueryResult {
  /// The raw API response, for status/code/message access.
  final ApiResponse response;

  /// The documents returned by the query.
  final List<Map<String, dynamic>> docs;

  /// Total number of matching documents, when the API supplies it (admin).
  final int? totalCount;

  /// Current page number, when the API supplies it (admin).
  final int? page;

  /// Items per page, when the API supplies it (admin; API field `ipp`).
  final int? itemsPerPage;

  /// Token for the next page in cursor mode, or null when there is no next page.
  final String? nextCursor;

  const QueryResult({
    required this.response,
    required this.docs,
    this.totalCount,
    this.page,
    this.itemsPerPage,
    this.nextCursor,
  });

  /// Whether the request succeeded.
  bool get ok => response.ok;

  /// Failure message, or null on success.
  String? get error => response.error;

  /// Stable machine-readable error identifier, or null on success.
  String? get code => response.code;

  /// HTTP status, or 0 when the request never reached the server.
  int get status => response.status;

  factory QueryResult.fromResponse(ApiResponse response) {
    final data = response.data;
    var docs = const <Map<String, dynamic>>[];
    int? totalCount;
    int? page;
    int? itemsPerPage;
    String? nextCursor;

    if (data is List) {
      docs = _toDocs(data);
    } else if (data is Map) {
      final rawDocs = data['docs'] ?? data['data'];
      if (rawDocs is List) docs = _toDocs(rawDocs);
      totalCount = _asInt(data['totalCount']);
      page = _asInt(data['page']);
      itemsPerPage = _asInt(data['ipp']) ?? _asInt(data['limit']);
      nextCursor = data['nextCursor'] as String?;
    }

    return QueryResult(
      response: response,
      docs: docs,
      totalCount: totalCount,
      page: page,
      itemsPerPage: itemsPerPage,
      nextCursor: nextCursor,
    );
  }

  static List<Map<String, dynamic>> _toDocs(List raw) {
    return raw
        .map(
          (e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{},
        )
        .toList();
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  @override
  String toString() => 'QueryResult(ok: $ok, docs: ${docs.length})';
}
