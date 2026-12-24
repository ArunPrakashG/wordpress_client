import 'package:dio/dio.dart';

import 'rest_root.dart';

/// Rewrites `/wp-json/<route>` URLs to `/?rest_route=/<route>`, the only form
/// a site with plain permalinks answers.
final class PlainPermalinkInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final url = Uri.parse(options.path);
    if (url.isAbsolute) {
      options.path = toPlainPermalink(url).toString();
    }

    handler.next(options);
  }
}
