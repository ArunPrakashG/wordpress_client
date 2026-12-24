import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:wordpress_client/flutter.dart';

/// Where [WordpressSession] keeps the sign-in between app starts.
abstract interface class CredentialStore {
  /// What [write] saved, or null.
  Future<String?> read();

  /// Saves [value], replacing what was there.
  Future<void> write(String value);

  /// Forgets what was saved.
  Future<void> delete();
}

/// Keeps the sign-in in the Keychain (iOS, macOS), the Keystore (Android) or
/// what the platform has like it.
final class SecureCredentialStore implements CredentialStore {
  /// Uses [key] in [storage]. Apps that hold several sign-ins need a key each.
  const SecureCredentialStore({
    this.key = 'wordpress_client.session',
    this.storage = const FlutterSecureStorage(),
  });

  /// The name the sign-in is saved under.
  final String key;

  /// The storage it is saved in.
  final FlutterSecureStorage storage;

  @override
  Future<String?> read() => storage.read(key: key);

  @override
  Future<void> write(String value) => storage.write(key: key, value: value);

  @override
  Future<void> delete() => storage.delete(key: key);
}

/// Thrown by [WordpressSession.signIn] when sending the password would not be
/// safe.
final class UnsafeSiteException implements Exception {
  /// Creates an exception that says why in [message].
  const UnsafeSiteException(this.message);

  /// The reason, for developers.
  final String message;

  @override
  String toString() => 'UnsafeSiteException: $message';
}

/// Signs a person in to their site with an application password, and keeps
/// them signed in between app starts.
class WordpressSession extends ChangeNotifier {
  /// Creates a session that is signed out until [restore] or [signIn].
  ///
  /// [bootstrapper] sets up every client the session makes (cache, retries).
  /// The session adds the sign-in itself.
  WordpressSession({
    this.store = const SecureCredentialStore(),
    BootstrapBuilder Function(BootstrapBuilder builder)? bootstrapper,
  }) : _bootstrapper = bootstrapper;

  /// Where the sign-in is kept.
  final CredentialStore store;

  final BootstrapBuilder Function(BootstrapBuilder builder)? _bootstrapper;

  WordpressClient? _client;

  /// The client of the signed-in user, or null when signed out.
  WordpressClient? get client => _client;

  /// Whether someone is signed in.
  bool get isSignedIn => _client != null;

  /// Signs in with what was saved, without a request. Returns whether there
  /// was anything.
  Future<bool> restore() async {
    final saved = await store.read();
    if (saved == null) {
      return false;
    }

    try {
      final {
        'api': String api,
        'user': String user,
        'password': String password,
      } = jsonDecode(saved) as Map<String, dynamic>;
      _use(_connect(Uri.parse(api), user, password));
      return true;
    } catch (_) {
      // Saved by something else, or damaged.
      await store.delete();
      return false;
    }
  }

  /// Signs in to [site], an address as a person would type it, and saves the
  /// sign-in when the site accepts it.
  ///
  /// Returns the site's answer: the user, or a failure whose code is 401 when
  /// the name or password is wrong. Throws a [DiscoveryFailedException] when
  /// there is no WordPress at [site], and an [UnsafeSiteException] rather than
  /// send the password unencrypted or to another host.
  Future<WordpressResponse<User>> signIn({
    required String site,
    required String username,
    required String applicationPassword,
  }) async {
    final api = await WordpressClient.findRestApi(site);
    _checkSafe(site, api);

    final client = _connect(api, username, applicationPassword);
    final WordpressResponse<User> response;
    try {
      response = await client.me.retrieve(RetrieveMeRequest());
      if (response is WordpressSuccessResponse<User>) {
        await store.write(
          jsonEncode({
            'api': '$api',
            'user': username,
            'password': applicationPassword,
          }),
        );
      }
    } catch (_) {
      client.dispose();
      rethrow;
    }

    if (response is WordpressSuccessResponse<User>) {
      _use(client);
    } else {
      client.dispose();
    }
    return response;
  }

  /// Signs out on this device. The application password itself stays valid
  /// until it is revoked on the site.
  Future<void> signOut() async {
    await store.delete();
    _use(null);
  }

  WordpressClient _connect(Uri api, String user, String password) {
    return WordpressClient(
      baseUrl: api,
      bootstrapper: (builder) => (_bootstrapper?.call(builder) ?? builder)
          .withDefaultAuthorization(
            WordpressAuth.appPassword(user: user, appPassword: password),
          )
          .build(),
    );
  }

  void _use(WordpressClient? client) {
    final old = _client;
    _client = client;
    old?.dispose();
    notifyListeners();
  }

  static void _checkSafe(String site, Uri api) {
    const local = {'localhost', '127.0.0.1', '10.0.2.2', '::1'};
    if (api.scheme != 'https' && !local.contains(api.host)) {
      throw UnsafeSiteException('${api.host} does not use https');
    }

    String bare(String host) =>
        host.startsWith('www.') ? host.substring(4) : host;
    final typed = Uri.parse(site.contains('://') ? site : 'https://$site');
    if (bare(typed.host.toLowerCase()) != bare(api.host.toLowerCase())) {
      throw UnsafeSiteException(
        '${typed.host} keeps its API on another host, ${api.host}',
      );
    }
  }

  @override
  void dispose() {
    _client?.dispose();
    super.dispose();
  }
}
