@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wordpress_client/wordpress_client.dart';

import 'test_harness.dart';

/// A 1x1 PNG.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

void main() {
  TestConfig? cfg;
  setUpAll(() async => cfg = await TestConfig.tryLoad());

  test('comments waiting for approval can be listed and approved', () async {
    if (cfg == null) return;
    final client = await bootstrapClient(cfg!);
    final auth = client.hasValidDefaultAuthorization;
    if (!auth) return;

    final created = await client.comments.create(
      CreateCommentRequest(
        post: 1,
        content: 'Waiting ${DateTime.now().microsecondsSinceEpoch}',
        status: CommentStatus.pending,
      ),
    );
    final comment = created.asSuccess().data;
    expect(comment.status, CommentStatus.pending);
    expect(comment.rawStatus, 'hold');

    final waiting = await client.comments.list(
      ListCommentRequest(status: CommentStatus.pending, requireAuth: true),
    );
    expect(waiting.asSuccess().data.map((c) => c.id), contains(comment.id));

    final approved = await client.comments.update(
      UpdateCommentRequest(id: comment.id, status: CommentStatus.approved),
    );
    expect(approved.asSuccess().data.rawStatus, 'approved');

    await client.comments.delete(
      DeleteCommentRequest(id: comment.id, force: true),
    );
  });

  test('files with non-Latin names upload', () async {
    if (cfg == null) return;
    final client = await bootstrapClient(cfg!);
    if (!client.hasValidDefaultAuthorization) return;

    for (final name in ['照片.png', 'photo.png', 'a "b" é.png']) {
      final media = (await client.media.create(
        CreateMediaRequest.fromBytes(
          bytes: _png,
          fileName: name,
          altText: name,
          authorId: 1,
        ),
      ))
          .asSuccess()
          .data;
      expect(media.author, 1);

      final deleted = await client.media
          .deleteRaw(DeleteMediaRequest(id: media.id, force: true));
      expect(deleted.code, 200, reason: name);
    }
  });

  test('raw content, trash and GMT dates', () async {
    if (cfg == null) return;
    final client = await bootstrapClient(cfg!);
    if (!client.hasValidDefaultAuthorization) return;
    const markup = '<!-- wp:paragraph --><p>Hi</p><!-- /wp:paragraph -->';

    final created = await client.posts
        .create(CreatePostRequest(title: 'Raw', content: markup));
    final post = created.asSuccess().data;
    expect(post.content?.raw, markup);
    expect(post.content?.parsedText, 'Hi');
    expect(post.modifiedGmt?.isUtc, isTrue);
    expect(
      DateTime.now().toUtc().difference(post.modifiedGmt!).inMinutes.abs(),
      lessThan(5),
    );

    await client.posts.deleteRaw(DeletePostRequest(id: post.id));
    final trashed = await client.posts.retrieve(
      RetrievePostRequest(id: post.id, context: RequestContext.edit),
    );
    expect(trashed.asSuccess().data.isTrashed, isTrue);

    await client.posts.deleteRaw(DeletePostRequest(id: post.id, force: true));
  });

  test('finds the API and works with plain permalinks', () async {
    if (cfg == null) return;
    final site = (await bootstrapClient(cfg!)).siteUrl;

    final connected = await WordpressClient.connect('$site');
    expect((await connected.posts.list(ListPostRequest())).code, 200);

    final configured = await bootstrapClient(
      TestConfig(
        baseUrl: site.replace(
          path: '${site.path}/'.replaceAll('//', '/'),
          queryParameters: {'rest_route': '/wp/v2'},
        ),
        username: cfg!.username,
        password: cfg!.password,
        appPassword: cfg!.appPassword,
      ),
    );
    final me = await configured.me.retrieve(RetrieveMeRequest());
    expect(me.code, 200);
    expect((await configured.posts.list(ListPostRequest())).code, 200);
  });

  test('JWT: parallel requests, and a new sign-in after a bad token', () async {
    if (cfg?.password == null) return;
    final auth = WordpressAuth.basicJwt(
      user: cfg!.username ?? 'admin',
      password: cfg!.password!,
    );
    final client = WordpressClient(
      baseUrl: cfg!.baseUrl,
      bootstrapper: (b) => b.withDefaultAuthorization(auth).build(),
    );

    final codes = await Future.wait([
      for (var i = 0; i < 4; i++)
        client.me.retrieve(RetrieveMeRequest()).then((r) => r.code),
    ]);
    expect(codes, everyElement(200));

    final wrong = WordpressClient(
      baseUrl: cfg!.baseUrl,
      bootstrapper: (b) => b
          .withDefaultAuthorization(
            WordpressAuth.basicJwt(user: 'admin', password: 'wrong'),
          )
          .build(),
    );
    final refused = await wrong.me.retrieve(RetrieveMeRequest());
    expect(
      refused.code,
      -RequestErrorType.authorizationFailedWithProvidedCredentials.index,
    );
  });
}
