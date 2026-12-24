import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:wordpress_client/src/utilities/helpers.dart';
import 'package:wordpress_client/wordpress_client.dart';

void main() {
  test('dates are read as DateTime.parse reads them', () {
    final random = Random(1);
    String two(int max) => '${random.nextInt(max)}'.padLeft(2, '0');
    final samples = [
      for (var i = 0; i < 2000; i++)
        [
          '${1900 + random.nextInt(300)}-${two(14)}-${two(33)}',
          '${two(26)}:${two(62)}:${two(62)}',
        ].join('T'),
      '0000-00-00T00:00:00',
      '2026-01-02 03:04:05',
      '2026-01-02T03:04:05Z',
      '2026-01-02T03:04:05.123',
      '2026-01-02T03:04:05+05:30',
      '2026-01-02',
      '2026-0x-02T03:04:05',
      '-026-01-02T03:04:05',
      'not a date at all!!',
      '',
    ];

    for (final text in samples) {
      final expected = DateTime.tryParse(text);
      expect(parseDateIfNotNull(text), expected, reason: text);

      final gmt = expected == null || expected.isUtc || text.length != 19
          ? null
          : DateTime.tryParse('${text}Z');
      if (gmt != null) {
        expect(parseGmtDateIfNotNull(text), gmt, reason: text);
      }
    }
  });

  group('listAll', () {
    late HttpServer server;
    late WordpressClient client;
    late List<int> asked;
    late int most;

    Future<void> serve({required int pages, int? failing}) async {
      asked = [];
      most = 0;
      var running = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final page = int.parse(request.uri.queryParameters['page']!);
        asked.add(page);
        most = max(most, ++running);
        // Later pages answer first.
        await Future<void>.delayed(Duration(milliseconds: 60 - page * 5));
        running--;
        request.response
          ..statusCode = page == failing ? 500 : 200
          ..headers.contentType = ContentType.json
          ..headers.set('X-WP-TotalPages', '$pages')
          ..write('[{"id": $page}]');
        await request.response.close();
      });
      client = WordpressClient(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}/wp-json/wp/v2'),
      );
    }

    tearDown(() => server.close(force: true));

    test('fetches a few pages at a time and keeps the order', () async {
      await serve(pages: 9);
      final all = await client.posts.listAll(ListPostRequest(), perPage: 1);

      expect(all.dataOrThrow().map((p) => p.id), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
      expect(asked, hasLength(9));
      expect(most, 4);
    });

    test('asks for no page that maxItems does not need', () async {
      await serve(pages: 9);
      final all = await client.posts
          .listAll(ListPostRequest(), perPage: 1, maxItems: 3);

      expect(all.dataOrThrow().map((p) => p.id), [1, 2, 3]);
      expect(asked, hasLength(3));
    });

    test('returns the first page that failed', () async {
      await serve(pages: 9, failing: 3);
      final all = await client.posts.listAll(ListPostRequest(), perPage: 1);

      expect(all.code, 500);
    });

    test('listPages stays lazy', () async {
      await serve(pages: 9);
      await client.posts.listPages(ListPostRequest(), perPage: 1).take(2).last;

      expect(asked, [1, 2]);
    });
  });

  group('connections', () {
    const answer = 'HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n'
        'content-length: 2\r\n';
    late ServerSocket server;
    late int connections;
    late int requests;

    /// Answers one request per connection, then drops it on the next one.
    Future<WordpressClient> serve({String headers = ''}) async {
      connections = requests = 0;
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        connections++;
        var answered = false;
        socket.listen(
          (bytes) {
            // The body of a write may come as a chunk of its own.
            if (!String.fromCharCodes(bytes).contains('HTTP/1.1\r\n')) {
              return;
            }

            requests++;
            if (answered) {
              socket.destroy();
              return;
            }
            answered = true;
            socket.write('$answer$headers\r\n[]');
          },
          onError: (Object _) {},
        );
      });

      return WordpressClient(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}/wp-json/wp/v2'),
        bootstrapper: (b) => b
            .withDefaultAuthorization(
              WordpressAuth.appPassword(user: 'a', appPassword: 'b'),
            )
            .build(),
      );
    }

    tearDown(() => server.close());

    test('a read that meets a closed connection is sent again', () async {
      final client = await serve();
      expect((await client.posts.list(ListPostRequest())).code, 200);
      expect((await client.posts.list(ListPostRequest())).code, 200);
      expect(connections, 2);
      expect(requests, 3);
    });

    test('a write is not', () async {
      final client = await serve();
      await client.posts.list(ListPostRequest());
      final response =
          await client.posts.create(CreatePostRequest(title: 'once'));

      expect(response.isSuccessful, isFalse);
      expect(requests, 2);
    });

    test('the keep-alive time of the server is followed', () async {
      final client = await serve(headers: 'keep-alive: timeout=1\r\n');
      await client.posts.list(ListPostRequest());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final response =
          await client.posts.createRaw(CreatePostRequest(title: 'new socket'));

      expect(response.code, 200);
      expect(connections, 2);
    });
  });
}
