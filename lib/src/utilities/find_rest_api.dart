import 'package:dio/dio.dart';

import '../exceptions/exceptions_export.dart';
import 'helpers.dart';
import 'rest_root.dart';

const _apiRel = 'https://api.w.org/';

/// See `WordpressClient.findRestApi`.
Future<Uri> findRestApiBase(
  String site, {
  required Duration timeout,
  Dio? dio,
}) async {
  final typed = site.trim();
  final uri = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');

  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw ArgumentError.value(site, 'site', 'Not a web address.');
  }

  final secure = uri.scheme == 'https';
  final client = dio ?? Dio();

  Future<Response<T>?> get<T>(Uri url, ResponseType type) async {
    try {
      return await client
          .getUri<T>(
            url,
            options: Options(
              responseType: type,
              followRedirects: true,
              validateStatus: (_) => true,
              receiveTimeout: timeout,
            ),
          )
          .timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  try {
    // Every page of a site links to its API, in a header and in the HTML.
    final page = await get<String>(uri, ResponseType.plain);
    if (page != null) {
      final address = uri.resolveUri(page.realUri);
      final link = _linkFromHeaders(page.headers['link']) ??
          _linkFromHtml(page.data ?? '');
      final base = link == null ? null : _toBase(link, address, secure: secure);
      if (base != null) {
        return base;
      }
    }

    // The link can be removed, or hidden from scripts by the browser.
    final path = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final candidates = [
      uri.replace(pathSegments: [...path, 'wp-json', ''], query: ''),
      uri.replace(
        pathSegments: [...path, ''],
        queryParameters: {'rest_route': '/'},
      ),
    ];

    for (final candidate in candidates) {
      final index = await get<dynamic>(candidate, ResponseType.json);
      final data = index?.data;
      if (index != null && data is Map && data['namespaces'] is List) {
        final base = _toBase(
          candidate.resolveUri(index.realUri).toString(),
          uri,
          secure: secure,
        );
        if (base != null) {
          return base;
        }
      }
    }
  } finally {
    if (dio == null) {
      client.close();
    }
  }

  throw DiscoveryFailedException();
}

String? _linkFromHeaders(List<String>? headers) {
  if (headers == null) {
    return null;
  }

  final pattern = RegExp(r'<([^>]+)>\s*;[^,<]*rel="?' + RegExp.escape(_apiRel));

  return pattern.firstMatch(headers.join(', '))?.group(1);
}

String? _linkFromHtml(String html) {
  for (final tag in RegExp('<link[^>]*>', caseSensitive: false)
      .allMatches(html)
      .map((m) => m.group(0)!)) {
    if (tag.contains(_apiRel)) {
      final href = RegExp('href=["\']([^"\']+)["\']', caseSensitive: false)
          .firstMatch(tag)
          ?.group(1);

      return href == null ? null : decodeHtmlEntities(href);
    }
  }

  return null;
}

/// The client base URL for the API index at [link], found on [page].
Uri? _toBase(String link, Uri page, {required bool secure}) {
  final parsed = Uri.tryParse(link);
  if (parsed == null) {
    return null;
  }

  var index = page.resolveUri(parsed);
  if (index.scheme != 'https' && index.scheme != 'http') {
    return null;
  }

  // Sites behind a proxy often announce http. Never step down from https.
  if ((secure || page.scheme == 'https') && index.scheme == 'http') {
    index = index.replace(scheme: 'https', port: 443);
  }

  final Uri base;

  if (isPlainPermalinkUrl(index)) {
    final route = index.queryParameters['rest_route']!
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();

    // WordPress.com announces /wp-json/?rest_route=/sites/<site>.
    if (index.host == wordpressComApiHost &&
        route.length == 2 &&
        route.first == 'sites') {
      return Uri.https(wordpressComApiHost, '/wp/v2/sites/${route.last}');
    }

    base = index.replace(
      queryParameters: {
        'rest_route': '/${[...route, 'wp', 'v2'].join('/')}',
      },
    );
  } else {
    base = Uri(
      scheme: index.scheme,
      host: index.host,
      port: index.hasPort ? index.port : null,
      pathSegments: [
        ...index.pathSegments.where((s) => s.isNotEmpty),
        'wp',
        'v2',
      ],
    );
  }

  return isValidRestApiUrl(base) ? base : null;
}
