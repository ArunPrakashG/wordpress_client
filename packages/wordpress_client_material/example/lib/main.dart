// The newest posts of wordpress.org/news. The button in the bar swaps the
// ready-made list for one of the app's own while it runs: both draw the same
// state, so nothing is loaded again.
import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_material/wordpress_client_material.dart';

final client = WordpressClient(
  baseUrl: Uri.parse('https://wordpress.org/news/wp-json/wp/v2'),
);

void main() => runApp(
  MaterialApp(
    theme: ThemeData(colorSchemeSeed: Colors.green),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.green,
      brightness: Brightness.dark,
    ),
    home: const NewsScreen(),
  ),
);

class NewsScreen extends StatefulWidget {
  const NewsScreen({super.key});

  @override
  State<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends State<NewsScreen> {
  final _posts = client.pagedPosts();
  bool _own = false;

  @override
  void dispose() {
    _posts.dispose();
    super.dispose();
  }

  void _open(PostSummary post) => debugPrint(post.link);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('News'),
        actions: [
          IconButton(
            tooltip: 'Switch the design',
            icon: const Icon(Icons.style_outlined),
            onPressed: () => setState(() => _own = !_own),
          ),
        ],
      ),
      body: _own
          ? OwnList(posts: _posts, onOpen: _open)
          : PostList(posts: _posts, onOpen: _open),
    );
  }
}

/// A design of the app's own: only titles. It needs no more than the state.
class OwnList extends StatelessWidget {
  const OwnList({required this.posts, required this.onOpen, super.key});

  final PagedList<PostSummary> posts;
  final void Function(PostSummary post) onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: posts..start(),
      builder: (context, _) => switch (posts.stage) {
        PagedListStage.loading => const Center(child: Text('One moment')),
        PagedListStage.empty => const Center(child: Text('Nothing here')),
        PagedListStage.failed => Center(
          child: TextButton(
            onPressed: posts.loadMore,
            child: const Text('Again'),
          ),
        ),
        PagedListStage.ready => ListView.builder(
          itemCount: posts.items.length,
          itemBuilder: (context, index) {
            posts.itemShown(index);
            final post = posts.items[index];
            return ListTile(title: Text(post.title), onTap: () => onOpen(post));
          },
        ),
      },
    );
  }
}
