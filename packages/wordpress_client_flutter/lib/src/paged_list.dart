import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:wordpress_client/flutter.dart';

/// Fetches one page of a list.
typedef FetchPage<T> =
    Future<WordpressResponse<List<T>>> Function(int page, int perPage);

/// What a screen that shows a [PagedList] has to draw.
enum PagedListStage {
  /// The first page is on its way, or was not asked for yet.
  loading,

  /// The first page did not load. See [PagedList.failure].
  failed,

  /// The site has nothing to show.
  empty,

  /// There are items. [PagedList.isLoading] and [PagedList.failure] are then
  /// about the next page, or about a refresh.
  ready,
}

/// A WordPress list that grows as the user scrolls.
///
/// It holds the state and draws nothing, so any widget can show it, and
/// another one can take over without loading anything again.
///
/// ```dart
/// final posts = PagedList<Post>(
///   (page, perPage) => client.posts.list(
///     ListPostRequest(page: page, perPage: perPage),
///   ),
///   id: (post) => post.id,
/// );
///
/// ListenableBuilder(
///   listenable: posts,
///   builder: (context, _) => ListView.builder(
///     itemCount: posts.items.length,
///     itemBuilder: (context, index) {
///       posts.itemShown(index);
///       return Text(posts.items[index].title?.parsedText ?? '');
///     },
///   ),
/// );
/// ```
class PagedList<T> extends ChangeNotifier {
  /// Creates a list that loads its pages through [fetch]. Nothing is requested
  /// before [loadMore] or [refresh].
  PagedList(
    FetchPage<T> fetch, {
    required int Function(T item) id,
    this.perPage = 20,
  }) : assert(perPage > 0 && perPage <= 100, 'WordPress allows 1 to 100'),
       _fetch = fetch,
       _convert = _same,
       _id = id;

  PagedList._(this._fetch, this._convert, this._id, this.perPage)
    : assert(perPage > 0 && perPage <= 100, 'WordPress allows 1 to 100');

  /// A list of what [convert] makes of the items [fetch] loads. Each item is
  /// converted once, when its page arrives.
  static PagedList<T> converted<S, T>(
    FetchPage<S> fetch, {
    required T Function(S item) convert,
    required int Function(T item) id,
    int perPage = 20,
  }) => PagedList._(fetch, (item) => convert(item as S), id, perPage);

  static T _same<T>(Object? item) => item as T;

  final FetchPage<Object?> _fetch;
  final T Function(Object? item) _convert;
  final int Function(T item) _id;

  /// How many items a page holds.
  final int perPage;

  List<T> _items = [];
  Set<int> _ids = {};
  int _pages = 0;
  bool _hasMore = true;
  int? _total;
  WordpressFailureResponse<Object?>? _failure;

  Future<void>? _loading;
  int _generation = 0;
  bool _disposed = false;

  /// The items loaded so far.
  late List<T> items = UnmodifiableListView(_items);

  /// What to draw.
  PagedListStage get stage {
    if (_items.isNotEmpty) {
      return PagedListStage.ready;
    }
    if (_failure != null) {
      return PagedListStage.failed;
    }
    return _pages > 0 && !isLoading
        ? PagedListStage.empty
        : PagedListStage.loading;
  }

  /// Whether a page is being fetched.
  bool get isLoading => _loading != null;

  /// Whether the site has more items than [items].
  bool get hasMore => _hasMore;

  /// How many items the site has in all, once the first page is here.
  int? get total => _total;

  /// Why the last page did not load, or null. [loadMore] tries it again.
  WordpressFailureResponse<Object?>? get failure => _failure;

  /// Call this from an `itemBuilder`. Loads the next page when the item at
  /// [index] is within half a page of the end, so that scrolling rarely has to
  /// wait. After a failure nothing is loaded until [loadMore] is called.
  void itemShown(int index) {
    if (index < _items.length - perPage ~/ 2 ||
        !_hasMore ||
        isLoading ||
        _failure != null) {
      return;
    }

    // Listeners must not be told during a build.
    scheduleMicrotask(() {
      if (!_disposed && _failure == null) {
        unawaited(loadMore());
      }
    });
  }

  /// Loads the first page if nothing was asked for yet. A widget calls this
  /// when it appears.
  void start() {
    if (_pages == 0 && !isLoading && _failure == null) {
      scheduleMicrotask(() {
        if (!_disposed && _pages == 0 && !isLoading) {
          unawaited(loadMore());
        }
      });
    }
  }

  /// Loads the next page. Calls made while one is loading share it.
  Future<void> loadMore() {
    if (!_hasMore) {
      return Future.value();
    }

    return _loading ?? _start(_pages + 1);
  }

  /// Loads the first page again and replaces [items] with it. They stay in
  /// place until it is here, and also when it fails.
  Future<void> refresh() => _start(1);

  Future<void> _start(int page) {
    // An answer that is still on its way belongs to the old list.
    final generation = ++_generation;
    final loading = _load(page, generation);
    _loading = loading;
    _failure = null;
    _notify();
    return loading;
  }

  Future<void> _load(int page, int generation) async {
    final response = await _fetch(page, perPage);
    if (_disposed || generation != _generation) {
      return;
    }

    _loading = null;
    switch (response) {
      case WordpressSuccessResponse<List<Object?>>(:final data):
        if (page == 1) {
          _items = [];
          _ids = {};
          items = UnmodifiableListView(_items);
        }

        // A post published meanwhile moves the last one of a page to the next.
        _items.addAll(data.map(_convert).where((item) => _ids.add(_id(item))));
        _pages = page;
        _total = response.totalCount;
        final pages = response.totalPagesCount;
        _hasMore = pages > 0 ? page < pages : data.length >= perPage;
      case final WordpressFailureResponse<Object?> failure:
        _failure = failure;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
