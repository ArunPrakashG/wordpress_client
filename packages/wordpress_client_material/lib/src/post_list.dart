import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

import 'post_tiles.dart';
import 'strings.dart';

/// Builds one post of a list. [open] is what a tap should do.
typedef PostBuilder = Widget Function(
  BuildContext context,
  PostSummary post,
  VoidCallback open,
);

/// A screen of posts that grows as the user scrolls: pull to refresh, a
/// placeholder while it loads, and a way to try again.
///
/// ```dart
/// final posts = client.pagedPosts();
///
/// Scaffold(
///   body: PostList(posts: posts, onOpen: (post) => ...),
/// );
/// ```
///
/// Every part has a builder. What was loaded stays in [posts], so another
/// widget can take over at any time without a request.
class PostList extends StatefulWidget {
  /// Shows [posts], and loads the first page if nobody did.
  const PostList({
    required this.posts,
    required this.onOpen,
    this.leadBuilder,
    this.itemBuilder,
    this.loadingBuilder,
    this.emptyBuilder,
    this.failedBuilder,
    this.imageProvider,
    this.strings = const WordpressStrings(),
    this.spacing = 24,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 24),
    this.maxWidth = 640,
    this.controller,
    super.key,
  });

  /// The state of the list. Dispose it where you made it.
  final PagedList<PostSummary> posts;

  /// Opens a post.
  final void Function(PostSummary post) onOpen;

  /// Builds the first post. A [PostLead] when null.
  final PostBuilder? leadBuilder;

  /// Builds every other post. A [PostTile] when null.
  final PostBuilder? itemBuilder;

  /// Builds what is shown before the first page is here.
  final WidgetBuilder? loadingBuilder;

  /// Builds what is shown when the site has no posts.
  final WidgetBuilder? emptyBuilder;

  /// Builds what is shown when the first page did not load.
  final Widget Function(BuildContext context, VoidCallback retry)?
  failedBuilder;

  /// Makes the images, or null for ones from the network.
  final PostImageProvider? imageProvider;

  /// The words.
  final WordpressStrings strings;

  /// The space between two posts.
  final double spacing;

  /// The space around the list.
  final EdgeInsets padding;

  /// How wide the list gets on a large screen.
  final double maxWidth;

  /// Controls the scrolling.
  final ScrollController? controller;

  @override
  State<PostList> createState() => _PostListState();
}

class _PostListState extends State<PostList> {
  @override
  void initState() {
    super.initState();
    widget.posts.start();
  }

  @override
  void didUpdateWidget(PostList old) {
    super.didUpdateWidget(old);
    if (old.posts != widget.posts) {
      widget.posts.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    final posts = widget.posts;
    return RefreshIndicator(
      onRefresh: posts.refresh,
      child: LayoutBuilder(
        builder: (context, box) {
          final side = max(0, (box.maxWidth - widget.maxWidth) / 2).toDouble();
          final safe = MediaQuery.paddingOf(context);
          return ListenableBuilder(
            listenable: posts,
            builder: (context, _) => CustomScrollView(
              controller: widget.controller,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding:
                      widget.padding +
                      EdgeInsets.fromLTRB(
                        max(side, safe.left),
                        0,
                        max(side, safe.right),
                        safe.bottom,
                      ),
                  sliver: _content(context),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _content(BuildContext context) {
    final PostList(:posts, :strings) = widget;
    switch (posts.stage) {
      case PagedListStage.loading:
        return SliverToBoxAdapter(
          child:
              widget.loadingBuilder?.call(context) ??
              _Placeholder(label: strings.loading, spacing: widget.spacing),
        );
      case PagedListStage.empty:
        return SliverFillRemaining(
          hasScrollBody: false,
          child:
              widget.emptyBuilder?.call(context) ??
              _Message(title: strings.noPosts),
        );
      case PagedListStage.failed:
        return SliverFillRemaining(
          hasScrollBody: false,
          child:
              widget.failedBuilder?.call(context, posts.loadMore) ??
              _Message(
                title: strings.loadFailed,
                text: strings.loadFailedHint,
                button: strings.tryAgain,
                onPressed: posts.loadMore,
              ),
        );
      case PagedListStage.ready:
        final more = posts.hasMore || posts.failure != null;
        return SliverList.separated(
          itemCount: posts.items.length + (more ? 1 : 0),
          separatorBuilder: (_, _) => SizedBox(height: widget.spacing),
          itemBuilder: (context, index) {
            if (index == posts.items.length) {
              return _more();
            }

            posts.itemShown(index);
            final post = posts.items[index];
            void open() => widget.onOpen(post);
            final build = index == 0 ? widget.leadBuilder : widget.itemBuilder;
            if (build != null) {
              return build(context, post, open);
            }
            return index == 0
                ? PostLead(
                    post: post,
                    onTap: open,
                    imageProvider: widget.imageProvider,
                    strings: strings,
                  )
                : PostTile(
                    post: post,
                    onTap: open,
                    imageProvider: widget.imageProvider,
                    strings: strings,
                  );
          },
        );
    }
  }

  Widget _more() {
    if (widget.posts.failure == null) {
      return const _Pulse(child: _PlaceholderRow());
    }
    return Center(
      child: TextButton(
        style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
        onPressed: widget.posts.loadMore,
        child: Text(widget.strings.tryAgain),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, this.text, this.button, this.onPressed});

  final String title;
  final String? text;
  final String? button;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: strong(theme.textTheme.titleLarge),
          ),
          if (text case final text?) ...[
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (button case final button?) ...[
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: onPressed,
              child: Text(button),
            ),
          ],
        ],
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.label, required this.spacing});

  final String label;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      liveRegion: true,
      child: _Pulse(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AspectRatio(aspectRatio: 16 / 9, child: _Box.picture()),
            const SizedBox(height: 12),
            const _Box(widthFactor: 0.9, height: 22),
            const SizedBox(height: 12),
            const _Box(widthFactor: 0.4, height: 12),
            for (var i = 0; i < 4; i++) ...[
              SizedBox(height: spacing),
              const _PlaceholderRow(),
            ],
          ],
        ),
      ),
    );
  }
}

class _PlaceholderRow extends StatelessWidget {
  const _PlaceholderRow();

  @override
  Widget build(BuildContext context) {
    return const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: 4),
              _Box(widthFactor: 1, height: 16),
              SizedBox(height: 10),
              _Box(widthFactor: 0.7, height: 16),
              SizedBox(height: 10),
              _Box(widthFactor: 0.4, height: 12),
            ],
          ),
        ),
        SizedBox(width: 16),
        SizedBox.square(dimension: 88, child: _Box.picture()),
      ],
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.widthFactor, required this.height})
    : _isPicture = false;

  const _Box.picture() : widthFactor = 1, height = null, _isPicture = true;

  final double widthFactor;
  final double? height;
  final bool _isPicture;

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: ShapeDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        shape: _isPicture
            ? pictureShape(context)
            : const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(4)),
              ),
      ),
      child: SizedBox(height: height, width: double.infinity),
    );
    return _isPicture
        ? box
        : FractionallySizedBox(widthFactor: widthFactor, child: box);
  }
}

/// Fades [child] in and out while something loads.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});

  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  late final _opacity = _controller
      .drive(CurveTween(curve: Curves.easeInOut))
      .drive(Tween<double>(begin: 1, end: 0.5));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
