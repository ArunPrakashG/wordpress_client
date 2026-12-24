import 'package:test/test.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

import 'support.dart';

void main() {
  late MockWordpressAdapter adapter;

  setUp(() => adapter = MockWordpressAdapter());

  test('parsedText reads like the page', () {
    String text(String? html) =>
        Content(rendered: html, protected: false).parsedText;

    expect(
      text('<p>It&#8217;s <b>bo</b>ld &amp; free</p>'),
      'It’s bold & free',
    );
    expect(text('<p>One</p><p>Two<br>Three</p>'), 'One Two Three');
    expect(text('<style>a{}</style>5 &lt; 6 &hellip;'), '5 < 6 …');
    expect(text('a < b'), 'a < b');
    expect(text('<span class="x">s</span>afe &nope;'), 'safe &nope;');
    expect(text(null), '');
  });

  test('raw content, trash status and GMT dates', () async {
    adapter.reply(
      'GET',
      '/posts/1',
      const MockResponse(
        body: {
          'id': 1,
          'date_gmt': '2026-12-24T10:00:00',
          'status': 'trash',
          'content': {'raw': '<!-- wp:html -->x', 'rendered': 'x'},
        },
      ),
    );

    final response =
        await makeClient(adapter).posts.retrieve(RetrievePostRequest(id: 1));
    final post = response.asSuccess().data;

    expect(post.dateGmt, DateTime.utc(2026, 12, 24, 10));
    expect(post.content?.raw, '<!-- wp:html -->x');
    expect(post.rawStatus, 'trash');
    expect(post.isTrashed, isTrue);
    expect(post, Post.fromJson(post.self));
    expect(post.hashCode, Post.fromJson({...post.self}).hashCode);
  });

  test('comments waiting for approval use hold on the wire', () async {
    adapter.reply(
      'GET',
      '/comments',
      const MockResponse(
        body: [
          {'id': 1, 'status': 'hold'},
        ],
      ),
    );

    final response = await makeClient(adapter)
        .comments
        .list(ListCommentRequest(status: CommentStatus.pending));

    expect(adapter.requests.single.uri.queryParameters['status'], 'hold');
    expect(response.asSuccess().data.single.status, CommentStatus.pending);
  });

  test('withFields decodes users, pages and tags', () async {
    const body = [
      {'id': 1},
    ];
    adapter
      ..reply('GET', '/users', const MockResponse(body: body))
      ..reply('GET', '/pages', const MockResponse(body: body))
      ..reply('GET', '/tags', const MockResponse(body: body));
    final client = makeClient(adapter);

    final users = await client.users.query.withFields(['name']).execute();
    final pages = await client.pages.query.withFields(['title']).execute();
    final tags = await client.tags.query.withFields(['name']).execute();

    expect(adapter.requests.first.uri.queryParameters['_fields'], 'id,name');
    expect([users.code, pages.code, tags.code], everyElement(200));
  });

  test('the memory cache drops the least recently used value', () {
    final store = MemoryCacheStore<int>(maxEntries: 2);
    store.set('a', 1);
    store.set('b', 2);
    store.get('a');
    store.set('c', 3);

    expect(store.get('b'), isNull);
    expect(store.get('a'), 1);
    expect(store.get('c'), 3);
  });
}
