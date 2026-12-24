part of 'wordpress_client_base.dart';

typedef MiddlwareResponseTransformer = WordpressRawResponse Function(
  MiddlewareRawResponse data,
);

final class InternalRequester extends IRequestExecutor {
  InternalRequester.configure(
    this._baseUrl,
    this._client,
    this.codableMap, [
    this._configuration = const BootstrapConfiguration(),
  ]) {
    if (_baseUrl != null && isPlainPermalinkUrl(_baseUrl!)) {
      _baseUrl = fromPlainPermalink(_baseUrl!);
      _usePlainPermalinks(true);
    }

    configure(_configuration);
  }

  @override
  final CodableMap codableMap;

  final Dio _client;
  Uri? _baseUrl;

  /// Sign-ins and renewals in progress.
  final Map<IAuthorization, Future<String?>> _signingIn = Map.identity();
  IAuthorization? _defaultAuthorization;
  final Map<String, int> _endPointStatistics = <String, int>{};
  StatisticsCallback? _statisticsCallback;
  bool _isDebugMode = false;
  BootstrapConfiguration _configuration;

  /// The request base url.
  ///
  /// This is the base url used for all requests.
  ///
  /// Basically, Base URL + Path
  @override
  Uri get baseUrl {
    if (_baseUrl == null) {
      throw StateError(
        'Base URL is not set. Did you forget to call `initialize` method?',
      );
    }

    return _baseUrl!;
  }

  bool get hasBaseURL => _baseUrl != null;

  bool get hasDefaultAuthorization =>
      _defaultAuthorization != null && !_defaultAuthorization!.isDefault;

  @override
  bool get deduplicateRequests => _configuration.deduplicateRequests;

  @override
  int? get maxConcurrentRequests => _configuration.maxConcurrentRequests;

  @override
  List<IWordpressMiddleware> get middlewares =>
      _configuration.middlewares ?? [];

  /// Sets the base URL. Returns true when the origin (scheme, host or port)
  /// changed from a previously set one.
  ///
  /// Moving to another origin drops the default authorization, so credentials
  /// meant for one site are never sent to another. Supply the new credentials
  /// in the same `reconfigure` call, or afterwards.
  bool _setBaseUrl(Uri target) {
    var url = target;

    if (!url.isAbsolute) {
      throw ArgumentError(
        'The provided url is relative. Base URLs should always be an absolute URL.',
        'baseUrl',
      );
    }

    if (!isValidPortNumber(url.port)) {
      throw ArgumentError(
        'The provided port number is invalid. Port numbers should be between 1 and 65535.',
        'baseUrl',
      );
    }

    if (!isValidRestApiUrl(url)) {
      throw ArgumentError(
        'The provided url is invalid. The REST API path should be appended to the base URL.',
        'baseUrl',
      );
    }

    final plain = isPlainPermalinkUrl(url);
    if (plain) {
      url = fromPlainPermalink(url);
    }
    _usePlainPermalinks(plain);

    final originChanged = _baseUrl != null &&
        (_baseUrl!.scheme != url.scheme ||
            _baseUrl!.host != url.host ||
            _baseUrl!.port != url.port);

    _baseUrl = url;
    _client.options.baseUrl = url.toString();

    if (originChanged) {
      _removeDefaultAuthorization();
    }

    return originChanged;
  }

  bool get _hasPlainPermalinks =>
      _client.interceptors.any((i) => i is PlainPermalinkInterceptor);

  /// Sends REST requests as `?rest_route=/...` while the base URL is a plain
  /// permalink one.
  void _usePlainPermalinks(bool enabled) {
    _client.interceptors.removeWhere((i) => i is PlainPermalinkInterceptor);

    if (enabled) {
      _client.interceptors.add(PlainPermalinkInterceptor());
    }
  }

  @override
  void configure(BootstrapConfiguration configuration) {
    // Kept so reconfigure() and forNetworkSite() start from current settings.
    _configuration = configuration;
    _isDebugMode = configuration.enableDebugMode;

    if (configuration.defaultAuthorization != null &&
        !configuration.defaultAuthorization!.isDefault) {
      _defaultAuthorization = configuration.defaultAuthorization;
    }

    if (configuration.statisticsDelegate != null) {
      _statisticsCallback = configuration.statisticsDelegate;
    }

    if (configuration.defaultUserAgent != null) {
      _client.options.headers['User-Agent'] = configuration.defaultUserAgent;
    }

    if (configuration.defaultHeaders != null &&
        configuration.defaultHeaders!.isNotEmpty) {
      for (final header in configuration.defaultHeaders!.entries) {
        _client.options.headers[header.key] = header.value;
      }
    }

    _client.options.connectTimeout = configuration.connectTimeout;
    _client.options.receiveTimeout = configuration.receiveTimeout;
    _client.options.followRedirects = configuration.shouldFollowRedirects;
    _client.options.maxRedirects = configuration.maxRedirects;

    if (_baseUrl != null) {
      _client.options.baseUrl = baseUrl.toString();
    }

    if (configuration.enableDebugMode &&
        !_client.interceptors.any((i) => i is LogInterceptor)) {
      _client.interceptors.add(
        LogInterceptor(
          // Request headers hold the credentials. LoggingMiddleware can log
          // them redacted.
          requestHeader: false,
          requestBody: true,
          responseBody: true,
        ),
      );
    }

    if (configuration.interceptors != null &&
        configuration.interceptors!.isNotEmpty) {
      for (final interceptor in configuration.interceptors!) {
        if (_client.interceptors.contains(interceptor)) {
          continue;
        }

        _client.interceptors.add(interceptor);
      }
    }
  }

  void _removeDefaultAuthorization() {
    _defaultAuthorization = null;

    // Also forget it in the stored configuration, so a later reconfigure()
    // does not bring it back.
    _configuration = BootstrapBuilder.fromConfiguration(_configuration)
        .withoutDefaultAuthorization()
        .build()
        .copyWith(connectTimeout: _configuration.connectTimeout);
  }

  @override
  Future<WordpressRawResponse> execute(WordpressRequest request) async {
    if (_client.options.baseUrl.isEmpty) {
      throw StateError(
        'Base URL is not set. Did you forget to call `reconfigure` method?',
      );
    }

    // Copy so that the caller's header map is never mutated.
    final requestHeaders = <String, dynamic>{...?request.headers};

    // If the request requires authorization, we need to check if the default authorization is set.
    // If it is, we need to check if the default authorization is valid.
    if (request.requireAuth) {
      final authorizer = () {
        if (request.authorization != null &&
            !request.authorization!.isDefault) {
          return request.authorization;
        }

        return _defaultAuthorization;
      }();

      if (authorizer == null) {
        return WordpressRawResponse(
          data: null,
          code: -RequestErrorType.authorizationModuleNotFound.index,
          message: 'No valid authorization module found.',
        );
      }

      final authResult = await _processAuthorization(
        auth: authorizer,
      );

      if (authResult == null) {
        return WordpressRawResponse(
          data: null,
          code: -RequestErrorType
              .authorizationFailedWithProvidedCredentials.index,
          message: 'Failed to authorize with the provided authorization.',
        );
      }

      requestHeaders[authResult.key] = authResult.value;
    }

    // Generate the request URL.
    //
    // The origin is locked once the client has a base URL: absolute URLs are
    // honoured only when they point at that same origin (e.g. GraphQL or the
    // site root for discovery). To target another site, create a new client
    // or call `reconfigure(baseUri: ...)`.
    final String requestUrl;
    if (request.url.isAbsolute) {
      final target = request.url.uri;

      if (!_isSameOrigin(target)) {
        return WordpressRawResponse(
          data: null,
          code: -RequestErrorType.originMismatch.index,
          message: 'Refusing to send a request to '
              '${target.scheme}://${target.authority}: this client is bound to '
              '${baseUrl.scheme}://${baseUrl.authority}. Create a new client or '
              'call reconfigure(baseUri: ...) to target another site.',
        );
      }

      requestUrl = target.toString();
    } else {
      requestUrl = join(baseUrl.toString(), request.url.toString());
    }

    _triggerStatistics(requestUrl);

    // Attach request metadata to request.extra for middleware consumption.
    // This is local only and is never sent over the wire.
    final qpEntries = (request.queryParameters ?? const <String, dynamic>{})
        .entries
        .where((e) => e.value != null)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final qpStr = qpEntries.map((e) => '${e.key}=${e.value}').join('&');
    request = request.copyWith(
      headers: requestHeaders,
      extra: <String, dynamic>{
        ...request.extra,
        WordpressRequest.metaMethod: request.method.name,
        WordpressRequest.metaUrl: requestUrl,
        WordpressRequest.metaQuery: qpStr,
      },
    );

    // Trigger the onExecute middleware event and returns the result.
    // If the result is not null, we return the result.
    // This is used if the user already has some sort of custom cache implementation.
    final middlewareResult = await guardAsync(
      function: () async {
        return _executeMiddlewareEvent(
          request: request,
          requestHeaders: requestHeaders,
          transformer: (data) {
            final headers = <String, dynamic>{
              MIDDLEWARE_HEADER_KEY: true,
            };

            headers.addAllIfNotNull(data.headers);

            return WordpressRawResponse(
              data: data.body,
              code: data.statusCode,
              headers: headers,
              requestHeaders: requestHeaders,
              extra: <String, dynamic>{...request.extra, ...?data.extra},
              message:
                  data.message ?? 'Middleware event executed successfully.',
            );
          },
        );
      },
      onError: (error, stackTrace) async {
        return WordpressRawResponse(
          data: null,
          requestHeaders: requestHeaders,
          code: -RequestErrorType.middlewareExecutionFailed.index,
          message: 'Middleware execution failed.',
        );
      },
    );

    if (middlewareResult != null &&
        middlewareResult.code !=
            -RequestErrorType.middlewareExecutionFailed.index) {
      return middlewareResult;
    }

    final watch = Stopwatch();

    // The stopwatch spans the whole exchange, including a possible re-auth
    // and retry, and is stopped when the raw response is built.
    Future<Response<T>> run<T>() {
      // A multipart body can be sent only once; send a copy so that the
      // original is still there for a retry after a new sign-in.
      final body = request.body;

      return _client.request<T>(
        requestUrl,
        data: body is FormData ? body.clone() : body,
        cancelToken: request.cancelToken,
        queryParameters: request.queryParameters,
        onSendProgress: request.events?.onSend,
        onReceiveProgress: request.events?.onReceive,
        options: Options(
          receiveDataWhenStatusError: true,
          validateStatus: (status) => true,
          method: request.method.name,
          sendTimeout: request.body != null ? request.sendTimeout : null,
          receiveTimeout: request.receiveTimeout,
          headers: requestHeaders,
          extra: request.extra,
        ),
      );
    }

    var attempts = 0;

    // Runs the request, retrying transient failures as the active
    // [RetryPolicy] allows. Non-retryable errors are rethrown unchanged.
    Future<Response<dynamic>> runWithRetry() async {
      final policy = request.retryPolicy ?? _configuration.retryPolicy;
      final replayable = request.body is! FormData && request.body is! Stream;
      final retries = policy.enabled &&
          replayable &&
          policy.methods.contains(request.method);

      for (var attempt = 1;; attempt++) {
        attempts++;
        final canRetry = retries && attempt < policy.maxAttempts;
        Duration? retryAfter;

        try {
          final response = await run<dynamic>();

          if (!canRetry || !policy.statusCodes.contains(response.statusCode)) {
            return response;
          }

          retryAfter = RetryPolicy.parseRetryAfter(
            response.headers.value('retry-after'),
          );
          final delay = policy.nextDelay(attempt, retryAfter: retryAfter);
          if (delay == null) {
            return response;
          }

          await _waitBeforeRetry(policy, delay, request.cancelToken);
        } on DioException catch (error) {
          if (!canRetry ||
              !policy.retryOnNetworkError ||
              !_isTransient(error)) {
            rethrow;
          }

          final delay = policy.nextDelay(attempt);
          if (delay == null) {
            rethrow;
          }

          await _waitBeforeRetry(policy, delay, request.cancelToken);
        }
      }
    }

    Future<WordpressRawResponse> buildRaw(Response<dynamic> response) async {
      watch.stop();
      final statusCode =
          response.statusCode ?? -RequestErrorType.invalidStatusCode.index;
      request.events?.onResponse?.call(response.data);

      final location = response.headers.value('location');
      final isRedirect =
          statusCode >= 300 && statusCode < 400 && location != null;

      final raw = WordpressRawResponse(
        data: response.data,
        code: statusCode,
        headers: response.headers.getHeaderMap(),
        duration: watch.elapsed,
        requestHeaders: response.requestOptions.headers,
        extra: <String, dynamic>{
          ...request.extra,
          ...response.extra,
          WordpressRequest.metaAttempts: attempts,
        },
        message: isRedirect
            ? 'The server redirected the request to $location. Use the '
                'address it points to as the base URL.'
            : response.statusMessage,
      );

      return raw;
    }

    watch.start();
    var response = await runWithRetry();

    // If unauthorized and auth is required, attempt a single re-auth and retry
    if (response.statusCode == 401 &&
        request.requireAuth &&
        request.body is! Stream) {
      // Determine the authorizer again (request-specific or default)
      final authorizer = () {
        if (request.authorization != null &&
            !request.authorization!.isDefault) {
          return request.authorization;
        }
        return _defaultAuthorization;
      }();

      if (authorizer != null) {
        final renewed = await guardAsync(
          function: () => _renewAuthorization(
            authorizer,
            rejected: requestHeaders[authorizer.headerKey],
          ),
          onError: (_, __) async => null,
        );

        if (renewed != null) {
          requestHeaders[authorizer.headerKey] = renewed;
          // retry once
          response = await runWithRetry();
        }
      }
    }

    return buildRaw(response);
  }

  Future<WordpressRawResponse?> _executeMiddlewareEvent({
    required WordpressRequest request,
    required Map<String, dynamic> requestHeaders,
    required MiddlwareResponseTransformer transformer,
  }) async {
    for (final middleware in middlewares) {
      final result = await middleware.onExecute(request);

      if (result.hasData) {
        return transformer(result);
      }

      if (result.requestHeaders != null) {
        requestHeaders.addAll(result.requestHeaders!);
      }
    }

    return null;
  }

  /// Whether [error] is a failure that a retry could plausibly fix.
  bool _isTransient(DioException error) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError =>
        true,
      _ => false,
    };
  }

  /// Sleeps for [delay], but wakes up and throws if [cancelToken] fires.
  Future<void> _waitBeforeRetry(
    RetryPolicy policy,
    Duration delay,
    CancelToken? cancelToken,
  ) async {
    final sleeper = policy.sleep;
    final wait = sleeper != null ? sleeper(delay) : Future<void>.delayed(delay);

    if (cancelToken != null) {
      await Future.any<Object?>([wait, cancelToken.whenCancel]);

      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: _client.options.baseUrl),
          reason: cancelToken.cancelError?.error,
        );
      }
    }

    await wait;
  }

  bool _isSameOrigin(Uri target) {
    return target.scheme == baseUrl.scheme &&
        target.host == baseUrl.host &&
        target.port == baseUrl.port;
  }

  Dio _createAuthDioClient() {
    final client = Dio(
      BaseOptions(
        baseUrl: baseUrl.toString(),
        headers: _client.options.headers,
        connectTimeout: _client.options.connectTimeout,
        receiveTimeout: _client.options.receiveTimeout,
        sendTimeout: _client.options.sendTimeout,
        followRedirects: _client.options.followRedirects,
        maxRedirects: _client.options.maxRedirects,
      ),
    );

    // Same transport as the main client, so certificate pinning, proxies and
    // test adapters apply to sign-in requests too.
    client.httpClientAdapter = _client.httpClientAdapter;

    if (_hasPlainPermalinks) {
      client.interceptors.add(PlainPermalinkInterceptor());
    }

    if (_isDebugMode) {
      // Bodies and headers of sign-in requests are passwords and tokens.
      client.interceptors.add(
        LogInterceptor(requestHeader: false, responseHeader: false),
      );
    }

    return client;
  }

  Future<WordpressResponse<WordpressDiscovery>> discover() async {
    final request = WordpressRequest(
      method: HttpMethod.get,
      url: RequestUrl.absolute(restRoot(baseUrl, '')),
    );

    final response = await raw(request);
    final data = response.data;

    if (response.isSuccessful && data is! Map<String, dynamic>) {
      return response
          .copyWith(
            code: -RequestErrorType.invalidResponse.index,
            message: 'The REST API index is not a JSON object.',
          )
          .asResponse<WordpressDiscovery>(
            decoder: (_) => throw StateError('unreachable'),
          );
    }

    return response.asResponse<WordpressDiscovery>(
      decoder: (instance) =>
          WordpressDiscovery.fromJson(instance as Map<String, dynamic>),
    );
  }

  Future<({String key, String value})?> _processAuthorization({
    required IAuthorization auth,
  }) async {
    var value =
        await auth.isAuthenticated() ? await auth.generateAuthUrl() : null;

    value ??= await _signIn(auth, auth.authorize);

    return value == null ? null : (key: auth.headerKey, value: value);
  }

  /// Gets a new header value for [auth] after the server refused [rejected].
  /// Returns null when there is nothing better to try.
  Future<String?> _renewAuthorization(
    IAuthorization auth, {
    required Object? rejected,
  }) async {
    // Another request may have renewed it while this one was in flight.
    if (!_signingIn.containsKey(auth) && await auth.isAuthenticated()) {
      final current = await auth.generateAuthUrl();
      if (current != null && current != rejected) {
        return current;
      }
    }

    return _signIn(auth, auth.renewAuthorization);
  }

  /// Runs [action] (a sign-in or a renewal) for [auth] and returns the header
  /// value it leads to. Requests that need [auth] meanwhile wait for the same
  /// run instead of signing in again.
  Future<String?> _signIn(
    IAuthorization auth,
    Future<bool> Function() action,
  ) {
    Future<String?> run() async {
      auth.clientFactoryProvider(_createAuthDioClient());
      await auth.initialize(baseUrl: baseUrl);

      if (!await action() || !await auth.isAuthenticated()) {
        return null;
      }

      return auth.generateAuthUrl();
    }

    // A block body: whenComplete would await the future `remove` returns,
    // which is this very future.
    return _signingIn[auth] ??= run().whenComplete(() {
      _signingIn.remove(auth);
    });
  }

  void _triggerStatistics(String requestUrl) {
    _endPointStatistics[requestUrl] =
        (_endPointStatistics[requestUrl] ?? 0) + 1;

    if (_statisticsCallback == null) {
      return;
    }

    _statisticsCallback!(
      requestUrl,
      _endPointStatistics[requestUrl]!,
    );
  }
}
