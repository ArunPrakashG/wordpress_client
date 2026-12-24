/// Everything in `package:wordpress_client/wordpress_client.dart` except the
/// names that Flutter uses too, so it can be imported next to
/// `package:flutter/material.dart` without `hide`.
///
/// | Hidden     | Use instead         |
/// | ---------- | ------------------- |
/// | `Page`     | `WordpressPage`     |
/// | `Theme`    | `WordpressTheme`    |
/// | `Widget`   | `WordpressWidget`   |
/// | `Category` | `WordpressCategory` |
///
/// This library does not depend on Flutter.
library;

export 'wordpress_client.dart' hide Category, Page, Theme, Widget;
