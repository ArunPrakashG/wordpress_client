import '../../wordpress_client.dart';

final class PostsExtensions implements IInterfaceExtensions<Post, int> {
  PostsExtensions(this._iface);
  final PostsInterface _iface;

  @override
  Future<WordpressResponse<Post>> getById(int id, {RequestContext? context}) {
    return _iface.retrieve(
      RetrievePostRequest(id: id, context: context),
    );
  }

  /// Convenience: find a post by slug. Returns the first match if any.
  /// Throws if the underlying list request fails.
  Future<Post?> findBySlug(
    String slug, {
    RequestContext? context,
  }) async {
    final s = await _iface
        .list(ListPostRequest(perPage: 1, slug: [slug], context: context))
        .then((r) => r.asSuccess());
    return s.data.isNotEmpty ? s.data.first : null;
  }

  /// Convenience: fetch all posts across pages using auto-pagination.
  /// Throws on the first failure encountered.
  Future<List<Post>> listAll({
    int perPage = 100,
    RequestContext? context,
  }) async {
    final all = await _iface.listAll(
      ListPostRequest(context: context),
      perPage: perPage,
    );

    return all.asSuccess().data;
  }
}

extension PostsInterfaceExtensions on PostsInterface {
  PostsExtensions get extensions => PostsExtensions(this);
}
