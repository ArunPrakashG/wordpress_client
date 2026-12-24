import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_material/wordpress_client_material.dart';

void main() {
  var requests = 0;
  var answer = 200;
  var nextPageFails = false;
  var count = 10;

  setUp(() {
    requests = 0;
    answer = 200;
    nextPageFails = false;
    count = 10;
  });

  PagedList<PostSummary> list() => PagedList(
    (page, perPage) async {
      requests++;
      if (answer != 200 || (nextPageFails && page > 1)) {
        return const WordpressFailureResponse(
          error: null,
          code: 500,
          rawData: null,
        );
      }
      return WordpressSuccessResponse(
        data: [
          for (var i = 0; i < count; i++)
            PostSummary(
              id: page * 100 + i,
              title: 'Post $page.$i',
              link: '',
              category: 'News',
              date: DateTime.now().subtract(const Duration(days: 2)),
            ),
        ],
        code: 200,
        headers: const {'x-wp-totalpages': '3'},
        duration: Duration.zero,
        rawData: null,
        requestHeaders: const {},
        extra: const {},
        message: null,
      );
    },
    id: (post) => post.id,
    perPage: 10,
  );

  Widget app(Widget home) => MaterialApp(home: Scaffold(body: home));

  testWidgets('another UI takes over without a request, and hands back', (
    tester,
  ) async {
    final posts = list();
    addTearDown(posts.dispose);
    PostSummary? opened;
    final ready = PostList(posts: posts, onOpen: (post) => opened = post);

    await tester.pumpWidget(app(ready));
    await tester.pump();
    await tester.pump();
    expect(find.text('News · 2 days ago'), findsWidgets);
    await tester.tap(find.text('Post 1.1'));
    expect(opened?.title, 'Post 1.1');
    await tester.pump();
    final before = requests;

    // A grid of the app's own, on the same state.
    await tester.pumpWidget(
      app(
        ListenableBuilder(
          listenable: posts,
          builder: (context, _) => GridView.count(
            crossAxisCount: 2,
            children: [for (final post in posts.items) Text('# ${post.title}')],
          ),
        ),
      ),
    );
    expect(find.text('# Post 1.0'), findsOneWidget);

    await tester.pumpWidget(app(ready));
    expect(find.text('Post 1.0'), findsOneWidget);
    expect(requests, before);
  });

  testWidgets('every part can be replaced', (tester) async {
    final posts = list();
    addTearDown(posts.dispose);
    Widget screen() => app(
      PostList(
        posts: posts,
        onOpen: (_) {},
        leadBuilder: (_, post, _) => Text('lead ${post.title}'),
        itemBuilder: (_, post, _) => Text('item ${post.title}'),
        loadingBuilder: (_) => const Text('my loading'),
        emptyBuilder: (_) => const Text('my empty'),
        failedBuilder: (_, retry) =>
            TextButton(onPressed: retry, child: const Text('my retry')),
      ),
    );

    answer = 500;
    await tester.pumpWidget(screen());
    expect(find.text('my loading'), findsOneWidget);
    await tester.pumpAndSettle();
    answer = 200;
    count = 0;
    await tester.tap(find.text('my retry'));
    await tester.pumpAndSettle();
    expect(find.text('my empty'), findsOneWidget);

    count = 10;
    await posts.refresh();
    await tester.pump();
    expect(find.text('lead Post 1.0'), findsOneWidget);
    expect(find.text('item Post 1.1'), findsOneWidget);
  });

  testWidgets('scrolling loads on, and a failed page can be tried again', (
    tester,
  ) async {
    nextPageFails = true;
    final posts = list();
    addTearDown(posts.dispose);
    await tester.pumpWidget(app(PostList(posts: posts, onOpen: (_) {})));
    await tester.pump();
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(posts.items, hasLength(10));

    nextPageFails = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(posts.items, hasLength(20));
  });
}
