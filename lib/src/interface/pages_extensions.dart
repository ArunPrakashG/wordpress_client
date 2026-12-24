import '../../wordpress_client.dart';

final class PagesExtensions
    implements IInterfaceExtensions<WordpressPage, int> {
  PagesExtensions(this._iface);
  final PagesInterface _iface;

  @override
  Future<WordpressResponse<WordpressPage>> getById(
    int id, {
    RequestContext? context,
  }) {
    return _iface.retrieve(
      RetrievePageRequest(id: id, context: context),
    );
  }

  Future<WordpressPage?> findBySlug(
    String slug, {
    RequestContext? context,
  }) async {
    final s = await _iface
        .list(ListPageRequest(perPage: 1, slug: [slug], context: context))
        .then((r) => r.asSuccess());
    return s.data.isNotEmpty ? s.data.first : null;
  }

  Future<List<WordpressPage>> listAll({
    int perPage = 100,
    RequestContext? context,
  }) async {
    final all = await _iface.listAll(
      ListPageRequest(context: context),
      perPage: perPage,
    );

    return all.asSuccess().data;
  }
}

extension PagesInterfaceExtensions on PagesInterface {
  PagesExtensions get extensions => PagesExtensions(this);
}
