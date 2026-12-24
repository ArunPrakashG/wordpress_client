import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

import 'strings.dart';

/// Makes the image for an address. Pass one to keep images on the device, with
/// `CachedNetworkImageProvider.new` for example.
typedef PostImageProvider = ImageProvider Function(String url);

/// The first post of a list: a wide picture over a large title.
class PostLead extends StatelessWidget {
  /// Shows [post].
  const PostLead({
    required this.post,
    this.onTap,
    this.imageProvider,
    this.strings = const WordpressStrings(),
    super.key,
  });

  /// What to show.
  final PostSummary post;

  /// Opens the post.
  final VoidCallback? onTap;

  /// Makes the image, or null for one from the network.
  final PostImageProvider? imageProvider;

  /// The words.
  final WordpressStrings strings;

  @override
  Widget build(BuildContext context) {
    return _Tappable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (post.image case final image?) ...[
            AspectRatio(
              aspectRatio: 16 / 9,
              child: PostImage(image, provider: imageProvider),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            post.title,
            style: strong(Theme.of(context).textTheme.headlineSmall),
          ),
          const SizedBox(height: 6),
          _Meta(post, strings),
        ],
      ),
    );
  }
}

/// A post in a list: a title beside a small square picture.
class PostTile extends StatelessWidget {
  /// Shows [post].
  const PostTile({
    required this.post,
    this.onTap,
    this.imageProvider,
    this.strings = const WordpressStrings(),
    super.key,
  });

  /// What to show.
  final PostSummary post;

  /// Opens the post.
  final VoidCallback? onTap;

  /// Makes the image, or null for one from the network.
  final PostImageProvider? imageProvider;

  /// The words.
  final WordpressStrings strings;

  @override
  Widget build(BuildContext context) {
    return _Tappable(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  post.title,
                  style: strong(Theme.of(context).textTheme.titleMedium),
                ),
                const SizedBox(height: 6),
                _Meta(post, strings),
              ],
            ),
          ),
          if (post.image case final image?) ...[
            const SizedBox(width: 16),
            SizedBox.square(
              dimension: 88,
              child: PostImage(image, provider: imageProvider),
            ),
          ],
        ],
      ),
    );
  }
}

/// A picture of the site that fills its box, downloaded and decoded no larger
/// than the box needs. Its corners are those of the cards in the app's theme.
class PostImage extends StatelessWidget {
  /// Shows [media].
  const PostImage(this.media, {this.provider, super.key});

  /// The picture.
  final Media media;

  /// Makes the image, or null for one from the network.
  final PostImageProvider? provider;

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final empty = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const SizedBox.expand(),
    );

    return ClipPath(
      clipper: ShapeBorderClipper(
        shape: pictureShape(context),
        textDirection: Directionality.maybeOf(context),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // A picture wider than the box is scaled to the height of the box.
          final details = media.mediaDetails;
          final width = details?.width ?? 0;
          final height = details?.height ?? 0;
          final needed = width > 0 && height > 0
              ? max(box.maxWidth, box.maxHeight * width / height)
              : box.maxWidth;
          final url = media.imageUrl(width: needed, pixelRatio: pixelRatio);
          if (url == null || url.isEmpty) {
            return empty;
          }

          return Image(
            image: ResizeImage.resizeIfNeeded(
              (needed * pixelRatio).ceil(),
              null,
              provider?.call(url) ?? NetworkImage(url),
            ),
            width: box.maxWidth,
            height: box.maxHeight,
            fit: BoxFit.cover,
            // The title beside it says what it is.
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => empty,
            frameBuilder: (_, child, frame, wasLoaded) {
              if (wasLoaded || still) {
                return frame == null && !wasLoaded ? empty : child;
              }
              return Stack(
                fit: StackFit.expand,
                children: [
                  empty,
                  AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 200),
                    child: child,
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// The corners of pictures: those of the cards in the theme.
ShapeBorder pictureShape(BuildContext context) =>
    CardTheme.of(context).shape ??
    const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    );

/// [style] made bold, unless the theme already chose a heavy weight for it.
TextStyle? strong(TextStyle? style) =>
    (style?.fontWeight?.value ?? 400) < FontWeight.w600.value
    ? style?.copyWith(fontWeight: FontWeight.w700)
    : style;

class _Meta extends StatelessWidget {
  const _Meta(this.post, this.strings);

  final PostSummary post;
  final WordpressStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      [
        ?post.category,
        if (post.date case final date?) strings.age(date, DateTime.now()),
      ].join(' · '),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _Tappable extends StatelessWidget {
  const _Tappable({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
