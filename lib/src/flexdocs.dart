import 'models/credentials.dart';
import 'models/service_options.dart';
import 'models/api_client_options.dart';
import 'models/socket_options.dart';
import 'api_client.dart';
import 'socket_service.dart';
import 'db_service.dart';
import 'auth_service.dart';
import 'storage_service.dart';
import 'logger.dart';

/// Main entry point for the FlexDocs Flutter SDK.
///
/// Services are cached per set of [Credentials], so a single app can talk to
/// more than one FlexDocs project without the projects sharing — or overwriting
/// — each other's client, socket, or services:
/// ```dart
/// final dbA = FlexDocs.getDatabase(credsA);
/// final dbB = FlexDocs.getDatabase(credsB);
///
/// // Connect every cached socket, or just one project's:
/// await FlexDocs.connect();
/// await FlexDocs.connect(credsA);
///
/// // Clean up when done
/// FlexDocs.dispose();
/// ```
///
/// [ServiceOptions] are applied the first time a set of credentials is seen;
/// later calls with the same credentials reuse the existing services.
class FlexDocs {
  FlexDocs._();

  static final Map<Credentials, _ClientBundle> _clients = {};

  static _ClientBundle _bundleFor(Credentials creds, ServiceOptions? options) {
    return _clients.putIfAbsent(creds, () => _ClientBundle(creds, options));
  }

  /// Get the Database service for [creds].
  static DbService getDatabase(Credentials creds, {ServiceOptions? options}) {
    return _bundleFor(creds, options).db;
  }

  /// Get the Auth service for [creds].
  static AuthService getAuth(Credentials creds, {ServiceOptions? options}) {
    return _bundleFor(creds, options).auth;
  }

  /// Get the Storage service for [creds].
  static StorageService getStorage(
    Credentials creds, {
    ServiceOptions? options,
  }) {
    return _bundleFor(creds, options).storage;
  }

  /// Connect real-time sockets.
  ///
  /// With [creds], connects only that project's socket. Without it, connects
  /// every project that has services cached.
  static Future<void> connect([Credentials? creds]) async {
    if (creds != null) {
      await _clients[creds]?.socket.connect();
      return;
    }
    for (final bundle in _clients.values) {
      await bundle.socket.connect();
    }
  }

  /// Whether any cached project's socket is currently connected.
  static bool get isConnected =>
      _clients.values.any((bundle) => bundle.socket.isConnected);

  /// Dispose every cached client and close all sockets.
  static void dispose() {
    for (final bundle in _clients.values) {
      bundle.socket.close();
    }
    _clients.clear();
    logger.info('FlexDocs disposed');
  }

  /// Dispose a single project's client, leaving the others untouched.
  static void disposeClient(Credentials creds) {
    final bundle = _clients.remove(creds);
    bundle?.socket.close();
  }
}

/// The API client, socket, and services that belong to one set of credentials.
class _ClientBundle {
  final Credentials credentials;
  final ApiClient apiClient;
  final SocketService socket;

  late final DbService db = DbService(
    credentials: credentials,
    apiClient: apiClient,
    socketService: socket,
  );

  late final AuthService auth = AuthService(
    credentials: credentials,
    apiClient: apiClient,
  );

  late final StorageService storage = StorageService(
    credentials: credentials,
    apiClient: apiClient,
    socketService: socket,
  );

  _ClientBundle(this.credentials, ServiceOptions? options)
    : apiClient = ApiClient(
        credentials: credentials,
        options: options?.apiOptions ?? const ApiClientOptions(),
      ),
      socket = SocketService(
        credentials: credentials,
        options: options?.socketOptions ?? const SocketServiceOptions(),
      );
}
