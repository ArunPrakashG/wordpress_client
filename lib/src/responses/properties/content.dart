import 'package:meta/meta.dart';

import '../../enums.dart';
import '../../utilities/helpers.dart';

/// Represents the content of a WordPress post or page.
///
/// This class encapsulates the content data as returned by the WordPress REST API.
/// It includes both the rendered content and a flag indicating whether the content is protected.
///
/// According to the WordPress REST API Handbook:
/// - The 'rendered' field contains the HTML content of the post, transformed for display.
/// - The 'protected' field indicates whether the content is password-protected.
///
/// For more information, see:
/// https://developer.wordpress.org/rest-api/reference/posts/#schema-content
@immutable
final class Content {
  /// Creates a new [Content] instance.
  ///
  /// [protected] is required and indicates whether the content is password-protected.
  /// [rendered] is optional and contains the HTML content of the post.
  /// [raw] is optional and contains the content as stored, with block markup.
  const Content({
    required this.protected,
    this.rendered,
    this.raw,
  });

  /// Creates a [Content] instance from a JSON map.
  ///
  /// This factory constructor is used to deserialize JSON data returned by the WordPress REST API.
  /// It handles potential null values and type casting for the 'rendered' and 'protected' fields.
  factory Content.fromJson(Map<String, dynamic> json) {
    return Content(
      rendered: castOrElse(json['rendered']),
      raw: castOrElse(json['raw']),
      protected: castOrElse(json['protected'], orElse: () => false)!,
    );
  }

  /// The HTML content of the post, transformed for display.
  ///
  /// This field may be null if the content is not available or not requested.
  final String? rendered;

  /// The content as it is stored, with its block markup and shortcodes.
  ///
  /// Only sent for requests with [RequestContext.edit]. Edit this, not
  /// [rendered], when the text goes back to the server.
  final String? raw;

  /// Indicates whether the content is password-protected.
  ///
  /// If true, the full content may not be available without authentication.
  final bool protected;

  /// The rendered content as plain text: no HTML tags, and entities such as
  /// `&#8217;` turned into characters. Empty when [rendered] is null.
  String get parsedText =>
      _parsedTexts[this] ??= parseHtmlString(rendered ?? '');

  /// Kept because widgets read [parsedText] on every build.
  static final Expando<String> _parsedTexts = Expando();

  /// Converts the [Content] instance to a JSON map.
  ///
  /// This method is useful for serializing the content data, potentially for sending
  /// updates back to the WordPress REST API.
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'rendered': rendered,
      'protected': protected,
      if (raw != null) 'raw': raw,
    };
  }

  @override
  String toString() =>
      'Content(rendered: $rendered, raw: $raw, protected: $protected)';

  @override
  bool operator ==(covariant Content other) {
    if (identical(this, other)) {
      return true;
    }

    return other.rendered == rendered &&
        other.raw == raw &&
        other.protected == protected;
  }

  @override
  int get hashCode => Object.hash(rendered, raw, protected);
}
