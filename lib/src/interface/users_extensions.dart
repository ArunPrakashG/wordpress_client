import '../../wordpress_client.dart';

final class UsersExtensions implements IInterfaceExtensions<User, int> {
  UsersExtensions(this._iface);
  final UsersInterface _iface;

  @override
  Future<WordpressResponse<User>> getById(int id, {RequestContext? context}) {
    return _iface.retrieve(
      RetrieveUserRequest(id: id, context: context),
    );
  }

  Future<User?> findBySlug(String slug, {RequestContext? context}) async {
    final s = await _iface
        .list(ListUserRequest(perPage: 1, slug: [slug], context: context))
        .then((r) => r.asSuccess());
    return s.data.isNotEmpty ? s.data.first : null;
  }

  Future<List<User>> listAll({
    int perPage = 100,
    RequestContext? context,
  }) async {
    final all = await _iface.listAll(
      ListUserRequest(context: context),
      perPage: perPage,
    );

    return all.asSuccess().data;
  }
}

extension UsersInterfaceExtensions on UsersInterface {
  UsersExtensions get extensions => UsersExtensions(this);
}
