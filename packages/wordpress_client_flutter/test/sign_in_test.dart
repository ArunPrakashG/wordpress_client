import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

/// Signs in over real HTTP, at a server that answers like WordPress.
void main() {
  late HttpServer server;
  late String site;
  late _MemoryStore store;
  late WordpressSession session;
  var offersPasswords = true;

  setUp(() async {
    offersPasswords = true;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    site = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final response = request.response;
      final api = '$site/wp-json/';
      switch (request.uri.path) {
        case '/':
          response.headers
            ..contentType = ContentType.html
            ..add('Link', '<$api>; rel="https://api.w.org/"');
          response.write('<html></html>');
        case '/wp-json/' || '/wp-json':
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'name': 'Test',
              'description': '',
              'url': site,
              'home': site,
              'gmt_offset': 0,
              'timezone_string': '',
              'namespaces': ['wp/v2'],
              'authentication': offersPasswords
                  ? {
                      'application-passwords': {
                        'endpoints': {
                          'authorization':
                              '$site/wp-admin/authorize-application.php',
                        },
                      },
                    }
                  : <String, Object>{},
              'routes': <String, Object>{},
            }),
          );
        case '/wp-json/wp/v2/users/me':
          final wanted = base64Encode(utf8.encode('ann:abcd efgh'));
          response.headers.contentType = ContentType.json;
          if (request.headers.value('authorization') == 'Basic $wanted') {
            response.write(
              jsonEncode({'id': 1, 'name': 'Ann', 'slug': 'ann', 'link': site}),
            );
          } else {
            response.statusCode = 401;
            response.write(jsonEncode({'code': 'x', 'message': 'no'}));
          }
        default:
          response.statusCode = 404;
      }
      await response.close();
    });
    store = _MemoryStore();
    session = WordpressSession(store: store);
  });

  tearDown(() async {
    session.dispose();
    await server.close(force: true);
  });

  SignInController controller(OpenBrowser openBrowser) => SignInController(
    session: session,
    site: site,
    appName: 'Allotment',
    callback: Uri.parse('allotment://signed-in'),
    openBrowser: openBrowser,
  );

  Uri answer(Uri url, Map<String, String> values) {
    final back = Uri.parse(url.queryParameters['success_url']!);
    return back.replace(queryParameters: {...back.queryParameters, ...values});
  }

  test('the browser signs in and the sign-in is kept', () async {
    final signIn = controller((url, _) async {
      expect(url.path, '/wp-admin/authorize-application.php');
      return answer(url, {
        'site_url': site,
        'user_login': 'ann',
        'password': 'abcd efgh',
      });
    });
    expect(await signIn.withBrowser(), isTrue);
    expect(signIn.problem, isNull);

    final next = WordpressSession(store: store);
    expect(await next.restore(), isTrue);
    next.dispose();
  });

  test('changing your mind is not a problem', () async {
    for (final OpenBrowser browser in [
      (url, _) async => answer(url, {'success': 'false'}),
      (_, _) async => null,
      (_, _) => throw PlatformException(code: 'CANCELED'),
    ]) {
      final signIn = controller(browser);
      expect(await signIn.withBrowser(), isFalse);
      expect(signIn.problem, isNull);
      expect(signIn.isBusy, isFalse);
    }
    expect(store.value, isNull);
  });

  test('each problem has its name', () async {
    final forged = controller(
      (_, _) async =>
          Uri.parse('allotment://signed-in?state=x&user_login=eve&password=p'),
    );
    expect(await forged.withBrowser(), isFalse);
    expect(forged.problem, SignInProblem.unknown);

    expect(await forged.withPassword('ann', 'wrong'), isFalse);
    expect(forged.problem, SignInProblem.rejected);
    expect(store.value, isNull);

    offersPasswords = false;
    expect(await forged.withBrowser(), isFalse);
    expect(forged.problem, SignInProblem.unsupported);

    await server.close(force: true);
    expect(await forged.withPassword('ann', 'abcd efgh'), isFalse);
    expect(forged.problem, SignInProblem.unreachable);
  });
}

class _MemoryStore implements CredentialStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}
