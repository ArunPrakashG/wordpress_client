import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import '../../../wordpress_client.dart';
import 'json_cache_store.dart' show encodeResponse;

/// A cache that survives restarts, kept in the directory at [path] with one
/// file per response.
///
/// Only what changed is written, saves run in the background, and large
/// responses are decoded on another isolate, so it stays fast however much it
/// holds. This is the store to use in Flutter apps on mobile and desktop:
///
/// ```dart
/// final dir = (await getApplicationCacheDirectory()).path;
/// final cache = CacheMiddleware(cache: DirectoryCacheStore('$dir/wp_cache'));
/// ```
///
/// Use a directory of its own, and only one store per directory at a time.
/// Up to [maxEntries] responses are kept on disk and the [memoryEntries] most
/// recent of them in memory too; the least recently used ones make room.
/// Bodies that are not JSON are kept in memory only.
final class DirectoryCacheStore
    implements ISelectiveCache<WordpressRawResponse> {
  DirectoryCacheStore(
    this.path, {
    this.maxEntries = 500,
    int memoryEntries = 50,
  })  : assert(maxEntries > 0, 'maxEntries must be positive'),
        _memory = MemoryCacheStore(maxEntries: memoryEntries);

  /// Bodies from this size on are decoded on another isolate.
  static const int _isolateThreshold = 50 * 1024;

  static final RegExp _fileName = RegExp(r'^[0-9a-f]{64}\.json(\.tmp)?$');

  /// The directory holding the cache, created on the first save.
  final String path;

  /// The most responses kept.
  final int maxEntries;

  final MemoryCacheStore<WordpressRawResponse> _memory;

  /// Expiry time (or null) by key, least recently used first.
  Future<Map<String, int?>>? _index;

  /// Disk work runs one step at a time, in the order it was asked for.
  Future<void> _disk = Future.value();
  bool _indexQueued = false;
  (Object, StackTrace)? _failure;

  File _file(String key) =>
      File('$path/${sha256.convert(utf8.encode(key))}.json');

  File get _indexFile => File('$path/index.json');

  static bool _isExpired(int? expires) =>
      expires != null && DateTime.now().millisecondsSinceEpoch > expires;

  Future<Map<String, int?>> _load() => _index ??= _readIndex();

  Future<Map<String, int?>> _readIndex() async {
    final index = <String, int?>{};

    try {
      final saved = jsonDecode(await _indexFile.readAsString());
      for (final MapEntry(:key, :value)
          in (saved as Map<String, dynamic>).entries) {
        if (!_isExpired(value as int?)) {
          index[key] = value;
        }
      }
    } catch (_) {
      // No index yet, or a damaged one: start empty.
      index.clear();
    }

    // Files of expired entries, or left behind when the app was killed.
    final known = {for (final key in index.keys) _file(key).path};
    _run(() async {
      final directory = Directory(path);
      if (!directory.existsSync()) {
        return;
      }

      await for (final file in directory.list()) {
        if (file is File &&
            _fileName.hasMatch(file.uri.pathSegments.last) &&
            !known.contains('$path/${file.uri.pathSegments.last}')) {
          await file.delete();
        }
      }
    });

    return index;
  }

  void _run(Future<void> Function() step) {
    _disk = _disk.then((_) async {
      try {
        await step();
      } catch (error, stackTrace) {
        // The cache still works from memory; flush() reports it.
        _failure ??= (error, stackTrace);
      }
    });
  }

  /// Writes next to [file] and renames, so it is never half written.
  Future<void> _replace(File file, String contents) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(contents);
    await temp.rename(file.path);
  }

  void _saveIndex(Map<String, int?> index) {
    if (_indexQueued) {
      return;
    }

    _indexQueued = true;
    _run(() {
      _indexQueued = false;
      return _replace(_indexFile, jsonEncode(index));
    });
  }

  void _delete(Iterable<String> keys) {
    final files = [for (final key in keys) _file(key)];
    _run(() async {
      for (final file in files) {
        if (file.existsSync()) {
          await file.delete();
        }
      }
    });
  }

  /// Completes when every change made so far is on disk. Throws the first
  /// error since the last call.
  Future<void> flush() async {
    // Changes wait for the index to be loaded first.
    await _index;
    await _disk;

    final failure = _failure;
    _failure = null;
    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  @override
  Future<void> set(
    String key,
    WordpressRawResponse value, {
    Duration? expiry,
  }) async {
    final index = await _load();
    _memory.set(key, value, expiry: expiry);

    final contents = encodeResponse(value);
    if (contents == null) {
      if (index.containsKey(key)) {
        index.remove(key);
        _saveIndex(index);
        _delete([key]);
      }
      return;
    }

    index
      ..remove(key)
      ..[key] = expiry == null
          ? null
          : DateTime.now().add(expiry).millisecondsSinceEpoch;
    _run(() => _replace(_file(key), contents));

    if (index.length > maxEntries) {
      final oldest = index.keys.take(index.length - maxEntries).toList();
      oldest.forEach(index.remove);
      oldest.forEach(_memory.remove);
      _delete(oldest);
    }
    _saveIndex(index);
  }

  @override
  Future<WordpressRawResponse?> get(String key) async {
    final index = await _load();
    final held = _memory.get(key);
    if (!index.containsKey(key)) {
      return held;
    }

    final expires = index.remove(key);
    if (_isExpired(expires)) {
      _memory.remove(key);
      _saveIndex(index);
      _delete([key]);
      return null;
    }

    // Now the most recently used. The order is saved with the next change.
    index[key] = expires;
    if (held != null) {
      return held;
    }

    final WordpressRawResponse value;
    try {
      // After the writes that are still waiting.
      await _disk;
      value = await _decode(await _file(key).readAsBytes());
    } catch (_) {
      // Damaged, or removed meanwhile: a miss, and the next save replaces it.
      return null;
    }

    // Something else may have been stored or removed during the read.
    if (index.containsKey(key) && index[key] == expires) {
      _memory.set(
        key,
        value,
        expiry: expires == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expires)
                .difference(DateTime.now()),
      );
    }

    return value;
  }

  static Future<WordpressRawResponse> _decode(List<int> bytes) async {
    return WordpressRawResponse.fromJson(
      bytes.length < _isolateThreshold
          ? _parse(bytes)
          : await Isolate.run(() => _parse(bytes)),
    );
  }

  static Map<String, dynamic> _parse(List<int> bytes) =>
      const Utf8Decoder().fuse(const JsonDecoder()).convert(bytes)!
          as Map<String, dynamic>;

  @override
  Future<void> remove(String key) => removeWhere((other) => other == key);

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    final index = await _load();
    _memory.removeWhere(test);

    final keys = index.keys.where(test).toList();
    if (keys.isNotEmpty) {
      keys.forEach(index.remove);
      _saveIndex(index);
      _delete(keys);
    }
  }

  @override
  Future<void> clear() => removeWhere((_) => true);
}
