import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordpress_client_flutter/wordpress_client_flutter.dart';

void main() {
  WordpressResponse<List<int>> page(List<int> data, {int pages = 3}) =>
      WordpressSuccessResponse(
        data: data,
        code: 200,
        headers: {'x-wp-total': '25', 'x-wp-totalpages': '$pages'},
        duration: Duration.zero,
        rawData: null,
        requestHeaders: const {},
        extra: const {},
        message: null,
      );

  WordpressResponse<List<int>> failed() => const WordpressFailureResponse(
    error: null,
    code: 500,
    headers: {},
    duration: Duration.zero,
    rawData: null,
    requestHeaders: {},
    extra: {},
    message: 'down',
  );

  testWidgets('a list grows while scrolling, retries, and refreshes', (
    tester,
  ) async {
    final asked = <int>[];
    var down = false;
    final list = PagedList<int>(
      (number, perPage) async {
        asked.add(number);
        // One item moves to the next page, as when a post is published.
        final first = (number - 1) * perPage - (number > 1 ? 1 : 0);
        return down ? failed() : page([for (var i = 0; i < 10; i++) first + i]);
      },
      id: (item) => item,
      perPage: 10,
    );
    unawaited(list.loadMore());
    unawaited(list.loadMore());

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: list,
          builder: (context, _) => ListView.builder(
            itemExtent: 200,
            itemCount: list.items.length,
            itemBuilder: (context, index) {
              list.itemShown(index);
              return Text('${list.items[index]}');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(asked, [1]);

    down = true;
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(asked, [1, 2]);
    expect(list.failure?.code, 500);
    expect(list.items, hasLength(10));

    down = false;
    await list.loadMore();
    await tester.pumpAndSettle();
    expect(list.failure, isNull);
    expect(list.items, [for (var i = 0; i < 19; i++) i]);
    expect(list.total, 25);

    await list.refresh();
    expect(list.items, hasLength(10));
    await tester.pumpWidget(const SizedBox());
    list.dispose();
  });

  test('a refresh wins over a page that was still loading', () async {
    final answers = <Completer<WordpressResponse<List<int>>>>[];
    final list = PagedList<int>((_, _) {
      answers.add(Completer());
      return answers.last.future;
    }, id: (item) => item);

    unawaited(list.loadMore());
    final refreshed = list.refresh();
    answers[1].complete(page([9]));
    await refreshed;
    answers[0].complete(page([1]));
    await pumpEventQueue();
    expect(list.items, [9]);
    expect(list.isLoading, isFalse);
  });

  test('the smallest sharp image of the same shape is picked', () {
    Map<String, Object> size(int width, int height) => {
      'width': width,
      'height': height,
      'source_url': 'https://example.com/$width.jpg',
    };
    final media = Media.fromJson({
      'id': 1,
      'source_url': 'https://example.com/full.jpg',
      'media_details': {
        'width': 2000,
        'height': 1333,
        'sizes': {
          'thumbnail': size(400, 400),
          'medium': size(300, 200),
          'large': size(1024, 682),
        },
      },
    });

    expect(media.imageUrl(width: 100, pixelRatio: 3), endsWith('/300.jpg'));
    expect(media.imageUrl(width: 120, pixelRatio: 3), endsWith('/1024.jpg'));
    expect(
      media.imageUrl(width: 120, pixelRatio: 3, allowCropped: true),
      endsWith('/400.jpg'),
    );
    expect(media.imageUrl(width: 400, pixelRatio: 3), endsWith('/full.jpg'));
  });

  test('a session is restored and forgotten', () async {
    final store = _MemoryStore(
      '{"api":"https://example.com/wp-json/wp/v2","user":"a","password":"b"}',
    );
    final session = WordpressSession(store: store);
    expect(await session.restore(), isTrue);
    expect(session.client!.hasValidDefaultAuthorization, isTrue);

    await session.signOut();
    expect(session.isSignedIn, isFalse);
    expect(store.value, isNull);

    store.value = 'not json';
    expect(await session.restore(), isFalse);
    expect(store.value, isNull);
  });
}

class _MemoryStore implements CredentialStore {
  _MemoryStore(this.value);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}
