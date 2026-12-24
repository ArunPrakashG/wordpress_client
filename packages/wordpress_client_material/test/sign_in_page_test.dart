import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_material/wordpress_client_material.dart';

/// Answers without a site: a password is refused, the browser never returns.
class _Session extends WordpressSession {
  @override
  Future<WordpressResponse<User>> signIn({
    required String site,
    required String username,
    required String applicationPassword,
  }) async => throw UnsafeSiteException('$username:$applicationPassword');

  @override
  Future<WordpressResponse<User>?> signInWithBrowser({
    required String site,
    required String appName,
    required Uri callback,
    required OpenBrowser openBrowser,
    String? appId,
  }) => Completer<WordpressResponse<User>?>().future;
}

void main() {
  SignInController controller() {
    return SignInController(
      session: _Session(),
      site: 'example.com',
      appName: 'Allotment',
      callback: Uri.parse('allotment://signed-in'),
      openBrowser: (_, _) async => null,
    );
  }

  testWidgets('every part can be replaced', (tester) async {
    final signIn = controller();
    addTearDown(signIn.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SignInPage(
          controller: signIn,
          titleBuilder: (_) => const Text('my title'),
          fieldsBuilder: (_, username, password, submit) => Column(
            children: [
              TextField(key: const Key('name'), controller: username),
              TextField(key: const Key('password'), controller: password),
            ],
          ),
          problemBuilder: (_, problem) => Text('my ${problem.name}'),
          actionBuilder: (_, label, onPressed) =>
              ElevatedButton(onPressed: onPressed, child: Text('* $label')),
          otherBuilder: (_, label, onPressed) =>
              OutlinedButton(onPressed: onPressed, child: Text('- $label')),
        ),
      ),
    );
    expect(find.text('my title'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);

    await tester.tap(find.text('- Use an application password'));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('name')), 'sam');
    await tester.enterText(find.byKey(const Key('password')), 'abcd');
    await tester.tap(find.text('* Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('my unsafe'), findsOneWidget);
    // What was typed in the app's own fields is what was sent.
    expect('${signIn.error}', contains('sam:abcd'));
  });

  testWidgets("the app's theme decides on borders and sizes", (tester) async {
    final signIn = controller();
    addTearDown(signIn.dispose);
    Future<void> show(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: SignInPage(key: UniqueKey(), controller: signIn),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use an application password'));
      await tester.pumpAndSettle();
    }

    InputBorder? border() => tester
        .widget<TextField>(find.byType(TextField).first)
        .decoration
        ?.border;

    await show(ThemeData());
    expect(border(), isA<OutlineInputBorder>());
    expect(tester.getSize(find.byType(FilledButton)).height, 48);

    await show(
      ThemeData(
        inputDecorationTheme: const InputDecorationThemeData(
          border: UnderlineInputBorder(),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 60)),
        ),
      ),
    );
    expect(border(), isA<UnderlineInputBorder>());
    expect(tester.getSize(find.byType(FilledButton)).height, 60);
  });

  testWidgets('another page takes over while a sign-in is under way', (
    tester,
  ) async {
    final signIn = controller();
    addTearDown(signIn.dispose);
    await tester.pumpWidget(MaterialApp(home: SignInPage(controller: signIn)));
    await tester.tap(find.text('Continue in the browser'));
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: signIn,
          builder: (_, _) => Text(signIn.isBusy ? 'mine, busy' : 'mine, idle'),
        ),
      ),
    );
    expect(find.text('mine, busy'), findsOneWidget);
    signIn.cancel();
    await tester.pump();
    expect(find.text('mine, idle'), findsOneWidget);
  });
}
