import 'package:wordpress_client/flutter.dart';

/// Picks the copy of an uploaded image to show.
extension MediaImageSize on Media {
  /// The address of the smallest copy that is sharp at [width] logical pixels
  /// on a screen with [pixelRatio], or of the original when no copy is large
  /// enough.
  ///
  /// WordPress keeps several sizes of every upload. Copies cropped to another
  /// shape, such as the square thumbnail, are left out unless [allowCropped].
  String? imageUrl({
    required double width,
    required double pixelRatio,
    bool allowCropped = false,
  }) {
    final details = mediaDetails;
    final fullWidth = details?.width;
    final fullHeight = details?.height;
    final needed = width * pixelRatio;

    String? best;
    int? bestWidth;
    for (final size in details?.sizes?.values ?? const <SizeValue>[]) {
      final SizeValue(width: w, height: h, :sourceUrl) = size;
      if (w == null || h == null || h == 0 || sourceUrl == null || w < needed) {
        continue;
      }

      // Heights are rounded to whole pixels, so allow one either way.
      final cropped =
          fullWidth != null &&
          fullHeight != null &&
          fullWidth > 0 &&
          (w * fullHeight / fullWidth - h).abs() > 1.5;
      if ((allowCropped || !cropped) && (bestWidth == null || w < bestWidth)) {
        best = sourceUrl;
        bestWidth = w;
      }
    }

    return best ?? sourceUrl;
  }
}
