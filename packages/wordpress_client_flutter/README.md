# wordpress_client_flutter

The parts of a WordPress app that draw nothing, on top of
[wordpress_client](https://pub.dev/packages/wordpress_client). Bring your own
widgets, or start with `wordpress_client_material` and replace it later: the
state lives here, so the design can change at any time, even while the app runs.

Guide: https://docs.arunprakashg.com/wordpress_client/own-design/

| Class | What it holds |
| --- | --- |
| `PagedList` | A list that loads on while the user scrolls, refreshes and retries |
| `PostSummary` | What a list shows of a post, from a request that asks for no more |
| `Media.imageUrl` | The smallest copy of an image that is still sharp |
| `SignInController` | A sign-in in the browser or with an application password |
| `WordpressSession` | The signed-in client, kept in secure storage |

## A list in your own design

```dart
final posts = client.pagedPosts()..start();

ListenableBuilder(
  listenable: posts,
  builder: (context, _) => switch (posts.stage) {
    PagedListStage.loading => const MySpinner(),
    PagedListStage.empty => const MyEmptyScreen(),
    PagedListStage.failed => MyRetry(onPressed: posts.loadMore),
    PagedListStage.ready => ListView.builder(
      itemCount: posts.items.length,
      itemBuilder: (context, index) {
        posts.itemShown(index); // loads on near the end
        return MyPost(posts.items[index]);
      },
    ),
  },
);
```

`PagedList` takes any endpoint, not only posts.

## Signing in

```dart
final session = WordpressSession();
await session.restore(); // signed in from last time?

final signIn = SignInController(
  session: session,
  site: 'example.com',
  appName: 'My app',
  callback: Uri.parse('myapp://signed-in'),
  // flutter_web_auth_2, or any other way to open a browser.
  openBrowser: (url, callback) async => Uri.parse(
    await FlutterWebAuth2.authenticate(
      url: '$url',
      callbackUrlScheme: callback.scheme,
    ),
  ),
);

await signIn.withBrowser();
session.client; // signed in, or null
```

The user approves the app on their own site and never types a password into it.
`signIn.isBusy` and `signIn.problem` are what a screen has to show.
