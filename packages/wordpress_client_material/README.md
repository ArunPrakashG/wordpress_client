# wordpress_client_material

Material widgets for WordPress apps. They take their colors, type and corners
from your theme, so they look like the rest of the app.

```dart
final posts = client.pagedPosts();

Scaffold(body: PostList(posts: posts, onOpen: (post) => ...));

SignInPage(controller: signIn, icon: Image.asset('icon.png'));
```

## Change anything

- **The look:** change your theme.
- **A part:** `PostList` has a builder for the first post, the other posts,
  loading, empty and failed. `SignInPage` has one for the title, the fields,
  the problem and both buttons. `PostLead`, `PostTile` and `PostImage` also work
  on their own.
- **The words:** extend `WordpressStrings`.
- **The images:** pass an `imageProvider`, for a cache on the device say.
- **All of it:** draw your own widget on the same controller, from
  `wordpress_client_flutter`. Nothing is loaded again. The example does this
  while it runs.

Your app needs `material_ui`, the home of Material since Flutter 3.47. Widgets
from here do not see the theme of an app that still imports
`package:flutter/material.dart`.
