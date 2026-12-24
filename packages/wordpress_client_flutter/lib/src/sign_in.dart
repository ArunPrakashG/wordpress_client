import 'package:flutter/foundation.dart';
import 'package:wordpress_client/flutter.dart';

import 'session.dart';

/// Why a sign-in did not work.
enum SignInProblem {
  /// The site did not accept the name or the password.
  rejected,

  /// There was no answer, or no WordPress at the address.
  unreachable,

  /// The site has application passwords turned off.
  unsupported,

  /// The site would have received the password unencrypted, or on another host.
  unsafe,

  /// Anything else. See [SignInController.error].
  unknown,
}

/// The state of a sign-in screen. It draws nothing: any widget can show it.
class SignInController extends ChangeNotifier {
  /// Signs people in to [site] through [session].
  SignInController({
    required this.session,
    required this.site,
    required this.appName,
    required this.callback,
    required this.openBrowser,
    this.appId,
  });

  /// Receives the sign-in.
  final WordpressSession session;

  /// The address of the site, as a person would type it.
  final String site;

  /// What the approval page calls the app.
  final String appName;

  /// Where the site sends the user back to.
  final Uri callback;

  /// Shows the approval page.
  final OpenBrowser openBrowser;

  /// A UUID that groups the sign-ins of this app on the user's profile.
  final String? appId;

  bool _isBusy = false;
  SignInProblem? _problem;
  Object? _error;
  int _attempt = 0;
  bool _disposed = false;

  /// Whether a sign-in is under way.
  bool get isBusy => _isBusy;

  /// Why the last try did not work. Null when the user only changed their mind.
  SignInProblem? get problem => _problem;

  /// What was behind [problem], for a log: the exception or the failure.
  Object? get error => _error;

  /// Signs in on the site's approval page. Returns whether that worked.
  Future<bool> withBrowser() => _try(
    () => session.signInWithBrowser(
      site: site,
      appName: appName,
      callback: callback,
      openBrowser: openBrowser,
      appId: appId,
    ),
  );

  /// Signs in with an application password the user made on the site.
  Future<bool> withPassword(String username, String applicationPassword) =>
      _try(
        () => session.signIn(
          site: site,
          username: username.trim(),
          applicationPassword: applicationPassword.trim(),
        ),
      );

  /// Stops waiting, for a browser that never came back.
  void cancel() {
    _attempt++;
    _set(busy: false);
  }

  Future<bool> _try(Future<WordpressResponse<User>?> Function() signIn) async {
    if (_isBusy) {
      return false;
    }

    final attempt = ++_attempt;
    _set(busy: true);
    SignInProblem? problem;
    Object? error;
    try {
      switch (await signIn()) {
        case final WordpressFailureResponse<User> failure:
          error = failure;
          problem = switch (failure.code) {
            401 || 403 => SignInProblem.rejected,
            _ => SignInProblem.unreachable,
          };
        case null || WordpressSuccessResponse<User>():
      }
    } catch (e) {
      error = e;
      problem = switch (e) {
        UnsafeSiteException() => SignInProblem.unsafe,
        DiscoveryFailedException() => SignInProblem.unreachable,
        StateError() => SignInProblem.unsupported,
        _ => SignInProblem.unknown,
      };
    }

    if (attempt == _attempt) {
      _set(busy: false, problem: problem, error: error);
    }
    return session.isSignedIn;
  }

  void _set({required bool busy, SignInProblem? problem, Object? error}) {
    if (_disposed) {
      return;
    }
    _isBusy = busy;
    _problem = problem;
    _error = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
