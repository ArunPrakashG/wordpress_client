import 'package:dio/dio.dart';

/// The transport for clients that do not bring their own Dio. Browsers manage
/// connections themselves, so this is Dio's own.
HttpClientAdapter createHttpAdapter() => Dio().httpClientAdapter;

/// Nothing to do: see [createHttpAdapter].
void closeIdleConnections(HttpClientAdapter adapter) {}
