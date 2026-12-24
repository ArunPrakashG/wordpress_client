import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

import 'support.dart';

void main() {
  late MockWordpressAdapter adapter;

  setUp(() => adapter = MockWordpressAdapter());

  Future<String> find(String site) async => (await WordpressClient.findRestApi(
        site,
        dio: Dio()..httpClientAdapter = adapter,
      ))
          .toString();

  group('findRestApi', () {
    test('reads the Link header and never leaves https', () async {
      adapter.reply(
        'GET',
        RegExp(r'^/blog/a-post/$'),
        const MockResponse(
          body: '<html></html>',
          headers: {
            'link': '<http://example.com/blog/wp-json/>; '
                'rel="https://api.w.org/", <https://x.y>; rel="alternate"',
          },
        ),
      );

      expect(
        await find('example.com/blog/a-post/'),
        'https://example.com/blog/wp-json/wp/v2',
      );
    });

    test('reads the link in the HTML, with plain permalinks', () async {
      adapter.reply(
        'GET',
        RegExp(r'^/?$'),
        const MockResponse(
          body: "<link rel='https://api.w.org/' "
              "href='https://example.com/index.php?rest_route=/' />",
        ),
      );

      final base = Uri.parse(await find('https://example.com'));
      expect(base.queryParameters['rest_route'], '/wp/v2');
    });

    test('knows WordPress.com sites', () async {
      adapter.reply(
        'GET',
        RegExp(r'^/?$'),
        const MockResponse(
          body: '',
          headers: {
            'link': '<https://public-api.wordpress.com/wp-json/'
                '?rest_route=/sites/123>; rel="https://api.w.org/"',
          },
        ),
      );

      expect(
        await find('example.blog'),
        'https://public-api.wordpress.com/wp/v2/sites/123',
      );
    });

    test('falls back to /wp-json/ and reports a miss', () async {
      adapter.reply(
        'GET',
        RegExp(r'^/wp-json/$'),
        const MockResponse(
          body: {
            'namespaces': ['wp/v2'],
          },
        ),
      );

      expect(await find('example.com'), 'https://example.com/wp-json/wp/v2');
      await expectLater(
        find('example.com/not-wordpress'),
        throwsA(isA<DiscoveryFailedException>()),
      );
      await expectLater(find('mailto://'), throwsArgumentError);
    });
  });

  test('plain permalinks: requests use rest_route', () async {
    adapter.reply('GET', '/', const MockResponse(body: [onePost]));
    final client = makeClient(
      adapter,
      baseUrl: Uri.parse('https://example.com/blog/?rest_route=/wp/v2'),
    );

    final response = await client.posts.list(ListPostRequest(perPage: 7));

    expect(response.code, 200);
    final sent = adapter.requests.single.uri;
    expect(sent.path, '/blog/');
    expect(sent.queryParameters['rest_route'], '/wp/v2/posts');
    expect(sent.queryParameters['per_page'], '7');
    expect(client.siteUrl.toString(), startsWith('https://example.com/blog'));
  });

  test('a renamed REST prefix works for every namespace', () async {
    adapter
      ..reply('GET', '/api/wp/v2/posts', const MockResponse(body: [onePost]))
      ..reply(
        'GET',
        '/api/wp-abilities/v1/abilities',
        const MockResponse(body: []),
      );
    final client = makeClient(
      adapter,
      baseUrl: Uri.parse('https://example.com/api/wp/v2'),
      auth: WordpressAuth.appPassword(user: 'admin', appPassword: 'x'),
    );

    expect((await client.posts.list(ListPostRequest())).code, 200);
    expect((await client.abilities.list()).code, 200);
    expect(
      client.forNetworkSite(Uri.parse('/shop/')).baseUrl.toString(),
      'https://example.com/shop/api/wp/v2',
    );
  });

  test('a redirected delete is a failure that names the new address', () async {
    adapter.reply(
      'DELETE',
      '/posts/1',
      const MockResponse(
        statusCode: 301,
        headers: {'location': 'https://www.example.com/wp-json/wp/v2/posts/1'},
      ),
    );

    final response = await makeClient(
      adapter,
      auth: WordpressAuth.appPassword(user: 'admin', appPassword: 'x'),
    ).posts.deleteRaw(DeletePostRequest(id: 1));

    expect(response.isSuccessful, isFalse);
    expect(response.message, contains('www.example.com'));
  });

  test('a client made without a base URL works once it has one', () async {
    adapter.reply('GET', '/posts', const MockResponse(body: <dynamic>[]));

    final client = WordpressClient.generic(
      instance: Dio()..httpClientAdapter = adapter,
    )..reconfigure(baseUri: Uri.parse('https://example.com/wp-json/wp/v2'));

    expect((await client.posts.list(ListPostRequest())).code, 200);
  });
}
