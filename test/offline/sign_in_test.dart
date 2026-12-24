import 'package:test/test.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

import 'support.dart';

void main() {
  late MockWordpressAdapter adapter;
  var tokens = 0;

  setUp(() {
    tokens = 0;
    adapter = MockWordpressAdapter()
      ..on('POST', '/jwt-auth/v1/token', (_) {
        tokens++;
        return MockResponse(
          body: {'token': 'token-$tokens'},
          delay: const Duration(milliseconds: 20),
        );
      });
  });

  WordpressClient jwtClient() => makeClient(
        adapter,
        auth: WordpressAuth.basicJwt(user: 'admin', password: 'pass'),
      );

  test('parallel requests share one JWT sign-in', () async {
    adapter.reply(
      'POST',
      '/posts',
      const MockResponse(statusCode: 201, body: onePost),
    );
    final client = jwtClient();

    final responses = await Future.wait([
      for (var i = 0; i < 5; i++)
        client.posts.create(CreatePostRequest(title: '$i')),
    ]);

    expect(responses.map((r) => r.code), everyElement(201));
    expect(tokens, 1);
  });

  test('an expired JWT is renewed once for all requests, every time', () async {
    var valid = 'token-1';
    adapter.on('POST', '/posts', (req) {
      return req.headers['Authorization'] == 'Bearer $valid'
          ? const MockResponse(statusCode: 201, body: onePost)
          : MockResponse.wpError(statusCode: 401, code: 'jwt_auth_expired');
    });
    final client = jwtClient();

    Future<List<int>> createThree() async => [
          for (final r in await Future.wait([
            for (var i = 0; i < 3; i++)
              client.posts.create(CreatePostRequest(title: '$i')),
          ]))
            r.code,
        ];

    expect(await createThree(), everyElement(201));

    for (final next in ['token-2', 'token-3']) {
      valid = next;
      expect(await createThree(), everyElement(201));
      expect(client.hasValidDefaultAuthorization, isTrue);
    }
    expect(tokens, 3);
  });

  test('a rejected application password stays a 401', () async {
    adapter.reply(
      'POST',
      '/posts',
      MockResponse.wpError(statusCode: 401, code: 'incorrect_password'),
    );
    final client = makeClient(
      adapter,
      auth: WordpressAuth.appPassword(user: 'admin', appPassword: 'bad'),
    );

    for (var i = 0; i < 3; i++) {
      final response = await client.posts.create(CreatePostRequest(title: 'a'));
      expect(response.code, 401);
    }
    // Sending the same password again cannot help.
    expect(adapter.callCount(method: 'POST', path: '/posts'), 3);
  });

  test('the offline queue keeps its writes until the user signs in', () async {
    final queue = OfflineWriteQueue(store: MemoryWriteQueueStore());
    adapter.reply('POST', '/posts', MockResponse.connectionError());
    final client = makeClient(
      adapter,
      middlewares: [queue],
      auth: WordpressAuth.appPassword(user: 'admin', appPassword: 'revoked'),
    );
    await client.posts.create(CreatePostRequest(title: 'a'));

    adapter.reply(
      'POST',
      '/posts',
      MockResponse.wpError(statusCode: 401, code: 'incorrect_password'),
    );
    final result = await queue.flush(client);

    expect(result.rejected, isEmpty);
    expect(result.remaining, 1);
    expect(result.stoppedBy?.code, 401);
  });
}
