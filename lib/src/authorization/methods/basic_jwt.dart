// ignore_for_file: constant_identifier_names

import 'dart:async';

import 'package:dio/dio.dart';

import '../../utilities/helpers.dart';
import '../../utilities/rest_root.dart';
import '../authorization_base.dart';
import 'useful_jwt.dart';

/// BasicJwtAuth implements JWT (JSON Web Token) authentication for WordPress APIs.
///
/// This class is based on the WordPress plugin https://github.com/Tmeister/wp-api-jwt-auth.
///
/// ### Usage Example:
///
/// ```dart
/// final auth = BasicJwtAuth(
///   userName: 'your_username',
///   password: 'your_password',
/// );
///
/// // Authorize the user
/// bool isAuthorized = await auth.authorize();
///
/// if (isAuthorized) {
///   print('Successfully authorized!');
///   // Use the auth object for subsequent API calls
/// } else {
///   print('Authorization failed.');
/// }
/// ```
///
/// ### Important Note:
///
/// This implementation relies on a WordPress plugin that is not actively maintained.
/// For a more robust and up-to-date JWT authentication, consider using [UsefulJwtAuth] instead.
final class BasicJwtAuth extends IAuthorization {
  /// Creates a new instance of BasicJwtAuth.
  ///
  /// [userName] and [password] are required for authentication.
  /// [events] is optional and can be used to handle authentication events.
  BasicJwtAuth({
    required super.userName,
    required super.password,
    super.events,
  });

  String? _encryptedAccessToken;
  bool _hasValidatedOnce = false;
  Dio? _client;

  /// Number of days until the token expires.
  static const int DAYS_UNTIL_TOKEN_EXPIRY = 3;

  /// Checks if the current authentication is valid.
  @override
  bool get isValidAuth => !isNullOrEmpty(_encryptedAccessToken);

  /// Authorizes the user with the provided credentials.
  ///
  /// Returns `true` if authorization is successful, `false` otherwise.
  ///
  /// Example:
  /// ```dart
  /// bool success = await auth.authorize();
  /// if (success) {
  ///   print('Authorization successful');
  /// } else {
  ///   print('Authorization failed');
  /// }
  /// ```
  @override
  Future<bool> authorize() async {
    if (isValidAuth) {
      return true;
    }

    if (_client == null) {
      return false;
    }

    final response = await _client!.post<dynamic>(
      _endpoint('token'),
      data: {
        'username': userName,
        'password': password,
      },
      options: Options(
        method: 'POST',
        contentType: 'application/x-www-form-urlencoded',
        validateStatus: _anyStatus,
      ),
    );

    if (response.statusCode != 200 || response.data is! Map) {
      return false;
    }

    events?.onResponse?.call(response.data);

    // The classic JWT plugin returns a top-level 'token' when successful.
    final token = response.data['token'] as String?;
    if (isNullOrEmpty(token)) {
      return false;
    }

    _encryptedAccessToken = token;

    return _hasValidatedOnce = !isNullOrEmpty(_encryptedAccessToken);
  }

  /// Drops the rejected token and signs in again.
  @override
  Future<bool> renewAuthorization() {
    _encryptedAccessToken = null;
    _hasValidatedOnce = false;

    return authorize();
  }

  /// The URL of a route of the JWT plugin, under the site's own REST root.
  String _endpoint(String route) =>
      restRoot(baseUrl, 'jwt-auth/v1/$route').toString();

  /// Lets error answers through, so that wrong credentials read as "not
  /// authorized" instead of throwing.
  static bool _anyStatus(int? status) => true;

  /// Checks if the user is currently authenticated.
  ///
  /// Returns `true` if the user is authenticated, `false` otherwise.
  ///
  /// Example:
  /// ```dart
  /// bool isAuth = await auth.isAuthenticated();
  /// print(isAuth ? 'User is authenticated' : 'User is not authenticated');
  /// ```
  @override
  Future<bool> isAuthenticated() async {
    if (_hasValidatedOnce && !isNullOrEmpty(_encryptedAccessToken)) {
      return true;
    }

    return false;
  }

  /// Validates the current authentication token.
  ///
  /// Returns `true` if the token is valid, `false` otherwise.
  ///
  /// Example:
  /// ```dart
  /// bool isValid = await auth.validate();
  /// print(isValid ? 'Token is valid' : 'Token is invalid');
  /// ```
  @override
  Future<bool> validate() async {
    if (_client == null || isNullOrEmpty(_encryptedAccessToken)) {
      return false;
    }

    final authUrl = await generateAuthUrl();
    final response = await _client!.post<dynamic>(
      _endpoint('token/validate'),
      options: Options(
        method: 'POST',
        validateStatus: _anyStatus,
        headers: <String, dynamic>{
          'Authorization': authUrl,
        },
      ),
    );

    if (response.statusCode != 200 || response.data == null) {
      return false;
    }

    events?.onResponse?.call(response.data);

    return _hasValidatedOnce =
        response.data is Map && response.data['code'] == 'jwt_auth_valid_token';
  }

  /// Generates an authentication URL with the current token.
  ///
  /// Returns the authentication URL as a string, or `null` if not authenticated.
  ///
  /// Example:
  /// ```dart
  /// String? authUrl = await auth.generateAuthUrl();
  /// if (authUrl != null) {
  ///   print('Auth URL: $authUrl');
  /// } else {
  ///   print('Not authenticated');
  /// }
  /// ```
  @override
  Future<String?> generateAuthUrl() async {
    if (!await isAuthenticated()) {
      return null;
    }

    return '$scheme $_encryptedAccessToken';
  }

  /// Sets the Dio client for making HTTP requests.
  ///
  /// This method is called internally to set up the HTTP client.
  @override
  void clientFactoryProvider(Dio client) {
    _client = client;
  }

  /// The authentication scheme used for this method (Bearer).
  @override
  String get scheme => 'Bearer';
}
