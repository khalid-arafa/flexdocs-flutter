import 'models/credentials.dart';
import 'models/api_response.dart';
import 'models/upload_progress.dart';
import 'models/storage_models.dart';
import 'api_client.dart';
import 'socket_service.dart';
import 'custom_upload.dart';
import 'url_utils.dart';

/// Storage service for file uploads, downloads, and bucket management.
class StorageService {
  /// Image resize buckets the API understands. Any other `size` value is
  /// ignored by the server (it serves the original), so reject it here instead
  /// of silently producing an unresized image.
  static const List<String> validImageSizes = ['small', 'medium', 'large'];

  final Credentials _credentials;
  final ApiClient _apiClient;
  final SocketService _socketService;

  StorageService({
    required Credentials credentials,
    required ApiClient apiClient,
    required SocketService socketService,
  }) : _credentials = credentials,
       _apiClient = apiClient,
       _socketService = socketService;

  String get _baseUrl => '/projects/${_credentials.projectCode}/storage';

  // ---------------------------------------------------------------------------
  // File operations
  // ---------------------------------------------------------------------------

  /// Upload one or more files.
  ///
  /// Returns a [CustomUpload] handle for tracking progress and awaiting results.
  CustomUpload upload({
    required List<UploadFileInfo> files,
    String? bucketId,
    bool autoDispose = true,
  }) {
    return CustomUpload(
      socketService: _socketService,
      files: files,
      bucketId: bucketId,
      autoDispose: autoDispose,
    );
  }

  /// Delete a file by its ID.
  Future<ApiResponse> deleteFile({required String fileId}) async {
    return _apiClient.delete(
      url: '$_baseUrl/files/${encodePathSegment(fileId)}',
    );
  }

  /// Update a file's metadata (rename and/or toggle public access).
  Future<ApiResponse> updateFile({
    required String fileId,
    String? name,
    bool? isPublic,
  }) async {
    final data = <String, dynamic>{};
    if (name != null) data['name'] = name;
    if (isPublic != null) data['isPublic'] = isPublic;
    if (data.isEmpty) {
      throw ArgumentError('Nothing to update: provide name and/or isPublic');
    }
    return _apiClient.put(
      url: '$_baseUrl/files/${encodePathSegment(fileId)}',
      data: data,
    );
  }

  /// Build a public download URL for a file.
  ///
  /// The file-serve route is `/storage/:fileId/:filename` (no `/files`
  /// segment). [size] accepts `small`, `medium`, or `large`; anything else
  /// throws rather than silently serving the original. For a private file,
  /// pass a [token] (or use [createSignedUrl] from an admin context).
  String getFileUrl({
    required String fileId,
    required String filename,
    String? size,
    String? token,
  }) {
    if (size != null && !validImageSizes.contains(size)) {
      throw ArgumentError.value(
        size,
        'size',
        'Must be one of: ${validImageSizes.join(', ')}',
      );
    }

    final params = <String, String>{};
    if (size != null) params['size'] = size;
    if (token != null) params['token'] = token;

    final query = buildQueryString(params);
    final encodedId = encodePathSegment(fileId);
    final encodedName = encodePathSegment(filename);

    return '${_credentials.baseUrl}$_baseUrl/$encodedId/$encodedName$query';
  }

  /// Mint a short-lived signed download URL for a private file.
  ///
  /// Admin-only on the API. [size] accepts `small`, `medium`, or `large`;
  /// [ttl] is in seconds and the server clamps it to [60, 86400].
  Future<ApiResponse> createSignedUrl({
    required String fileId,
    String? size,
    int? ttl,
  }) {
    if (size != null && !validImageSizes.contains(size)) {
      throw ArgumentError.value(
        size,
        'size',
        'Must be one of: ${validImageSizes.join(', ')}',
      );
    }
    final params = <String, dynamic>{};
    if (size != null) params['size'] = size;
    if (ttl != null) params['ttl'] = ttl;

    return _apiClient.get(
      url: '$_baseUrl/files/${encodePathSegment(fileId)}/signed-url',
      queryParameters: params.isEmpty ? null : params,
    );
  }

  // ---------------------------------------------------------------------------
  // Bucket operations
  // ---------------------------------------------------------------------------

  /// Create a new storage bucket.
  Future<ApiResponse> createBucket({
    required String name,
    String? description,
    String? parentId,
  }) async {
    final data = <String, dynamic>{'name': name};
    if (description != null) data['description'] = description;
    if (parentId != null) data['parentId'] = parentId;

    return _apiClient.post(url: '$_baseUrl/buckets', data: data);
  }

  /// Update a bucket's metadata.
  Future<ApiResponse> updateBucket({
    required String bucketId,
    String? name,
    String? description,
  }) async {
    final data = <String, dynamic>{};
    if (name != null) data['name'] = name;
    if (description != null) data['description'] = description;

    return _apiClient.put(
      url: '$_baseUrl/buckets/${encodePathSegment(bucketId)}',
      data: data,
    );
  }

  /// Delete a bucket and its contents.
  Future<ApiResponse> deleteBucket({required String bucketId}) async {
    return _apiClient.delete(
      url: '$_baseUrl/buckets/${encodePathSegment(bucketId)}',
    );
  }

  /// Get the contents of a bucket (files and sub-buckets).
  ///
  /// Storage pagination uses the API's `page`/`ipp` query parameters.
  Future<ApiResponse> getBucketContent({
    required String bucketId,
    int? page,
    int? ipp,
  }) async {
    final params = <String, dynamic>{};
    if (page != null) params['page'] = page;
    if (ipp != null) params['ipp'] = ipp;

    return _apiClient.get(
      url: '$_baseUrl/buckets/${encodePathSegment(bucketId)}/content',
      queryParameters: params.isNotEmpty ? params : null,
    );
  }

  /// Get bucket contents as a typed [StorageContentResult].
  Future<StorageContentResult> getBucketContentResult({
    required String bucketId,
    int? page,
    int? ipp,
  }) async {
    final response = await getBucketContent(
      bucketId: bucketId,
      page: page,
      ipp: ipp,
    );
    return StorageContentResult.fromResponse(response);
  }

  /// Search for files and buckets.
  Future<ApiResponse> search({
    required String searchTerm,
    String? bucketId,
    int? page,
    int? ipp,
  }) async {
    final data = <String, dynamic>{'searchTerm': searchTerm};
    if (bucketId != null) data['bucketId'] = bucketId;
    if (page != null) data['page'] = page;
    if (ipp != null) data['ipp'] = ipp;

    return _apiClient.post(url: '$_baseUrl/search', data: data);
  }

  /// Search for files and buckets as a typed [StorageContentResult].
  Future<StorageContentResult> searchResult({
    required String searchTerm,
    String? bucketId,
    int? page,
    int? ipp,
  }) async {
    final response = await search(
      searchTerm: searchTerm,
      bucketId: bucketId,
      page: page,
      ipp: ipp,
    );
    return StorageContentResult.fromResponse(response);
  }
}
