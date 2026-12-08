import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flexdocs_flutter/src/storage_service.dart';
import 'package:flexdocs_flutter/src/api_client.dart';
import 'package:flexdocs_flutter/src/socket_service.dart';
import 'package:flexdocs_flutter/src/models/credentials.dart';

class MockHttpAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  ResponseBody Function(RequestOptions)? handler;

  void setResponse({int statusCode = 200, dynamic data = const {}}) {
    handler = (_) => ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (handler != null) return handler!(options);
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Credentials creds;
  late Dio dio;
  late MockHttpAdapter mockAdapter;
  late ApiClient apiClient;
  late SocketService socketService;
  late StorageService storage;

  setUp(() {
    creds = Credentials(
      baseUrl: 'https://api.example.com',
      projectCode: 'myproject',
      projectToken: 'token123',
    );
    dio = Dio();
    mockAdapter = MockHttpAdapter();
    dio.httpClientAdapter = mockAdapter;
    apiClient = ApiClient(credentials: creds, dio: dio);
    socketService = SocketService(credentials: creds);
    storage = StorageService(
      credentials: creds,
      apiClient: apiClient,
      socketService: socketService,
    );
  });

  group('StorageService getFileUrl', () {
    test('builds basic URL without a /files segment', () {
      final url = storage.getFileUrl(fileId: 'f1', filename: 'photo.jpg');
      expect(
        url,
        'https://api.example.com/projects/myproject/storage/f1/photo.jpg',
      );
    });

    test('includes a valid size parameter', () {
      final url = storage.getFileUrl(
        fileId: 'f1',
        filename: 'photo.jpg',
        size: 'medium',
      );
      expect(url, contains('?size=medium'));
    });

    test('rejects an unsupported size', () {
      expect(
        () => storage.getFileUrl(
          fileId: 'f1',
          filename: 'photo.jpg',
          size: '200x200',
        ),
        throwsArgumentError,
      );
    });

    test('includes token parameter', () {
      final url = storage.getFileUrl(
        fileId: 'f1',
        filename: 'photo.jpg',
        token: 'jwt123',
      );
      expect(url, contains('?token=jwt123'));
    });

    test('includes both size and token', () {
      final url = storage.getFileUrl(
        fileId: 'f1',
        filename: 'photo.jpg',
        size: 'small',
        token: 'jwt123',
      );
      expect(url, contains('size=small'));
      expect(url, contains('token=jwt123'));
    });
  });

  group('StorageService file operations', () {
    test('deleteFile sends DELETE to /storage/files/:id', () async {
      mockAdapter.setResponse(statusCode: 200, data: {'ok': true});

      final response = await storage.deleteFile(fileId: 'file123');
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'DELETE');
      expect(
        mockAdapter.requests.first.path,
        contains('/storage/files/file123'),
      );
    });

    test('updateFile sends PUT to /storage/files/:id with metadata', () async {
      mockAdapter.setResponse(statusCode: 200, data: {'ok': true});

      final response = await storage.updateFile(
        fileId: 'file123',
        name: 'renamed',
        isPublic: false,
      );
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'PUT');
      expect(
        mockAdapter.requests.first.path,
        contains('/storage/files/file123'),
      );
      final body = mockAdapter.requests.first.data as Map<String, dynamic>;
      expect(body['name'], 'renamed');
      expect(body['isPublic'], false);
    });

    test('updateFile rejects an empty update', () {
      expect(() => storage.updateFile(fileId: 'file123'), throwsArgumentError);
    });

    test('createSignedUrl calls the signed-url endpoint', () async {
      mockAdapter.setResponse(
        statusCode: 200,
        data: {'url': '/x', 'expires': 1},
      );

      final response = await storage.createSignedUrl(
        fileId: 'file123',
        size: 'small',
        ttl: 120,
      );
      expect(response.ok, isTrue);
      expect(
        mockAdapter.requests.first.path,
        contains('/storage/files/file123/signed-url'),
      );
      expect(mockAdapter.requests.first.queryParameters['size'], 'small');
      expect(mockAdapter.requests.first.queryParameters['ttl'], 120);
    });
  });

  group('StorageService bucket operations', () {
    test('createBucket sends POST to /storage/buckets', () async {
      mockAdapter.setResponse(
        statusCode: 201,
        data: {'_id': 'b1', 'name': 'Photos'},
      );

      final response = await storage.createBucket(
        name: 'Photos',
        description: 'Photo collection',
      );
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'POST');
      expect(mockAdapter.requests.first.path, contains('/storage/buckets'));
    });

    test('createBucket with parentId', () async {
      mockAdapter.setResponse(statusCode: 201, data: {'_id': 'b2'});

      await storage.createBucket(name: 'Sub', parentId: 'b1');
      final body = mockAdapter.requests.first.data as Map<String, dynamic>;
      expect(body['parentId'], 'b1');
    });

    test('updateBucket sends PUT to /storage/buckets/:id', () async {
      mockAdapter.setResponse(statusCode: 200, data: {'ok': true});

      final response = await storage.updateBucket(
        bucketId: 'b1',
        name: 'Updated Name',
      );
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'PUT');
      expect(mockAdapter.requests.first.path, contains('/storage/buckets/b1'));
    });

    test('deleteBucket sends DELETE to /storage/buckets/:id', () async {
      mockAdapter.setResponse(statusCode: 200, data: {'ok': true});

      final response = await storage.deleteBucket(bucketId: 'b1');
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'DELETE');
    });

    test('getBucketContent sends GET with query params', () async {
      mockAdapter.setResponse(
        statusCode: 200,
        data: {'totalCount': 0, 'content': []},
      );

      final response = await storage.getBucketContent(
        bucketId: 'b1',
        page: 2,
        ipp: 10,
      );
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'GET');
      expect(
        mockAdapter.requests.first.path,
        contains('/storage/buckets/b1/content'),
      );
    });

    test('getBucketContentResult parses totalCount and content', () async {
      mockAdapter.setResponse(
        statusCode: 200,
        data: {
          'totalCount': 2,
          'content': [
            {'_id': 'b2', 'name': 'Sub', 'type': 'bucket'},
            {'_id': 'f1', 'name': 'photo', 'type': 'file'},
          ],
        },
      );

      final result = await storage.getBucketContentResult(bucketId: 'b1');
      expect(result.ok, isTrue);
      expect(result.totalCount, 2);
      expect(result.buckets, hasLength(1));
      expect(result.files, hasLength(1));
    });
  });

  group('StorageService search', () {
    test('search sends POST to /storage/search', () async {
      mockAdapter.setResponse(statusCode: 200, data: {'results': []});

      final response = await storage.search(
        searchTerm: 'photo',
        bucketId: 'b1',
        page: 1,
        ipp: 20,
      );
      expect(response.ok, isTrue);
      expect(mockAdapter.requests.first.method, 'POST');
      expect(mockAdapter.requests.first.path, contains('/storage/search'));
    });
  });
}
