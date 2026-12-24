import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

import 'post_tiles.dart';
import 'strings.dart';

/// Draws the fields for a name and an application password. [submit] signs in.
typedef SignInFieldsBuilder = Widget Function(
  BuildContext context,
  TextEditingController username,
  TextEditingController password,
  VoidCallback submit,
);

/// Draws a button of the sign-in page. [onPressed] is null while it has nothing
/// to do.
typedef SignInButtonBuilder = Widget Function(
  BuildContext context,
  String label,
  VoidCallback? onPressed,
);

/// A sign-in page: the browser first, a name and an application password for
/// those who have one.
///
/// Every part has a builder. For another layout, draw your own page on the same
/// [SignInController].
///
/// Listen to the [WordpressSession] to leave the page once someone is signed
/// in.
class SignInPage extends StatefulWidget {
  /// Shows [controller].
  const SignInPage({
    required this.controller,
    this.icon,
    this.strings = const WordpressStrings(),
    this.titleBuilder,
    this.fieldsBuilder,
    this.problemBuilder,
    this.actionBuilder,
    this.otherBuilder,
    super.key,
  });

  /// The state of the sign-in. Dispose it where you made it.
  final SignInController controller;

  /// The icon of the app, shown at 96 by 96.
  final Widget? icon;

  /// The words.
  final WordpressStrings strings;

  /// Replaces the icon and the title.
  final WidgetBuilder? titleBuilder;

  /// Replaces the fields for a name and an application password.
  final SignInFieldsBuilder? fieldsBuilder;

  /// Replaces the line that says why a sign-in did not work.
  final Widget Function(BuildContext context, SignInProblem problem)?
  problemBuilder;

  /// Replaces the main button. [SignInController.isBusy] tells whether it is
  /// waiting.
  final SignInButtonBuilder? actionBuilder;

  /// Replaces the button below it, which changes the way to sign in or cancels.
  final SignInButtonBuilder? otherBuilder;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _byPassword = false;
  bool _hidden = true;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_username.text.trim().isNotEmpty && _password.text.trim().isNotEmpty) {
      widget.controller.withPassword(_username.text, _password.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: CustomScrollView(
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
                    child: ListenableBuilder(
                      listenable: widget.controller,
                      builder: (context, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child:
                                widget.titleBuilder?.call(context) ??
                                _title(context),
                          ),
                          if (_byPassword) ...[
                            widget.fieldsBuilder?.call(
                                  context,
                                  _username,
                                  _password,
                                  _submit,
                                ) ??
                                _fields(context),
                            const SizedBox(height: 24),
                          ],
                          ..._problem(context),
                          _action(context),
                          const SizedBox(height: 8),
                          _other(context),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.icon case final icon?) ...[
            SizedBox.square(dimension: 96, child: icon),
            const SizedBox(height: 20),
          ],
          Semantics(
            header: true,
            child: Text(
              widget.strings.signInTo(widget.controller.appName),
              textAlign: TextAlign.center,
              style: strong(Theme.of(context).textTheme.headlineMedium),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fields(BuildContext context) {
    final strings = widget.strings;
    // The app's own border, if its theme has one.
    final border =
        Theme.of(context).inputDecorationTheme.border ??
        const OutlineInputBorder();
    return AutofillGroup(
      child: Column(
        children: [
          TextField(
            controller: _username,
            enabled: !widget.controller.isBusy,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(
              labelText: strings.username,
              border: border,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            enabled: !widget.controller.isBusy,
            autocorrect: false,
            enableSuggestions: false,
            obscureText: _hidden,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: strings.applicationPassword,
              helperText: strings.applicationPasswordHint,
              helperMaxLines: 3,
              border: border,
              suffixIcon: IconButton(
                onPressed: () => setState(() => _hidden = !_hidden),
                tooltip: _hidden ? strings.showPassword : strings.hidePassword,
                icon: Icon(
                  _hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _problem(BuildContext context) {
    final problem = widget.controller.problem;
    if (problem == null) {
      return const [];
    }
    final theme = Theme.of(context);
    return [
      Semantics(
        liveRegion: true,
        child:
            widget.problemBuilder?.call(context, problem) ??
            Text(
              widget.strings.signInProblem(problem, widget.controller.site),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
      ),
      const SizedBox(height: 16),
    ];
  }

  Widget _action(BuildContext context) {
    final busy = widget.controller.isBusy;
    final label = _byPassword
        ? widget.strings.signIn
        : widget.strings.continueInBrowser;
    final onPressed = busy
        ? null
        : _byPassword
        ? _submit
        : widget.controller.withBrowser;
    if (widget.actionBuilder case final builder?) {
      return builder(context, label, onPressed);
    }
    return FilledButton(
      style: _tall(FilledButtonTheme.of(context).style),
      onPressed: onPressed,
      child: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }

  Widget _other(BuildContext context) {
    final busy = widget.controller.isBusy;
    final label = busy
        ? widget.strings.cancel
        : _byPassword
        ? widget.strings.useBrowser
        : widget.strings.usePassword;
    void onPressed() => busy
        ? widget.controller.cancel()
        : setState(() => _byPassword = !_byPassword);
    return widget.otherBuilder?.call(context, label, onPressed) ??
        TextButton(
          style: _tall(TextButtonTheme.of(context).style),
          onPressed: onPressed,
          child: Text(label),
        );
  }

  /// 48 high, unless the theme of the app sets a size.
  ButtonStyle? _tall(ButtonStyle? theme) => theme?.minimumSize == null
      ? const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(64, 48)))
      : null;
}
