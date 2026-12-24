import 'helpers.dart';

/// How many leading path segments of [base] make up the REST root, or null
/// when it cannot be told.
///
/// The root normally ends at `wp-json`. A site can rename that segment with
/// the `rest_url_prefix` filter (`https://example.com/api/wp/v2`); the root is
/// then everything before a trailing `wp/v2`.
int? restRootLength(Uri base) {
  final segments = base.pathSegments;
  final marker = segments.indexOf('wp-json');
  if (marker >= 0) {
    return marker + 1;
  }

  if (isWordpressComApiUrl(base)) {
    return null;
  }

  final used = segments.where((s) => s.isNotEmpty).toList();
  final length = used.length;

  return length >= 3 && used[length - 2] == 'wp' && used[length - 1] == 'v2'
      ? length - 2
      : null;
}

/// The path segments of the site itself: those of [base] before its REST
/// root, or null when [base] has no recognizable REST root.
List<String>? sitePathSegments(Uri base) {
  final length = restRootLength(base);

  return length == null ? null : base.pathSegments.sublist(0, length - 1);
}

/// The REST root of the site behind [base] with [namespace] appended, on the
/// same origin: `https://example.com/wp-json/<namespace>`.
///
/// [base] is the client's base URL (normally `.../wp-json/wp/v2`); everything
/// after the REST root is replaced. On WordPress.com
/// (`public-api.wordpress.com/wp/v2/sites/<site>`) the namespace goes before
/// `sites/<site>` instead: `public-api.wordpress.com/<namespace>/sites/<site>`.
Uri restRoot(Uri base, String namespace) {
  final segments = base.pathSegments;
  final namespaceSegments = namespace.split('/').where((s) => s.isNotEmpty);

  if (isWordpressComApiUrl(base)) {
    final sites = segments.indexOf('sites');

    return base.replace(
      pathSegments: [
        ...namespaceSegments,
        ...segments.sublist(sites, sites + 2),
      ],
    );
  }

  final length = restRootLength(base);
  final prefix = length != null
      ? segments.sublist(0, length)
      : <String>[...segments.where((s) => s.isNotEmpty), 'wp-json'];

  return Uri(
    scheme: base.scheme,
    userInfo: base.userInfo,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: [
      ...prefix,
      ...namespaceSegments,
    ],
  );
}

/// Whether [uri] is a REST URL of a site with plain permalinks, such as
/// `https://example.com/?rest_route=/wp/v2`.
bool isPlainPermalinkUrl(Uri uri) =>
    uri.queryParameters['rest_route']?.startsWith('/') ?? false;

/// The pretty form of a plain permalink REST URL:
/// `https://example.com/?rest_route=/wp/v2` becomes
/// `https://example.com/wp-json/wp/v2`. Clients work with this form and turn it
/// back with [toPlainPermalink] when a request is sent.
Uri fromPlainPermalink(Uri uri) {
  final route = uri.queryParameters['rest_route']!;
  final site =
      uri.pathSegments.where((s) => s.isNotEmpty && s != 'index.php').toList();

  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    pathSegments: [
      ...site,
      'wp-json',
      ...route.split('/').where((s) => s.isNotEmpty),
    ],
  );
}

/// Inverse of [fromPlainPermalink]. URLs without a `wp-json` segment (GraphQL,
/// for example) are returned unchanged.
Uri toPlainPermalink(Uri uri) {
  final segments = uri.pathSegments;
  final marker = segments.indexOf('wp-json');
  if (marker < 0) {
    return uri;
  }

  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    // The trailing empty segment keeps the slash: /blog/?rest_route=...
    pathSegments: [...segments.sublist(0, marker), ''],
    queryParameters: <String, dynamic>{
      'rest_route': '/${segments.sublist(marker + 1).join('/')}',
      ...uri.queryParametersAll,
    },
  );
}
