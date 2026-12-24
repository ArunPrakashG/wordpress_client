import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

/// The words the widgets show. Extend it to translate or rephrase them.
class WordpressStrings {
  /// The English words.
  const WordpressStrings();

  /// The first page did not load.
  String get loadFailed => 'Couldn’t load the posts';

  /// What to do about [loadFailed].
  String get loadFailedHint => 'Check your connection.';

  /// Loads again.
  String get tryAgain => 'Try again';

  /// The site has no posts.
  String get noPosts => 'No posts yet';

  /// Read aloud while the first page loads.
  String get loading => 'Loading posts';

  /// The title of the sign-in page.
  String signInTo(String appName) => 'Sign in to $appName';

  /// Opens the approval page of the site.
  String get continueInBrowser => 'Continue in the browser';

  /// Shows the fields for a name and an application password.
  String get usePassword => 'Use an application password';

  /// Goes back from the fields.
  String get useBrowser => 'Use the browser instead';

  /// Label of the name field.
  String get username => 'Username';

  /// Label of the password field.
  String get applicationPassword => 'Application password';

  /// Where to find an application password.
  String get applicationPasswordHint =>
      'Create one on your site, under Users, Profile.';

  /// Shows the password.
  String get showPassword => 'Show password';

  /// Hides the password.
  String get hidePassword => 'Hide password';

  /// Submits the fields.
  String get signIn => 'Sign in';

  /// Stops waiting for the browser.
  String get cancel => 'Cancel';

  /// Why a sign-in at [site] did not work.
  String signInProblem(SignInProblem problem, String site) => switch (problem) {
    SignInProblem.rejected => 'That name or password isn’t right.',
    SignInProblem.unreachable => 'Couldn’t reach $site.',
    SignInProblem.unsupported => '$site doesn’t allow apps to sign in.',
    SignInProblem.unsafe => '$site doesn’t have a secure connection.',
    SignInProblem.unknown => 'Couldn’t sign in. Try again.',
  };

  /// How long before [now] a post was published at [date].
  String age(DateTime date, DateTime now) {
    final passed = now.difference(date);
    if (passed.inHours < 1) {
      return passed.inMinutes < 1
          ? 'Just now'
          : _ago(passed.inMinutes, 'minute');
    }
    if (passed.inHours < 24) {
      return _ago(passed.inHours, 'hour');
    }
    return switch (passed.inDays) {
      1 => 'Yesterday',
      < 7 => _ago(passed.inDays, 'day'),
      < 30 => _ago(passed.inDays ~/ 7, 'week'),
      < 365 => _ago(passed.inDays ~/ 30, 'month'),
      _ => _ago(passed.inDays ~/ 365, 'year'),
    };
  }

  static String _ago(int count, String unit) =>
      '$count $unit${count == 1 ? '' : 's'} ago';
}
