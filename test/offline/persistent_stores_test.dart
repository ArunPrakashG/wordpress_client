import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:wordpress_client/io.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

import 'support.dart';

void main() {
  late Directory dir;
  late MockWordpressAdapter adapter;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wp_stores_');
    adapter = MockWordpressAdapter();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  final auth = WordpressAuth.appPassword(user: 'a', appPassword: 'secret-pw');

  test('queued writes survive a restart and flush afterwards', () async {
    final path = '${dir.path}/nested/queue.json';
    adapter.reply('POST', '/posts', MockResponse.connectionError());

    final before = OfflineWriteQueue(store: FileWriteQueueStore(path));
    final offline = makeClient(adapter, middlewares: [before], auth: auth);
    final response =
        await offline.posts.create(CreatePostRequest(title: 'Saved'));
    expect(response.wasQueued, isTrue);
    expect(File(path).readAsStringSync(), isNot(contains('secret-pw')));

    // A new app run: fresh queue, fresh client, same file.
    adapter = MockWordpressAdapter()
      ..reply('POST', '/posts', const MockResponse(body: onePost));
    final after = OfflineWriteQueue(store: FileWriteQueueStore(path));
    final online = makeClient(adapter, middlewares: [after], auth: auth);

    expect(await after.length, 1);
    final result = await after.flush(online);
    expect(result.sent.single.body, containsPair('title', 'Saved'));
    expect(await OfflineWriteQueue(store: FileWriteQueueStore(path)).length, 0);
  });

  test('cached responses survive a restart without saving credentials',
      () async {
    final path = '${dir.path}/cache.json';
    adapter.reply('GET', '/posts', const MockResponse(body: [onePost]));

    late FileCacheStore store;
    WordpressClient build() => makeClient(
          adapter,
          auth: auth,
          middlewares: [
            CacheMiddleware(
              cache: store = FileCacheStore(path),
              ttl: const Duration(minutes: 5),
            ),
          ],
        );

    final first = await build().posts.list(ListPostRequest());
    expect(first.isSuccessful, isTrue);
    await store.flush();
    final saved = File(path).readAsStringSync();
    expect(saved, isNot(contains('secret-pw')));
    expect(saved, isNot(contains(base64Credentials('a', 'secret-pw'))));

    final second = await build().posts.list(ListPostRequest());
    expect(second.headers['X-Cache'], 'HIT');
    expect((second as WordpressSuccessResponse<List<Post>>).data.single.id, 1);
    expect(adapter.callCount(method: 'GET', path: '/posts'), 1);
  });

  test('a corrupt file starts empty instead of failing', () async {
    final path = '${dir.path}/queue.json';
    File(path).writeAsStringSync('{not json');

    expect(await FileWriteQueueStore(path).all(), isEmpty);
    expect(await FileCacheStore(path).get('missing'), isNull);
  });

  test('the cache keeps at most maxEntries, dropping the oldest', () async {
    String? saved;
    final store = JsonCacheStore(
      read: () async => saved,
      write: (json) async => saved = json,
      maxEntries: 2,
    );

    for (final key in ['a', 'b', 'c']) {
      await store.set(key, WordpressRawResponse(data: key, code: 200));
    }

    expect(await store.get('a'), isNull);
    expect((await store.get('c'))?.data, 'c');
    await store.flush();
    expect(saved, isNot(contains('"a"')));
  });

  test('changes made during a save are saved together, and errors are kept',
      () async {
    var writes = 0;
    final store = JsonCacheStore(
      read: () async => null,
      write: (_) async {
        writes++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        throw StateError('disk full');
      },
    );

    for (var i = 0; i < 50; i++) {
      await store.set('$i', WordpressRawResponse(data: i, code: 200));
    }
    await expectLater(store.flush(), throwsStateError);
    expect(writes, lessThan(5));
    expect((await store.get('49'))?.data, 49);
  });

  test('a cache file saved by 10.3 is still read', () async {
    final path = '${dir.path}/cache.json';
    File(path).writeAsStringSync(
      jsonEncode({
        'a': {
          'expiresAt': null,
          'response': const WordpressRawResponse(data: [1], code: 200).toJson(),
        },
        'gone': {
          'expiresAt': 1,
          'response': const WordpressRawResponse(data: 2, code: 200).toJson(),
        },
      }),
    );

    final store = FileCacheStore(path);
    expect((await store.get('a'))?.data, [1]);
    expect(await store.get('gone'), isNull);
  });

  group('DirectoryCacheStore', () {
    WordpressRawResponse answer(Object? data) =>
        WordpressRawResponse(data: data, code: 200);

    test('survives a restart, evicts and invalidates', () async {
      final path = '${dir.path}/cache';
      final large = List.generate(9000, (i) => 'item $i');
      final store = DirectoryCacheStore(path, maxEntries: 3, memoryEntries: 1);
      await store.set('old', answer(1));
      await store.set('posts?a', answer(large));
      await store.set('posts?b', answer('b'));
      expect((await store.get('old'))?.data, 1);
      await store.set('tags', answer('t'));
      await store.set('expired', answer('e'), expiry: Duration.zero);
      await store.flush();
      // One index and three responses.
      expect(Directory(path).listSync(), hasLength(4));

      final again = DirectoryCacheStore(path);
      expect(await again.get('expired'), isNull);
      expect(await again.get('posts?a'), isNull);
      expect((await again.get('tags'))?.data, 't');
      await again.set('posts?a', answer(large));
      await again.flush();

      final third = DirectoryCacheStore(path);
      expect((await third.get('posts?a'))?.data, large);
      await third.removeWhere((key) => key.startsWith('posts'));
      expect(await third.get('posts?a'), isNull);
      expect((await third.get('tags'))?.data, 't');
      await third.clear();
      await third.flush();
      expect(Directory(path).listSync(), hasLength(1));
    });

    test('damaged files are a miss and others are left alone', () async {
      final path = '${dir.path}/cache';
      final store = DirectoryCacheStore(path);
      await store.set('a', answer('a'));
      await store.flush();
      for (final file in Directory(path).listSync().cast<File>()) {
        if (!file.path.endsWith('index.json')) {
          file.writeAsStringSync('{');
        }
      }
      File('$path/mine.txt').writeAsStringSync('keep');
      expect(await DirectoryCacheStore(path).get('a'), isNull);

      File('$path/index.json').writeAsStringSync('{');
      final empty = DirectoryCacheStore(path);
      expect(await empty.get('a'), isNull);
      await empty.flush();
      expect(File('$path/mine.txt').existsSync(), isTrue);
      expect(Directory(path).listSync(), hasLength(2));
    });
  });
}

String base64Credentials(String user, String password) =>
    base64Encode(utf8.encode('$user:$password'));
