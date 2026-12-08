import 'api_response.dart';

/// Information about a storage bucket.
class BucketInfo {
  final String? id;
  final String? name;
  final String? description;
  final String? parentId;
  final Map<String, dynamic> raw;

  const BucketInfo({
    this.id,
    this.name,
    this.description,
    this.parentId,
    this.raw = const {},
  });

  factory BucketInfo.fromJson(Map<String, dynamic> json) {
    return BucketInfo(
      id: json['_id'] as String? ?? json['id'] as String?,
      name: json['name'] as String?,
      description: json['description'] as String?,
      parentId: json['parentId'] as String?,
      raw: json,
    );
  }

  @override
  String toString() => 'BucketInfo(id: $id, name: $name)';
}

/// Information about a stored file.
///
/// Note that the API stores `type: "file"` as a document kind, not a MIME
/// type; that field is exposed as [kind]. A MIME type is only populated when
/// the response actually carries `mimeType`.
class FileInfo {
  final String? id;
  final String? name;
  final String? url;
  final int? size;

  /// MIME type, when the response supplies one (`mimeType`).
  final String? mimeType;

  final String? bucketId;

  /// The API document `type` field, e.g. `"file"`.
  final String? kind;

  /// File extension without the dot, e.g. `"jpg"`.
  final String? ext;

  /// Whether the file is publicly readable.
  final bool? isPublic;

  final String? dir;
  final String? uploadedBy;
  final Map<String, dynamic> raw;

  const FileInfo({
    this.id,
    this.name,
    this.url,
    this.size,
    this.mimeType,
    this.bucketId,
    this.kind,
    this.ext,
    this.isPublic,
    this.dir,
    this.uploadedBy,
    this.raw = const {},
  });

  factory FileInfo.fromJson(Map<String, dynamic> json) {
    return FileInfo(
      id: json['_id'] as String? ?? json['id'] as String?,
      name: json['name'] as String? ?? json['filename'] as String?,
      url: json['url'] as String?,
      size: _asInt(json['size']),
      mimeType: json['mimeType'] as String?,
      bucketId: json['bucketId'] as String?,
      kind: json['type'] as String?,
      ext: json['ext'] as String?,
      isPublic: json['isPublic'] as bool?,
      dir: json['dir'] as String?,
      uploadedBy: json['uploadedBy'] as String?,
      raw: json,
    );
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  @override
  String toString() => 'FileInfo(id: $id, name: $name)';
}

/// Result of a bucket listing or storage search.
///
/// The API returns `{totalCount, content}` where `content` is a mixed list of
/// bucket and file documents (distinguish them with their `type` field).
class StorageContentResult {
  /// The raw API response, for status/code/message access.
  final ApiResponse response;

  /// Total number of matching entries (buckets + files).
  final int totalCount;

  /// Bucket and file documents, in API order.
  final List<Map<String, dynamic>> content;

  const StorageContentResult({
    required this.response,
    required this.totalCount,
    required this.content,
  });

  bool get ok => response.ok;
  String? get error => response.error;
  String? get code => response.code;
  int get status => response.status;

  /// Entries whose API `type` is `"bucket"`.
  List<Map<String, dynamic>> get buckets =>
      content.where((e) => e['type'] == 'bucket').toList();

  /// Entries whose API `type` is `"file"`.
  List<Map<String, dynamic>> get files =>
      content.where((e) => e['type'] == 'file').toList();

  factory StorageContentResult.fromResponse(ApiResponse response) {
    final data = response.data;
    var totalCount = 0;
    var content = const <Map<String, dynamic>>[];

    if (data is Map) {
      totalCount = FileInfo._asInt(data['totalCount']) ?? 0;
      final raw = data['content'];
      if (raw is List) {
        content = raw
            .map(
              (e) =>
                  e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{},
            )
            .toList();
      }
    }

    return StorageContentResult(
      response: response,
      totalCount: totalCount,
      content: content,
    );
  }

  @override
  String toString() =>
      'StorageContentResult(ok: $ok, totalCount: $totalCount, '
      'content: ${content.length})';
}
