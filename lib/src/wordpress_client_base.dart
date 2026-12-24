// ignore_for_file: unnecessary_lambdas

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:path/path.dart';

import 'constants.dart';
import 'interface_key.dart';
import 'library_exports.dart';
import 'request_executor_base.dart';
import 'utilities/codable_map/codable_map.dart';
import 'utilities/find_rest_api.dart';
import 'utilities/helpers.dart';
import 'utilities/io/http_adapter.dart';
import 'utilities/plain_permalink_interceptor.dart';
import 'utilities/rest_root.dart';

part 'internal_requester.dart';
part 'requests/request_interface_base.dart';

/// The main class for interacting with the WordPress REST API.
///
/// This class provides methods to initialize the client, register interfaces,
/// and perform various operations on WordPress resources.
///
/// Example usage:
/// ```dart
/// final client = WordpressClient(
///   baseUrl: Uri.parse('https://example.com/wp-json/wp/v2'),
///   bootstrapper: (builder) => builder
///     .withDefaultAuthorization(
///       WordpressAuth.applicationPassword('username', 'app_password')
///     )
///     .build(),
/// );
///
/// // Get posts
/// final posts = await client.posts.list(ListPostRequest());
/// ```
final class WordpressClient implements IDisposable {
  /// Creates a new [WordpressClient] instance.
  ///
  /// [baseUrl] is the base URL of the WordPress site's REST API.
  /// [bootstrapper] is an optional function to configure the client.
  ///
  /// Throws an [ArgumentError] if the provided URL is invalid.
  ///
  /// Example:
  /// ```dart
  /// final client = WordpressClient(
  ///   baseUrl: Uri.parse('https://example.com/wp-json/wp/v2'),
  ///   bootstrapper: (builder) => builder
  ///     .withDefaultAuthorization(
  ///       AppPasswordAuth(userName: 'username', password: 'app_password')
  ///     )
  ///     .build(),
  /// );
  /// ```
  factory WordpressClient({
    required Uri baseUrl,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    if (!baseUrl.isAbsolute) {
      throw ArgumentError(
        'The provided url is relative. Base URLs should always be an absolute URL.',
        'baseUrl',
      );
    }

    if (!isValidPortNumber(baseUrl.port)) {
      throw ArgumentError(
        'The provided port number is invalid. Port numbers should be between 1 and 65535.',
        'baseUrl',
      );
    }

    if (!isValidRestApiUrl(baseUrl)) {
      throw ArgumentError(
        'The provided url is invalid. The REST API path should be appended to the base URL.',
        'baseUrl',
      );
    }

    var configuration = const BootstrapConfiguration();

    if (bootstrapper != null) {
      configuration = bootstrapper(BootstrapBuilder());
    }

    final typeMap = CodableMap();
    final interfaces = <InterfaceKey<dynamic>, dynamic>{};
    final client = Dio()..httpClientAdapter = createHttpAdapter();
    final middlewares = configuration.middlewares ?? <IWordpressMiddleware>[];

    return WordpressClient._(
      InternalRequester.configure(
        baseUrl,
        client,
        typeMap,
        configuration,
      ),
      typeMap,
      interfaces,
      middlewares,
    );
  }

  /// Creates a [WordpressClient] by deriving the REST base from a site root URL.
  ///
  /// This is a convenience for when you only know the site URL (e.g. https://example.com)
  /// and don't want to construct the REST path manually. The resulting base URL will be
  /// `siteUrl + /wp-json/wp/v2` (respecting any subdirectory path on the site URL).
  ///
  /// Example:
  /// ```dart
  /// final client = WordpressClient.forSite(
  ///   siteUrl: Uri.parse('https://example.com'),
  /// );
  /// ```
  factory WordpressClient.forSite({
    required Uri siteUrl,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    if (!siteUrl.isAbsolute) {
      throw ArgumentError(
        'The provided url is relative. Site URLs should always be an absolute URL.',
        'siteUrl',
      );
    }

    // Build the REST base as: <siteUrl>/<existing-path...>/wp-json/wp/v2
    final restBase = siteUrl.replace(
      pathSegments: [
        ...siteUrl.pathSegments,
        'wp-json',
        'wp',
        'v2',
      ],
    );

    return WordpressClient(
      baseUrl: restBase,
      bootstrapper: bootstrapper,
    );
  }

  /// Creates a [WordpressClient] for a site hosted on WordPress.com, or a
  /// self-hosted site connected through Jetpack, via
  /// `https://public-api.wordpress.com/wp/v2/sites/<site>`.
  ///
  /// [site] is the site's domain (`example.wordpress.com`, or a custom
  /// domain) or its numeric ID. [accessToken] is an OAuth2 token from
  /// [WordpressComOAuth]; without one only public content can be read.
  ///
  /// ```dart
  /// final client = WordpressClient.forWordpressCom(
  ///   site: 'example.wordpress.com',
  ///   accessToken: token.accessToken,
  /// );
  /// final posts = await client.posts.list(ListPostRequest());
  /// ```
  ///
  /// The `wp/v2` routes and `client.resource(namespace: ...)` work as on a
  /// self-hosted site. Features that rely on self-hosted plugins or
  /// `wp-json` URLs (JWT and application passwords, GraphQL, the
  /// application password flow) do not apply on WordPress.com.
  factory WordpressClient.forWordpressCom({
    required String site,
    String? accessToken,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    // Accept a pasted site URL too: https://example.wordpress.com/
    final parsed = Uri.tryParse(site.trim());
    final trimmed =
        parsed != null && parsed.host.isNotEmpty ? parsed.host : site.trim();
    if (trimmed.isEmpty || trimmed.contains('/')) {
      throw ArgumentError.value(
        site,
        'site',
        'Pass the site domain or ID, e.g. example.wordpress.com',
      );
    }

    return WordpressClient(
      baseUrl: Uri.https(wordpressComApiHost, '/wp/v2/sites/$trimmed'),
      bootstrapper: (builder) {
        if (accessToken != null) {
          builder.withDefaultAuthorization(BearerTokenAuth(accessToken));
        }

        return bootstrapper?.call(builder) ?? builder.build();
      },
    );
  }

  /// Creates a [WordpressClient] instance without a base URL.
  ///
  /// This constructor is useful when you don't know the base URL at initialization time.
  /// Note that operations requiring the base URL will throw exceptions until [reconfigure] is called with a valid URL.
  ///
  /// [instance] is an optional Dio instance to use for HTTP requests.
  /// [bootstrapper] is an optional function to configure the client.
  ///
  /// Example:
  /// ```dart
  /// final client = WordpressClient.generic(
  ///   bootstrapper: (builder) => builder
  ///     .withDefaultAuthorization(
  ///       AppPasswordAuth(userName: 'username', password: 'app_password')
  ///     )
  ///     .build(),
  /// );
  ///
  /// // Later, when you know the base URL:
  /// client.reconfigure(baseUri: Uri.parse('https://example.com/wp-json/wp/v2'));
  /// ```
  factory WordpressClient.generic({
    Dio? instance,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    var configuration = const BootstrapConfiguration();

    if (bootstrapper != null) {
      configuration = bootstrapper(BootstrapBuilder());
    }

    final typeMap = CodableMap();
    final interfaces = <InterfaceKey<dynamic>, dynamic>{};
    final client =
        instance ?? (Dio()..httpClientAdapter = createHttpAdapter());
    final middlewares = configuration.middlewares ?? <IWordpressMiddleware>[];

    return WordpressClient._(
      InternalRequester.configure(
        null,
        client,
        typeMap,
        configuration,
      ),
      typeMap,
      interfaces,
      middlewares,
    );
  }

  WordpressClient._(
    this._requester,
    this._typeMap,
    this._interfaces,
    this._middlewares,
  ) {
    _initialize();
  }

  /// Creates a [WordpressClient] instance with a custom Dio instance.
  ///
  /// This constructor is useful when you need to customize the Dio instance used for HTTP requests.
  ///
  /// [baseUrl] is the base URL of the WordPress site's REST API.
  /// [instance] is the custom Dio instance to use.
  /// [bootstrapper] is an optional function to configure the client.
  ///
  /// Example:
  /// ```dart
  /// final dio = Dio()..interceptors.add(CustomInterceptor());
  /// final client = WordpressClient.fromDioInstance(
  ///   baseUrl: Uri.parse('https://example.com/wp-json/wp/v2'),
  ///   instance: dio,
  ///   bootstrapper: (builder) => builder
  ///     .withDefaultAuthorization(
  ///       AppPasswordAuth(userName: 'username', password: 'app_password')
  ///     )
  ///     .build(),
  /// );
  /// ```
  factory WordpressClient.fromDioInstance({
    required Uri baseUrl,
    required Dio instance,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    if (!baseUrl.isAbsolute) {
      throw ArgumentError(
        'The provided url is relative. Base URLs should always be an absolute URL.',
        'baseUrl',
      );
    }

    if (!isValidPortNumber(baseUrl.port)) {
      throw ArgumentError(
        'The provided port number is invalid. Port numbers should be between 1 and 65535.',
        'baseUrl',
      );
    }

    if (!isValidRestApiUrl(baseUrl)) {
      throw ArgumentError(
        'The provided url is invalid. The REST API path should be appended to the base URL.',
        'baseUrl',
      );
    }

    var configuration = const BootstrapConfiguration();

    if (bootstrapper != null) {
      configuration = bootstrapper(BootstrapBuilder());
    }

    final typeMap = CodableMap();
    final interfaces = <InterfaceKey<dynamic>, dynamic>{};
    final middlewares = configuration.middlewares ?? <IWordpressMiddleware>[];

    return WordpressClient._(
      InternalRequester.configure(
        baseUrl,
        instance,
        typeMap,
        configuration,
      ),
      typeMap,
      interfaces,
      middlewares,
    );
  }

  /// Deprecated constructor. Use [WordpressClient] instead.
  @Deprecated(
    'Use WordpressClient() constructor instead. This is no longer required.',
  )
  factory WordpressClient.initialize({
    required Uri baseUrl,
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    return WordpressClient(
      baseUrl: baseUrl,
      bootstrapper: bootstrapper,
    );
  }

  final InternalRequester _requester;
  final CodableMap _typeMap;
  bool _isDisposed = false;
  final Map<InterfaceKey<dynamic>, dynamic> _interfaces;
  final List<IWordpressMiddleware> _middlewares;
  WordpressDiscovery? _discovery;
  bool _hasInitialized = false;

  /// The base URL of this WordPress REST API instance.
  Uri get baseUrl => _requester.baseUrl;

  /// The path component of the base URL.
  String get path => baseUrl.path;

  /// The root of the site this client talks to: [baseUrl] without its REST
  /// path, e.g. `https://example.com/blog` for
  /// `https://example.com/blog/wp-json/wp/v2`. For a WordPress.com client
  /// it is the site's domain when the site was given by domain.
  Uri get siteUrl {
    final segments = baseUrl.pathSegments;

    // public-api.wordpress.com/wp/v2/sites/<site>: the site is its domain.
    if (isWordpressComApiUrl(baseUrl)) {
      final site = segments[segments.indexOf('sites') + 1];
      if (site.contains('.')) {
        return Uri.https(site);
      }
    }

    return Uri(
      scheme: baseUrl.scheme,
      userInfo: baseUrl.userInfo,
      host: baseUrl.host,
      port: baseUrl.hasPort ? baseUrl.port : null,
      pathSegments: sitePathSegments(baseUrl) ?? segments,
    );
  }

  /// A new client for another site of a multisite network (or any other
  /// WordPress site), configured like this one.
  ///
  /// [site] is the other site's root. A relative URI is resolved against
  /// [siteUrl], which suits sub-directory networks; pass an absolute one for
  /// sub-domain networks:
  ///
  /// ```dart
  /// final auth = WordpressAuth.appPassword(user: 'admin', appPassword: pw);
  /// final shop = client.forNetworkSite(
  ///   Uri.parse('/shop/'),
  ///   bootstrapper: (b) => b.withDefaultAuthorization(auth).build(),
  /// );
  /// final blog = client.forNetworkSite(Uri.parse('https://blog.example.com'));
  /// ```
  ///
  /// Timeouts, headers, the user agent, retry, deduplication and
  /// concurrency settings, Dio interceptors and the HTTP adapter carry over.
  /// The default authorization and the middlewares do not, since they hold
  /// per-site state (tokens, queued writes); add them in [bootstrapper],
  /// which receives the copied settings. Interfaces registered with
  /// [register] are not copied either.
  WordpressClient forNetworkSite(
    Uri site, {
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
  }) {
    final root = site.isAbsolute ? site : siteUrl.resolveUri(site);
    final sitePath = root.pathSegments.where((s) => s.isNotEmpty);
    // The other site is on the same WordPress, so its REST URLs look the same.
    final rootLength = restRootLength(baseUrl);
    final prefix =
        rootLength == null ? 'wp-json' : baseUrl.pathSegments[rootLength - 1];
    final restBase = _requester._hasPlainPermalinks
        ? root.replace(
            pathSegments: [...sitePath, ''],
            queryParameters: {'rest_route': '/wp/v2'},
          )
        : root.replace(pathSegments: [...sitePath, prefix, 'wp', 'v2']);

    final current = _requester._configuration;
    final builder = BootstrapBuilder.fromConfiguration(current)
        .withoutDefaultAuthorization()
        .withoutMiddlewares();

    return WordpressClient.fromDioInstance(
      baseUrl: restBase,
      instance: Dio()..httpClientAdapter = _requester._client.httpClientAdapter,
      bootstrapper: (_) => (bootstrapper?.call(builder) ?? builder.build())
          .copyWith(connectTimeout: current.connectTimeout),
    );
  }

  /// Indicates whether this [WordpressClient] instance has been disposed.
  bool get disposed => _isDisposed;

  /// Returns true if this instance is running in debug mode (i.e., with Dio's LogInterceptor attached).
  bool get isDebugMode => _requester._isDebugMode;

  /// Returns true if a valid default authorization is set for all requests.
  bool get hasValidDefaultAuthorization {
    if (_requester._defaultAuthorization == null) {
      return false;
    }

    return _requester._defaultAuthorization!.isValidAuth;
  }

  /// Returns true if the WordPress site discovery process has been completed.
  bool get discoveryCompleted => _discovery != null;

  /// Interface for operations on the current authorized user.
  ///
  /// Available operations:
  /// - Retrieve (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final currentUser = await client.me.retrieve(RetrieveMeRequest());
  /// print(currentUser.name);
  /// ```
  MeInterface get me => get<MeInterface>('me');

  /// Interface for operations on posts.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final posts = await client.posts.list(ListPostsRequest());
  /// for (final post in posts) {
  ///   print(post.title);
  /// }
  /// ```
  PostsInterface get posts => get<PostsInterface>('posts');

  /// Interface for operations on pages.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final pages = await client.pages.list(ListPagesRequest());
  /// for (final page in pages) {
  ///   print(page.title);
  /// }
  /// ```
  PagesInterface get pages => get<PagesInterface>('pages');

  /// Interface for operations on site editor templates.
  TemplatesInterface get templates => get<TemplatesInterface>('templates');

  /// Interface for operations on site editor template parts.
  TemplatePartsInterface get templateParts =>
      get<TemplatePartsInterface>('template-parts');

  /// Interfaces for site editor template revisions.
  TemplateRevisionsInterface get templateRevisions =>
      get<TemplateRevisionsInterface>('template-revisions');
  TemplatePartRevisionsInterface get templatePartRevisions =>
      get<TemplatePartRevisionsInterface>('template-part-revisions');

  /// Interface for Site Navigations.
  NavigationsInterface get navigations =>
      get<NavigationsInterface>('navigations');

  /// Interfaces for Editor Blocks and Block Types.
  BlocksInterface get blocks => get<BlocksInterface>('blocks');
  BlockTypesInterface get blockTypes => get<BlockTypesInterface>('block-types');
  BlockRendererInterface get blockRenderer =>
      get<BlockRendererInterface>('block-renderer');
  BlockDirectoryInterface get blockDirectory =>
      get<BlockDirectoryInterface>('block-directory');
  PatternDirectoryInterface get patternDirectory =>
      get<PatternDirectoryInterface>('pattern-directory');

  /// Interfaces for navigation revisions and autosaves.
  NavigationRevisionsInterface get navigationRevisions =>
      get<NavigationRevisionsInterface>('navigation-revisions');
  NavigationAutosavesInterface get navigationAutosaves =>
      get<NavigationAutosavesInterface>('navigation-autosaves');

  /// Interfaces for Classic Menus (menus, menu-items, menu-locations)
  MenusInterface get menus => get<MenusInterface>('menus');
  MenuItemsInterface get menuItems => get<MenuItemsInterface>('menu-items');
  MenuLocationsInterface get menuLocations =>
      get<MenuLocationsInterface>('menu-locations');

  /// Interfaces for Widgets, Sidebars and WordpressWidget Types
  WidgetsInterface get widgets => get<WidgetsInterface>('widgets');
  SidebarsInterface get sidebars => get<SidebarsInterface>('sidebars');
  WidgetTypesInterface get widgetTypes =>
      get<WidgetTypesInterface>('widget-types');

  /// Interface for operations on categories.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final categories = await client.categories.list(ListCategoriesRequest());
  /// for (final category in categories) {
  ///   print(category.name);
  /// }
  /// ```
  CategoryInterface get categories => get<CategoryInterface>('categories');

  /// Interface for operations on comments.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final comments = await client.comments.list(ListCommentsRequest());
  /// for (final comment in comments) {
  ///   print(comment.content);
  /// }
  /// ```
  CommentInterface get comments => get<CommentInterface>('comments');

  /// Interface for operations on media.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final mediaItems = await client.media.list(ListMediaRequest());
  /// for (final item in mediaItems) {
  ///   print(item.sourceUrl);
  /// }
  /// ```
  MediaInterface get media => get<MediaInterface>('media');

  /// Interface for operations on tags.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final tags = await client.tags.list(ListTagsRequest());
  /// for (final tag in tags) {
  ///   print(tag.name);
  /// }
  /// ```
  TagInterface get tags => get<TagInterface>('tags');

  /// Interface for operations on users.
  ///
  /// Available operations:
  /// - List
  /// - Retrieve
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final users = await client.users.list(ListUsersRequest());
  /// for (final user in users) {
  ///   print(user.name);
  /// }
  /// ```
  UsersInterface get users => get<UsersInterface>('users');

  /// Interface for search operations.
  ///
  /// Available operations:
  /// - List
  ///
  /// Example:
  /// ```dart
  /// final searchResults = await client.search.list(ListSearchRequest(search: 'WordPress'));
  /// for (final result in searchResults) {
  ///   print(result.title);
  /// }
  /// ```
  SearchInterface get search => get<SearchInterface>('search');

  /// Interface for post types.
  TypesInterface get types => get<TypesInterface>('types');

  /// Interface for the Abilities API (`/wp-abilities/v1`, WordPress 6.9+).
  AbilitiesInterface get abilities => get<AbilitiesInterface>('abilities');

  /// Interface for post statuses.
  StatusesInterface get statuses => get<StatusesInterface>('statuses');

  /// Interface for taxonomies.
  TaxonomiesInterface get taxonomies => get<TaxonomiesInterface>('taxonomies');

  /// Interface for site settings.
  SettingsInterface get settings => get<SettingsInterface>('settings');

  /// Interface for themes.
  ThemesInterface get themes => get<ThemesInterface>('themes');

  /// Interface for global styles.
  GlobalStylesInterface get globalStyles =>
      get<GlobalStylesInterface>('global-styles');

  /// GraphQL interface (WPGraphQL and similar plugins)
  ///
  /// Example:
  /// ```dart
  /// final res = await client.graphql.query<List<PostSummary>>(
  ///   document: 'query MyQuery { posts(first: 5) { nodes { id title } } }',
  ///   parseData: (data) {
  ///     final nodes = (data['posts']?['nodes'] as List<dynamic>? ?? const [])
  ///         .cast<Map<String, dynamic>>();
  ///     return nodes.map((e) => PostSummary.fromJson(e)).toList();
  ///   },
  /// );
  /// ```
  GraphQLInterface get graphql => get<GraphQLInterface>('graphql');

  /// Interface for running several writes in one request
  /// (`/wp-json/batch/v1`).
  ///
  /// ```dart
  /// await client.batch.run([
  ///   BatchOperation.create('posts', body: {'title': 'A'}),
  ///   BatchOperation.delete('posts', 13),
  /// ]);
  /// ```
  BatchInterface get batch => get<BatchInterface>('batch');

  /// Interfaces for revisions.
  PostRevisionsInterface get postRevisions =>
      get<PostRevisionsInterface>('post-revisions');
  PageRevisionsInterface get pageRevisions =>
      get<PageRevisionsInterface>('page-revisions');

  /// Interface for operations on application passwords.
  ///
  /// Available operations:
  /// - List (Requires Authorization)
  /// - Create (Requires Authorization)
  /// - Update (Requires Authorization)
  /// - Retrieve (Requires Authorization)
  /// - Delete (Requires Authorization)
  ///
  /// Example:
  /// ```dart
  /// final appPasswords = await client.applicationPasswords.list(ListApplicationPasswordsRequest());
  /// for (final password in appPasswords) {
  ///   print(password.name);
  /// }
  /// ```
  ApplicationPasswordsInterface get applicationPasswords =>
      get<ApplicationPasswordsInterface>('application-passwords');

  /// Indicates whether the client has been initialized successfully.
  bool get isReady => _hasInitialized && _requester.hasBaseURL;

  /// Returns the WordPress site discovery information.
  ///
  /// Throws a [DiscoveryPendingException] if discovery hasn't been performed yet.
  WordpressDiscovery get discovery {
    if (_discovery == null) {
      throw DiscoveryPendingException();
    }

    return _discovery!;
  }

  /// Checks if the provided URL is valid.
  ///
  /// Returns true if the URL is absolute and has a valid port number.
  static bool isValidUrl(String url) {
    final uri = Uri.tryParse(url);

    if (uri == null) {
      return false;
    }

    if (!uri.isAbsolute) {
      return false;
    }

    if (!isValidPortNumber(uri.port)) {
      return false;
    }

    return true;
  }

  /// Initializes all the built-in interfaces and other services.
  void _initialize() {
    if (_hasInitialized) {
      return;
    }

    _registerInternalInterfaces();
    _hasInitialized = true;
  }

  @Deprecated(
    'Calling this is no longer required. We are initializing from the constructor itself.',
  )
  void initialize() {
    // Hi! I really don't want to break anyone's code (again). So just leaving this here :P
    // Hope you are having a great day!
  }

  void _registerInternalInterfaces() {
    register<MeInterface, User>(
      interface: MeInterface(),
      key: 'me',
      decoder: (json) => User.fromJson(json),
      encoder: (dynamic user) => (user as User).toJson(),
    );

    register<PostsInterface, Post>(
      interface: PostsInterface(),
      key: 'posts',
      decoder: (json) => Post.fromJson(json),
      encoder: (dynamic post) => (post as Post).toJson(),
    );

    register<CategoryInterface, Category>(
      interface: CategoryInterface(),
      key: 'categories',
      decoder: Category.fromJson,
      encoder: (dynamic category) => (category as Category).toJson(),
    );

    register<CommentInterface, Comment>(
      interface: CommentInterface(),
      key: 'comments',
      decoder: (json) => Comment.fromJson(json),
      encoder: (dynamic comment) => (comment as Comment).toJson(),
    );

    register<MediaInterface, Media>(
      interface: MediaInterface(),
      key: 'media',
      decoder: (json) => Media.fromJson(json),
      encoder: (dynamic media) => (media as Media).toJson(),
    );

    register<TagInterface, Tag>(
      interface: TagInterface(),
      key: 'tags',
      decoder: (json) => Tag.fromJson(json),
      encoder: (dynamic tag) => (tag as Tag).toJson(),
    );

    register<UsersInterface, User>(
      interface: UsersInterface(),
      key: 'users',
      decoder: (json) => User.fromJson(json),
      encoder: (dynamic user) => (user as User).toJson(),
    );

    register<SearchInterface, Search>(
      interface: SearchInterface(),
      key: 'search',
      decoder: (json) => Search.fromJson(json),
      encoder: (dynamic search) => (search as Search).toJson(),
    );

    // Blocks suite
    register<BlocksInterface, Block>(
      interface: BlocksInterface(),
      key: 'blocks',
      decoder: (json) => Block.fromJson(json),
      encoder: (dynamic b) => (b as Block).toJson(),
    );

    register<BlockTypesInterface, BlockType>(
      interface: BlockTypesInterface(),
      key: 'block-types',
      decoder: (json) => BlockType.fromJson(json),
      encoder: (dynamic bt) => (bt as BlockType).self,
    );

    register<BlockRendererInterface, RenderedBlock>(
      interface: BlockRendererInterface(),
      key: 'block-renderer',
      decoder: (json) => RenderedBlock.fromJson(json),
      encoder: (dynamic r) => (r as RenderedBlock).self,
    );

    register<BlockDirectoryInterface, BlockDirectoryItem>(
      interface: BlockDirectoryInterface(),
      key: 'block-directory',
      decoder: (json) => BlockDirectoryItem.fromJson(json),
      encoder: (dynamic i) => (i as BlockDirectoryItem).self,
    );

    register<PatternDirectoryInterface, PatternDirectoryItem>(
      interface: PatternDirectoryInterface(),
      key: 'pattern-directory',
      decoder: (json) => PatternDirectoryItem.fromJson(json),
      encoder: (dynamic i) => (i as PatternDirectoryItem).self,
    );

    register<TypesInterface, PostType>(
      interface: TypesInterface(),
      key: 'types',
      decoder: (json) => PostType.fromJson(json),
      encoder: (dynamic t) => (t as PostType).toJson(),
    );

    register<StatusesInterface, PostStatus>(
      interface: StatusesInterface(),
      key: 'statuses',
      decoder: (json) => PostStatus.fromJson(json),
      encoder: (dynamic s) => (s as PostStatus).toJson(),
    );

    register<TaxonomiesInterface, Taxonomy>(
      interface: TaxonomiesInterface(),
      key: 'taxonomies',
      decoder: (json) => Taxonomy.fromJson(json),
      encoder: (dynamic t) => (t as Taxonomy).toJson(),
    );

    register<SettingsInterface, Settings>(
      interface: SettingsInterface(),
      key: 'settings',
      decoder: (json) => Settings.fromJson(json),
      encoder: (dynamic s) => (s as Settings).toJson(),
    );

    register<ThemesInterface, WordpressTheme>(
      interface: ThemesInterface(),
      key: 'themes',
      decoder: (json) => WordpressTheme.fromJson(json),
      encoder: (dynamic t) => (t as WordpressTheme).toJson(),
    );

    register<GlobalStylesInterface, GlobalStyles>(
      interface: GlobalStylesInterface(),
      key: 'global-styles',
      decoder: (json) => GlobalStyles.fromJson(json),
      encoder: (dynamic g) => (g as GlobalStyles).toJson(),
    );

    register<PostRevisionsInterface, Revision>(
      interface: PostRevisionsInterface(),
      key: 'post-revisions',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    register<PageRevisionsInterface, Revision>(
      interface: PageRevisionsInterface(),
      key: 'page-revisions',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    register<PagesInterface, WordpressPage>(
      interface: PagesInterface(),
      key: 'pages',
      decoder: (json) => WordpressPage.fromJson(json),
      encoder: (dynamic page) => (page as WordpressPage).toJson(),
    );

    register<ApplicationPasswordsInterface, ApplicationPassword>(
      interface: ApplicationPasswordsInterface(),
      key: 'application-passwords',
      decoder: (json) => ApplicationPassword.fromJson(json),
      encoder: (dynamic appPassword) =>
          (appPassword as ApplicationPassword).toJson(),
    );

    // Templates suite
    register<TemplatesInterface, Template>(
      interface: TemplatesInterface(),
      key: 'templates',
      decoder: (json) => Template.fromJson(json),
      encoder: (dynamic t) => (t as Template).toJson(),
    );

    register<TemplatePartsInterface, TemplatePart>(
      interface: TemplatePartsInterface(),
      key: 'template-parts',
      decoder: (json) => TemplatePart.fromJson(json),
      encoder: (dynamic t) => (t as TemplatePart).toJson(),
    );

    register<TemplateRevisionsInterface, Revision>(
      interface: TemplateRevisionsInterface(),
      key: 'template-revisions',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    register<TemplatePartRevisionsInterface, Revision>(
      interface: TemplatePartRevisionsInterface(),
      key: 'template-part-revisions',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    // Navigations suite
    register<NavigationsInterface, Navigation>(
      interface: NavigationsInterface(),
      key: 'navigations',
      decoder: (json) => Navigation.fromJson(json),
      encoder: (dynamic n) => (n as Navigation).toJson(),
    );

    register<NavigationRevisionsInterface, Revision>(
      interface: NavigationRevisionsInterface(),
      key: 'navigation-revisions',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    register<NavigationAutosavesInterface, Revision>(
      interface: NavigationAutosavesInterface(),
      key: 'navigation-autosaves',
      decoder: (json) => Revision.fromJson(json),
      encoder: (dynamic r) => (r as Revision).toJson(),
    );

    // Classic Menus suite
    register<MenusInterface, NavMenu>(
      interface: MenusInterface(),
      key: 'menus',
      decoder: (json) => NavMenu.fromJson(json),
      encoder: (dynamic m) => (m as NavMenu).toJson(),
    );

    register<MenuItemsInterface, NavMenuItem>(
      interface: MenuItemsInterface(),
      key: 'menu-items',
      decoder: (json) => NavMenuItem.fromJson(json),
      encoder: (dynamic mi) => (mi as NavMenuItem).toJson(),
    );

    register<MenuLocationsInterface, MenuLocation>(
      interface: MenuLocationsInterface(),
      key: 'menu-locations',
      decoder: (json) => MenuLocation.fromJson(json),
      encoder: (dynamic ml) => (ml as MenuLocation).toJson(),
    );

    // Widgets suite
    register<WidgetsInterface, WordpressWidget>(
      interface: WidgetsInterface(),
      key: 'widgets',
      decoder: (json) => WordpressWidget.fromJson(json),
      encoder: (dynamic w) => (w as WordpressWidget).toJson(),
    );

    register<SidebarsInterface, Sidebar>(
      interface: SidebarsInterface(),
      key: 'sidebars',
      decoder: (json) => Sidebar.fromJson(json),
      encoder: (dynamic s) => (s as Sidebar).toJson(),
    );

    register<WidgetTypesInterface, WidgetType>(
      interface: WidgetTypesInterface(),
      key: 'widget-types',
      decoder: (json) => WidgetType.fromJson(json),
      encoder: (dynamic wt) => (wt as WidgetType).toJson(),
    );

    register<AbilitiesInterface, Ability>(
      interface: AbilitiesInterface(),
      key: 'abilities',
      decoder: (json) => Ability.fromJson(json),
      encoder: (dynamic a) => (a as Ability).toJson(),
    );
    _registerResponseType<AbilityCategory>(
      decoder: (json) => AbilityCategory.fromJson(json),
      encoder: (dynamic c) => (c as AbilityCategory).toJson(),
    );

    register<BatchInterface, BatchResult>(
      interface: BatchInterface(),
      key: 'batch',
      decoder: (json) => const BatchResult(failed: false, responses: []),
      encoder: (dynamic r) => <String, dynamic>{},
    );

    // GraphQL interface (no default type registration required)
    register<GraphQLInterface, Map<String, dynamic>>(
      interface: GraphQLInterface(),
      key: 'graphql',
      // We don't decode GraphQL data here to a specific model; the interface callers
      // provide parseData. Keep a minimal JSON codec to satisfy registration.
      decoder: (json) => json as Map<String, dynamic>,
      encoder: (dynamic m) => m as Map<String, dynamic>,
    );
  }

  /// Called to initialize an interface.
  /// All interfaces inherit from [IRequestInterface] abstract class, which provides internal requester instance and other functions.
  ///
  /// [key] must be unique to this instance of [WordpressClient] as this will be used to indentify the instance & the response type used by the interface requests.
  ///
  /// [interface] is instance of interface type [T]
  ///
  /// [decoder] is a function that takes a json object and returns an instance of [T]
  ///
  /// [encoder] is a function that takes an instance of [T] and returns a json object
  /// These are required to decode and encode responses for this interface.
  ///
  /// [overwriteIfTypeExists] is a boolean that determines if the type should be overwritten if it already exists.
  /// `overriteIfTypeExists` is its old, deprecated spelling.
  ///
  /// Some keys are already occupied:
  /// - `me`
  /// - `posts`
  /// - `categories`
  /// - `comments`
  /// - `media`
  /// - `tags`
  /// - `users`
  /// - `search`
  /// - `pages`
  /// - `application-passwords`
  ///
  /// Example usage:
  ///
  /// ```dart
  /// await initInterface<UsersInterface, User>(
  ///   interface: CustomInterface(),
  ///   key: 'custom_interface_key',
  ///   responseDecoder: [CustomResponseObject].fromJson,
  ///   responseEncoder: (dynamic response) => (response as [CustomResponseObject]).toJson(),
  /// );
  /// ```
  ///
  void register<T extends IRequestInterface, E>({
    required T interface,
    required JsonEncoderCallback encoder,
    required JsonDecoderCallback<E> decoder,
    String? key,
    bool overwriteIfTypeExists = false,
    @Deprecated('Use overwriteIfTypeExists. Removed in 11.0.')
    bool? overriteIfTypeExists,
  }) {
    final interfaceKey = InterfaceKey<T>(key);

    if (_interfaces[interfaceKey] != null) {
      throw InterfaceExistException<T>();
    }

    _registerResponseType<E>(
      decoder: decoder,
      encoder: encoder,
      overwriteIfExists: overriteIfTypeExists ?? overwriteIfTypeExists,
    );

    interface._initInterface(
      requester: _requester,
      key: interfaceKey,
    );

    _interfaces[interfaceKey] = interface;
  }

  /// A typed client for a custom post type, custom taxonomy or plugin
  /// collection, without writing an interface class.
  ///
  /// [restBase] is the collection path (`events`); [namespace] is `wp/v2` for
  /// core-style routes or your plugin's, e.g. `my-plugin/v1`. [decoder] turns
  /// one JSON item into a [T]; [encoder] is only needed to pass models (rather
  /// than maps) to `create` / `update`.
  ///
  /// Calling this again with the same [namespace] and [restBase] returns the
  /// interface created the first time.
  ///
  /// ```dart
  /// final events = client.resource<Event>(
  ///   'events',
  ///   decoder: Event.fromJson,
  ///   encoder: (e) => e.toJson(),
  /// );
  /// final all = (await events.listAll()).dataOrThrow();
  /// ```
  ResourceInterface<T> resource<T>(
    String restBase, {
    required T Function(Map<String, dynamic> json) decoder,
    Map<String, dynamic> Function(T item)? encoder,
    String namespace = 'wp/v2',
    bool requireAuthForReads = false,
  }) {
    final key = 'resource:$namespace/$restBase';

    if (exists<ResourceInterface<T>>(key)) {
      return get<ResourceInterface<T>>(key);
    }

    register<ResourceInterface<T>, T>(
      interface: ResourceInterface<T>(
        restBase: restBase,
        namespace: namespace,
        requireAuthForReads: requireAuthForReads,
      ),
      key: key,
      decoder: (json) => decoder(json as Map<String, dynamic>),
      encoder: (dynamic item) => encoder == null
          ? throw StateError(
              'Pass an encoder to resource<$T>() to send models; '
              'plain maps work without one.',
            )
          : encoder(item as T),
      overwriteIfTypeExists: true,
    );

    return get<ResourceInterface<T>>(key);
  }

  /// Checks if an interface with the given Type [T] and [key] exists.
  bool exists<T>([String? key]) {
    return _interfaces[InterfaceKey<T>(key)] != null;
  }

  /// Registers a type to be used in [WordpressClient] Responses.
  ///
  /// This is called automatically on [register], During initializing of an interface.
  ///
  /// By default, all respones used inside [WordpressClient] library is registered. If you try to register them again, it will throw [MapAlreadyExistException] exception.
  ///
  /// [decoder] is a function that takes a json object and returns an instance of [E]
  /// [encoder] is a function that takes an instance of [E] and returns a json object
  /// These are required to decode and encode responses.
  ///
  /// [overwriteIfExists] is a boolean that determines if the type should be overwritten if it already exists.
  void _registerResponseType<E>({
    required JsonEncoderCallback encoder,
    required JsonDecoderCallback<E> decoder,
    bool overwriteIfExists = false,
  }) {
    _typeMap.addCodablePair<E>(
      decoder: decoder,
      encoder: encoder,
      overwrite: overwriteIfExists,
    );
  }

  /// Gets an initialized interface.
  ///
  /// [key] parameter is optional. However, getting result by specifing key is faster.
  ///
  /// All custom interfaces must inherit from [IRequestInterface] interface.
  ///
  /// Calling this method without initializing the custom interface using `initCustomInterface<T>(...)` will result in `InterfaceNotInitializedException`
  ///
  /// Example usage:
  ///
  /// ```dart
  /// await client.getCustomInterface<MyCustomInterface>().create((p1) => p1.build());
  /// ```
  ///
  T get<T extends IRequestInterface>([String? key]) {
    if (!isReady) {
      throw ClientNotReadyException();
    }

    final interfaceKey = InterfaceKey<T>(key);

    if (exists<T>(key)) {
      return _interfaces[interfaceKey] as T;
    }

    final interfacesOfType = _interfaces.values.whereType<T>();

    if (interfacesOfType.isEmpty) {
      throw InterfaceDoNotExistException(
        'The specified interface do not exist. (${typeOf<T>()}_$key)',
      );
    }

    final interface = interfacesOfType.first;

    if (!interface._hasInitilizedAlready) {
      throw InterfaceNotInitializedException<T>();
    }

    return interface;
  }

  void registerMiddleware(IWordpressMiddleware middleware) {
    if (_middlewares.contains(middleware)) {
      return;
    }

    unawaited(middleware.onLoad());

    _middlewares.add(middleware);

    reconfigure(
      bootstrapper: (builder) => builder.withMiddlewares(_middlewares).build(),
    );
  }

  void removeMiddleware(String name) {
    if (!_middlewares.any((element) => element.name == name)) {
      return;
    }

    final middleware =
        _middlewares.firstWhere((element) => element.name == name);

    unawaited(middleware.onUnload());
    _middlewares.remove(middleware);

    reconfigure(
      bootstrapper: (builder) => builder.withMiddlewares(_middlewares).build(),
    );
  }

  /// Clears default authorization if exists.
  void clearDefaultAuthorization() => _requester._removeDefaultAuthorization();

  /// Called to reconfigure the client with new settings.
  ///
  /// The default builder will contain all the previous settings.
  ///
  /// Only the settings that have changed since will be updated.
  @Deprecated('Prefer `reconfigure` instead.')
  void reconfigureClient(
    BootstrapConfiguration Function(BootstrapBuilder builder) bootstrapper, {
    Uri? baseUri,
  }) {
    if (baseUri != null && _requester._setBaseUrl(baseUri)) {
      clearDiscoveryCache();
    }

    return _requester.configure(
      bootstrapper(
        BootstrapBuilder.fromConfiguration(
          _requester._configuration,
        ),
      ),
    );
  }

  /// Called to reconfigure the client with new settings.
  ///
  /// The default builder will contain all the previous settings.
  ///
  /// Only the settings that have changed since will be updated.
  ///
  /// Pointing the client at a different origin (scheme, host or port) via
  /// [baseUri] drops the default authorization and the cached discovery data,
  /// so credentials are never sent to a site they were not meant for. Set the
  /// new credentials in [bootstrapper] of the same call to keep working.
  void reconfigure({
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
    Uri? baseUri,
  }) {
    if (baseUri != null && _requester._setBaseUrl(baseUri)) {
      clearDiscoveryCache();
    }

    if (bootstrapper != null) {
      _requester.configure(
        bootstrapper(
          BootstrapBuilder.fromConfiguration(
            _requester._configuration,
          ),
        ),
      );
    }
  }

  /// Fetches the discovery URL of the associated wordpress site and caches the response and returns the status as a boolean.
  ///
  /// The response object may allocate a decent amount of memory, it may be possible you wish to deallocate it.
  ///
  /// In that case, call `clearDiscoveryCache()` method to clear the cached discovery data.
  Future<bool> discover() async {
    if (_discovery != null) {
      return true;
    }

    final response = await _requester.discover();

    return response.map(
      onSuccess: (response) {
        _discovery = response.data;
        return _discovery != null;
      },
      onFailure: (response) {
        return false;
      },
    )!;
  }

  /// Creates a [WordpressClient] from whatever address a person types for
  /// their site (`example.com`, `https://example.com/blog/a-post/`).
  ///
  /// Looks up the REST API with [findRestApi], so it also works for sites in
  /// a sub-directory, with plain permalinks, or with a renamed `wp-json`.
  /// Throws a [DiscoveryFailedException] when no REST API is found.
  ///
  /// ```dart
  /// final client = await WordpressClient.connect('example.com');
  /// ```
  ///
  /// The site decides which address its API lives at. Before sending
  /// credentials to a site you do not know, call [findRestApi] yourself and
  /// check the host.
  static Future<WordpressClient> connect(
    String site, {
    BootstrapConfiguration Function(BootstrapBuilder builder)? bootstrapper,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    return WordpressClient(
      baseUrl: await findRestApi(site, timeout: timeout),
      bootstrapper: bootstrapper,
    );
  }

  /// Finds the REST API base URL (for [WordpressClient.new]) of the site at
  /// [site], an address as a person would type it.
  ///
  /// Reads the API link WordPress puts on every page, then falls back to the
  /// usual locations. `https` is assumed when [site] has no scheme, and an
  /// `https` site is never given an `http` API address.
  ///
  /// Throws an [ArgumentError] when [site] is not a web address, and a
  /// [DiscoveryFailedException] when no REST API is found there. Pass [dio]
  /// to use your own HTTP client.
  static Future<Uri> findRestApi(
    String site, {
    Duration timeout = const Duration(seconds: 20),
    Dio? dio,
  }) {
    return findRestApiBase(site, timeout: timeout, dio: dio);
  }

  static Future<WordpressDiscovery> discoverAndClose(Uri baseUri) async {
    if (!isValidUrl(baseUri.toString())) {
      throw ArgumentError(
        'The provided url is invalid. Base URLs should always be an absolute URL.',
      );
    }

    return using(
      WordpressClient(
        baseUrl: baseUri,
      ),
      (client) async {
        final response = await client.discover();

        if (!response) {
          throw DiscoveryFailedException();
        }

        return client.discovery;
      },
    );
  }

  /// Execute a raw [WordpressRequest] and get a [WordpressRawResponse].
  ///
  /// This is useful for custom endpoints or quick one-offs where you don't
  /// want to model a full request class/interface.
  Future<WordpressRawResponse> raw(WordpressRequest request) async {
    return _requester.raw(request);
  }

  /// Clears the stored discovery cache
  void clearDiscoveryCache() => _discovery = null;

  void clearMiddlewares() {
    for (final middleware in _middlewares) {
      unawaited(middleware.onUnload());
    }

    _middlewares.clear();

    reconfigure(
      bootstrapper: (builder) => builder.withMiddlewares(_middlewares).build(),
    );
  }

  static Future<bool> isWordpressSite(Uri uri) async {
    if (!uri.isAbsolute) {
      throw ArgumentError(
        'The provided url is invalid. Base URLs should always be an absolute URL.',
        'uri',
      );
    }

    // Check if the url contains other path than the base
    if (uri.pathSegments.length > 1) {
      throw ArgumentError(
        'The provided url appears to be invalid. Remove any extra path segments from the URL.',
        'uri',
      );
    }

    return guardAsync(
      function: () async {
        final client = Dio();

        final response = await client.getUri<String>(
          uri,
          options: Options(
            followRedirects: true,
            sendTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 20),
          ),
        );

        if (response.statusCode != 200) {
          client.close(force: true);
          return false;
        }

        final html = response.data ?? '';
        final headers = response.headers.map.map(
          (key, value) => MapEntry(key, value.join(', ')),
        );

        client.close(force: true);
        if (headers['X-Powered-By'] != null) {
          return headers['X-Powered-By']!.contains('WordPress');
        }

        if (headers['x-powered-by'] != null) {
          return headers['x-powered-by']!.contains('WordPress');
        }

        if (html.contains('wp-content')) {
          return true;
        }

        return false;
      },
      onError: (_, __) async {
        return false;
      },
    );
  }

  @override
  void dispose() {
    if (_isDisposed) {
      return;
    }

    clearDefaultAuthorization();
    clearDiscoveryCache();
    clearMiddlewares();
    _typeMap.clear();
    closeIdleConnections(_requester._client.httpClientAdapter);
    _isDisposed = true;
  }
}
