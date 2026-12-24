import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// Opens [url] in the browser and completes with the address the site sent the
/// user back to, or with null when they closed the browser.
///
/// With the `flutter_web_auth_2` package:
///
/// ```dart
/// (url, callback) async => Uri.parse(
///   await FlutterWebAuth2.authenticate(
///     url: '$url',
///     callbackUrlScheme: callback.scheme,
///   ),
/// )
/// ```
typedef OpenBrowser = Future<Uri?> Function(Uri url, Uri callback);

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
    return _signIn(api, username, applicationPassword);
  }

  /// Signs in to [site] on the site's own approval page, so that nobody types
  /// a password into the app.
  ///
  /// The site sends the user back to [callback], an address your app handles,
  /// such as `myapp://signed-in`. [appName] is what the page and the user's
  /// profile call the app; [appId], a UUID, groups its sign-ins there.
  ///
  /// Returns null when the user declined or closed the browser. Throws like
  /// [signIn], a [StateError] when the site has application passwords turned
  /// off, and a [FormatException] when the answer is not from this sign-in.
  Future<WordpressResponse<User>?> signInWithBrowser({
    required String site,
    required String appName,
    required Uri callback,
    required OpenBrowser openBrowser,
    String? appId,
  }) async {
    final api = await WordpressClient.findRestApi(site);
    _checkSafe(site, api);

    final flow = AppPasswordFlow.fromDiscovery(
      await WordpressClient.discoverAndClose(api),
      appName: appName,
      // WordPress adds success=false to it when the user declines.
      successUrl: callback,
      appId: appId,
    );
    _checkSafe(site, flow.authorizationEndpoint);

    final Uri? answer;
    try {
      answer = await openBrowser(flow.authorizeUrl, callback);
    } on PlatformException catch (error) {
      if (error.code == 'CANCELED') {
        return null;
      }
      rethrow;
    }

    return switch (answer == null ? null : flow.parseCallback(answer)) {
      AppPasswordGranted(:final userLogin, :final password) => _signIn(
        api,
        userLogin,
        password,
      ),
      _ => null,
    };
  }

  Future<WordpressResponse<User>> _signIn(
    Uri api,
    String username,
    String applicationPassword,
  ) async {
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
