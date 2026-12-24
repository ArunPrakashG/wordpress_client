import '../../wordpress_client.dart';

final class MediaExtensions implements IInterfaceExtensions<Media, int> {
  MediaExtensions(this._iface);
  final MediaInterface _iface;

  @override
  Future<WordpressResponse<Media>> getById(int id, {RequestContext? context}) {
    return _iface.retrieve(
      RetrieveMediaRequest(id: id, context: context),
    );
  }

  Future<List<Media>> listAll({
    int perPage = 100,
    RequestContext? context,
  }) async {
    final all = await _iface.listAll(
      ListMediaRequest(context: context),
      perPage: perPage,
    );

    return all.asSuccess().data;
  }
}

extension MediaInterfaceExtensions on MediaInterface {
  MediaExtensions get extensions => MediaExtensions(this);
}
