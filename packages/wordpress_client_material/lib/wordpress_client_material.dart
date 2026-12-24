/// Material widgets for WordPress apps, drawn with the theme of your app.
///
/// They hold no state of their own that matters: it lives in the controllers
/// of `package:wordpress_client_flutter`, which this library exports. Replace
/// a part through its builder, or a whole screen with your own widget on the
/// same controller.
library;

export 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

export 'src/post_list.dart';
export 'src/post_tiles.dart';
export 'src/sign_in_page.dart';
export 'src/strings.dart';
