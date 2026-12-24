// ignore_for_file: avoid_print

// Measures the work this package does on the caller's isolate, plus the two
// things that decide how fast an app feels: paging and connection reuse.
//
// Build it first, so the numbers are those of a release app:
//   dart compile exe benchmark/benchmark.dart -o /tmp/bench && /tmp/bench
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show Dio;
import 'package:wordpress_client/io.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

Map<String, dynamic> postJson(int id) => <String, dynamic>{
      'id': id,
      'date': '2026-01-02T03:04:05',
      'date_gmt': '2026-01-02T03:04:05',
      'modified': '2026-01-03T03:04:05',
      'modified_gmt': '2026-01-03T03:04:05',
      'guid': {'rendered': 'https://example.com/?p=$id'},
      'slug': 'post-$id',
      'status': 'publish',
      'type': 'post',
      'link': 'https://example.com/post-$id/',
      'title': {'rendered': 'It&#8217;s post <em>$id</em> &amp; more'},
      'content': {
        'rendered': '<p>Some <strong>text</strong> &#8211; with a '
                '<a href="https://example.com/">link</a> &amp; an entity.</p>\n' *
            100,
        'protected': false,
      },
      'excerpt': {
        'rendered': '<p>A short summary of the post&hellip;</p>\n',
        'protected': false,
      },
      'author': 1,
      'featured_media': id,
      'comment_status': 'open',
      'ping_status': 'closed',
      'sticky': false,
      'template': '',
      'format': 'standard',
      'meta': {'footnotes': '', 'views': id},
      'categories': [1, 2, 3],
      'tags': [4, 5, 6],
      '_links': {
        for (final rel in ['self', 'collection', 'about', 'author', 'replies'])
          rel: [
            {'href': 'https://example.com/wp-json/wp/v2/$rel/$id'},
          ],
      },
    };

void report(String name, String value) =>
    print('${name.padRight(42)}${value.padLeft(14)}');

/// The median time of one call of [body].
Future<void> measure(
  String name,
  FutureOr<void> Function() body, {
  int times = 200,
}) async {
  for (var i = 0; i < times ~/ 5 + 1; i++) {
    await body();
  }

  final samples = <int>[];
  for (var i = 0; i < times; i++) {
    final watch = Stopwatch()..start();
    await body();
    samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  report(name, '${samples[samples.length ~/ 2]} us');
}

/// The time of one call of [body], averaged over [times] calls in a row.
void measureTight(String name, void Function() body, {int times = 5000}) {
  for (var i = 0; i < times; i++) {
    body();
  }
  final watch = Stopwatch()..start();
  for (var i = 0; i < times; i++) {
    body();
  }
  report(name, '${(watch.elapsedMicroseconds / times).toStringAsFixed(3)} us');
}

WordpressClient mockClient(
  MockWordpressAdapter adapter, [
  List<IWordpressMiddleware> middlewares = const [],
]) =>
    WordpressClient.fromDioInstance(
      baseUrl: Uri.parse('https://example.com/wp-json/wp/v2'),
      instance: Dio()..httpClientAdapter = adapter,
      bootstrapper: (b) => b.withMiddlewares([...middlewares]).build(),
    );

Future<void> main() async {
  final hundred = [for (var i = 1; i <= 100; i++) postJson(i)];
  final body = jsonEncode(hundred);
  print('100 posts are ${body.length ~/ 1024} KB of JSON\n');

  // Models.
  final posts = [for (final p in hundred) Post.fromJson(p)];
  final again = [
    for (final p in jsonDecode(body) as List)
      Post.fromJson(p as Map<String, dynamic>),
  ];
  var sink = 0;
  await measure('decode 100 posts into models', () {
    sink += [for (final p in hundred) Post.fromJson(p)].length;
  });
  measureTight('Post.hashCode', () => sink ^= posts[3].hashCode);
  measureTight('Post == equal post', () {
    sink += posts[3] == again[3] ? 1 : 0;
  });
  measureTight('Post == other post', () {
    sink += posts[3] == again[4] ? 1 : 0;
  });
  measureTight('title.parsedText', () {
    sink += posts[3].title!.parsedText.length;
  });
  measureTight('content.parsedText', () {
    sink += posts[3].content!.parsedText.length;
  }, times: 500,);

  // One small request through the whole pipeline.
  final adapter = MockWordpressAdapter()
    ..reply('GET', '/posts', MockResponse(body: [hundred.first]));
  final plain = mockClient(adapter);
  await measure('list 1 post, mock transport', () async {
    await plain.posts.list(ListPostRequest());
  }, times: 2000,);

  final cached = mockClient(
    adapter,
    [CacheMiddleware(cache: MemoryCacheStore())],
  );
  await measure('list 1 post, memory cache hit', () async {
    await cached.posts.list(ListPostRequest());
  }, times: 2000,);

  // A disk cache that already holds 200 lists of 10 posts.
  var saved = '';
  final store = JsonCacheStore(
    read: () async => saved,
    write: (text) async => saved = text,
  );
  final entry = WordpressRawResponse(
    data: hundred.sublist(0, 10),
    code: 200,
    message: 'OK',
  );
  for (var i = 0; i < 200; i++) {
    await store.set('key$i', entry);
  }
  var n = 0;
  await measure('JsonCacheStore.set, 200 entries', () async {
    await store.set('key${n++ % 200}', entry);
  }, times: 20,);

  final directory = Directory.systemTemp.createTempSync('wp_bench_');
  final files = DirectoryCacheStore(directory.path);
  for (var i = 0; i < 200; i++) {
    await files.set('key$i', entry);
  }
  await measure('DirectoryCacheStore.set, 200 entries', () async {
    await files.set('key${n++ % 200}', entry);
  });
  await files.flush();
  final restarted = DirectoryCacheStore(directory.path);
  var k = 0;
  await measure('DirectoryCacheStore.get from disk', () async {
    await restarted.get('key${k++}');
  }, times: 100,);
  directory.deleteSync(recursive: true);

  await measure('create a client', () => mockClient(adapter).dispose());

  await network(hundred);
  exit(sink == 42 ? 1 : 0);
}

/// A real local server that takes 100 ms to answer, like a WordPress site.
Future<void> network(List<Map<String, dynamic>> page) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final ports = <int>{};
  server.idleTimeout = const Duration(seconds: 60);
  final body = utf8.encode(jsonEncode(page));
  server.listen((request) async {
    ports.add(request.connectionInfo!.remotePort);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    request.response
      ..headers.contentType = ContentType.json
      ..headers.set('X-WP-Total', '1000')
      ..headers.set('X-WP-TotalPages', '10')
      ..add(body);
    await request.response.close();
  });

  final client = WordpressClient(
    baseUrl: Uri.parse('http://127.0.0.1:${server.port}/wp-json/wp/v2'),
  );

  final watch = Stopwatch()..start();
  final all = (await client.posts.listAll(ListPostRequest())).dataOrThrow();
  report('listAll, ${all.length} posts, 100 ms server',
      '${watch.elapsedMilliseconds} ms',);

  // Read a list for five seconds, then open a post.
  ports.clear();
  await client.posts.list(ListPostRequest());
  await Future<void>.delayed(const Duration(seconds: 5));
  await client.posts.list(ListPostRequest());
  report('connections, 2 requests 5 s apart', '${ports.length}');
}
