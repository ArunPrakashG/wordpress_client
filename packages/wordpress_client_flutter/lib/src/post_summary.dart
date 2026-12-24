import 'package:flutter/foundation.dart';
import 'package:wordpress_client/flutter.dart';

import 'paged_list.dart';

/// What a list shows of a post, read out of the answer once.
@immutable
class PostSummary {
  /// Creates a summary by hand, for previews and tests.
  const PostSummary({
    required this.id,
    required this.title,
    required this.link,
    this.category,
    this.excerpt,
    this.date,
    this.image,
    this.post,
  });

  /// Reads [post]. The category and the image are there when the request
  /// embedded them, as [PostLists.pagedPosts] does.
  factory PostSummary.of(Post post) {
    final embedded = post.embedded;
    return PostSummary(
      id: post.id,
      title: post.title?.parsedText.trim() ?? '',
      link: post.link,
      category: _plain(embedded.categories.firstOrNull?.name),
      excerpt: post.excerpt?.parsedText.trim(),
      date: post.dateGmt ?? post.date,
      image: embedded.featuredMedia,
      post: post,
    );
  }

  // WordPress sends names with HTML entities in them.
  static String? _plain(String? text) => text == null
      ? null
      : Content(rendered: text, protected: false).parsedText;

  /// The id of the post.
  final int id;

  /// The title as plain text.
  final String title;

  /// The address of the post on the site.
  final String link;

  /// The name of its first category.
  final String? category;

  /// The excerpt as plain text, when it was asked for.
  final String? excerpt;

  /// When it was published.
  final DateTime? date;

  /// The featured image. Use `imageUrl` to pick a copy of the right size.
  final Media? image;

  /// The post itself, with only the fields the list asked for.
  final Post? post;
}

/// Lists of posts for a screen.
extension PostLists on WordpressClient {
  /// The newest posts, with only what a list shows: a small fraction of the
  /// full answer.
  ///
  /// [configure] changes the request, for one category or a search, say:
  ///
  /// ```dart
  /// final posts = client.pagedPosts(
  ///   configure: (query) => query.withCategories([7]),
  /// );
  /// ```
  PagedList<PostSummary> pagedPosts({
    int perPage = 20,
    ListQueryBuilder<Post, ListPostRequest> Function(
      ListQueryBuilder<Post, ListPostRequest> query,
    )?
    configure,
  }) {
    return PagedList.converted(
      (page, perPage) {
        final query = posts.query
            .withEmbed(['wp:featuredmedia', 'wp:term'])
            .withFields([
              'id', 'title', 'date', 'date_gmt', 'link', //
              '_links.wp:featuredmedia', '_embedded.wp:featuredmedia',
              '_links.wp:term', '_embedded.wp:term',
            ]);
        return (configure?.call(query) ?? query)
            .withPage(page)
            .withPerPage(perPage)
            .execute();
      },
      convert: PostSummary.of,
      id: (post) => post.id,
      perPage: perPage,
    );
  }
}
