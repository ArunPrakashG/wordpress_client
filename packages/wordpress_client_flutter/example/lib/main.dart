// The newest posts of wordpress.org/news in a design of its own. The package
// holds the state; every widget here is the app's.
import 'package:flutter/widgets.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

final client = WordpressClient.forSite(
  siteUrl: Uri.parse('https://wordpress.org/news'),
);

void main() => runApp(
  const Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: Color(0xFFFFFFFF),
      child: DefaultTextStyle(
        style: TextStyle(color: Color(0xFF1B1B1B), fontSize: 18),
        child: SafeArea(child: Headlines()),
      ),
    ),
  ),
);

class Headlines extends StatefulWidget {
  const Headlines({super.key});

  @override
  State<Headlines> createState() => _HeadlinesState();
}

class _HeadlinesState extends State<Headlines> {
  final _posts = client.pagedPosts()..start();

  @override
  void dispose() {
    _posts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _posts,
      builder: (context, _) => switch (_posts.stage) {
        PagedListStage.loading => const Center(child: Text('One moment')),
        PagedListStage.empty => const Center(child: Text('No posts yet')),
        PagedListStage.failed => Center(
          child: GestureDetector(
            onTap: _posts.loadMore,
            child: const Text('Could not load. Tap to try again'),
          ),
        ),
        PagedListStage.ready => ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: _posts.items.length,
          itemBuilder: (context, index) {
            _posts.itemShown(index); // loads on near the end
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_posts.items[index].title),
            );
          },
        ),
      },
    );
  }
}
