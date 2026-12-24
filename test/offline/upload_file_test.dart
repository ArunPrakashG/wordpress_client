import 'dart:io';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:wordpress_client/testing.dart';
import 'package:wordpress_client/wordpress_client.dart';

void main() {
  // The analyzer checks the type of `file` too, so `dart analyze` is part of
  // this test.
  test('fromFile uploads a dart:io File', () async {
    final dir = await Directory.systemTemp.createTemp('wp_upload');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/photo.jpg');
    await file.writeAsBytes([1, 2, 3]);

    final adapter = MockWordpressAdapter()
      ..reply(
        'POST',
        '/media',
        const MockResponse(statusCode: 201, body: {'id': 7}),
      );
    final client = WordpressClient.fromDioInstance(
      baseUrl: Uri.parse('https://example.com/wp-json/wp/v2'),
      instance: Dio()..httpClientAdapter = adapter,
    );

    final response = await client.media.createRaw(
      CreateMediaRequest.fromFile(
        file: file,
        title: 'Photo',
        authorization: WordpressAuth.appPassword(user: 'a', appPassword: 'b'),
      ),
    );

    expect(response.code, 201);
    expect(adapter.callCount(method: 'POST', path: '/media'), 1);
  });
}
