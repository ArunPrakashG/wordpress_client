import 'dart:async';
import 'dart:convert';

import '../../responses/wordpress_raw_response.dart';
import '../../utilities/json_persistence.dart';
import '../selective_cache.dart';

/// A cache that survives restarts, kept as one text document that [read] and
/// [write] load and save: a file, a `shared_preferences` key, `localStorage`.
///
/// ```dart
/// final cache = JsonCacheStore(
///   read: () async => prefs.getString('wp_cache'),
///   write: (text) => prefs.setString('wp_cache', text),
/// );
/// b.withMiddleware(CacheMiddleware(cache: cache));
/// ```
///
/// The whole document is written on every change, so this suits small caches
/// and the web. With `dart:io`, `DirectoryCacheStore` (from
/// `package:wordpress_client/io.dart`) writes only what changed.
///
/// Changes are visible at once and saved in the background, so a response
/// never waits for the disk. Changes made while a save is running are saved
/// together. Call [flush] to wait for the save.
///
/// Holds up to [maxEntries] responses; the least recently used one makes room.
/// Bodies that are not JSON are kept in memory only.
final class JsonCacheStore implements ISelectiveCache<WordpressRawResponse> {
  JsonCacheStore({
    required PersistRead read,
    required PersistWrite write,
    this.maxEntries = 200,
  })  : assert(maxEntries > 0, 'maxEntries must be positive'),
        _read = read,
        _write = write;

  /// The first line of a document. Older versions wrote one JSON object.
  static const String _header = 'wordpress_client cache 2';

  /// The most responses kept.
  final int maxEntries;

  final PersistRead _read;
  final PersistWrite _write;
  Future<Map<String, _Entry>>? _entries;

  Future<void> _saving = Future.value();
  bool _saveQueued = false;
  (Object, StackTrace)? _failure;

  Future<Map<String, _Entry>> _load() {
    return _entries ??= _read().then((text) {
      final entries = <String, _Entry>{};
      if (text == null || text.isEmpty) {
        return entries;
      }

      final found = text.startsWith(_header) ? _parse(text) : _parseOld(text);
      for (final (key, entry) in found) {
        if (!entry.isExpired) {
          entries[key] = entry;
        }
      }

      return entries;
    });
  }

  /// Reads the keys and expiry times. The responses, nearly all of the text,
  /// are decoded when they are asked for.
  static Iterable<(String, _Entry)> _parse(String text) sync* {
    for (final line in const LineSplitter().convert(text).skip(1)) {
      try {
        final tab = line.indexOf('\t');
        final [key as String, expires as int?] =
            jsonDecode(line.substring(0, tab)) as List<dynamic>;
        yield (key, _Entry(expires: expires, json: line.substring(tab + 1)));
      } catch (_) {
        // Skip a damaged line.
      }
    }
  }

  static Iterable<(String, _Entry)> _parseOld(String text) sync* {
    final Object? document;
    try {
      document = jsonDecode(text);
    } on FormatException {
      return;
    }

    if (document is! Map<String, dynamic>) {
      return;
    }

    for (final MapEntry(:key, :value) in document.entries) {
      if (value case {'response': final Map<String, dynamic> response}) {
        yield (
          key,
          _Entry(
            expires: value['expiresAt'] as int?,
            json: jsonEncode(response),
          ),
        );
      }
    }
  }

  void _save(Map<String, _Entry> entries) {
    if (_saveQueued) {
      return;
    }

    _saveQueued = true;
    _saving = _saving.then((_) async {
      _saveQueued = false;

      final document = StringBuffer(_header);
      for (final MapEntry(:key, value: entry) in entries.entries) {
        if (entry.json != null) {
          document
            ..write('\n')
            ..write(jsonEncode([key, entry.expires]))
            ..write('\t')
            ..write(entry.json);
        }
      }

      try {
        await _write(document.toString());
        _failure = null;
      } catch (error, stackTrace) {
        // The cache still works from memory; flush() reports it.
        _failure = (error, stackTrace);
      }
    });
  }

  /// Completes when every change made so far is saved. Throws what the last
  /// save threw.
  Future<void> flush() async {
    // Changes wait for the document to be loaded first.
    await _entries;
    await _saving;

    if (_failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  @override
  Future<void> set(
    String key,
    WordpressRawResponse value, {
    Duration? expiry,
  }) async {
    final entries = await _load();
    entries
      ..remove(key)
      ..[key] = _Entry(
        value: value,
        json: encodeResponse(value),
        expires: expiry == null
            ? null
            : DateTime.now().add(expiry).millisecondsSinceEpoch,
      );

    while (entries.length > maxEntries) {
      entries.remove(entries.keys.first);
    }

    _save(entries);
  }

  @override
  Future<WordpressRawResponse?> get(String key) async {
    final entries = await _load();
    // Maps keep insertion order: the first key is the least recently used.
    final entry = entries.remove(key);
    if (entry == null) {
      return null;
    }

    final value = entry.isExpired ? null : entry.read();
    if (value == null) {
      _save(entries);
      return null;
    }

    entries[key] = entry;
    return value;
  }

  @override
  Future<void> remove(String key) async {
    final entries = await _load();
    if (entries.remove(key) != null) {
      _save(entries);
    }
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    final entries = await _load();
    final before = entries.length;
    entries.removeWhere((key, _) => test(key));
    if (entries.length != before) {
      _save(entries);
    }
  }

  @override
  Future<void> clear() async {
    final entries = await _load();
    entries.clear();
    _save(entries);
  }
}

/// The JSON [response] is saved as, or null when its body is not JSON (bytes,
/// a stream).
String? encodeResponse(WordpressRawResponse response) {
  try {
    return jsonEncode(response.toJson());
  } catch (_) {
    return null;
  }
}

final class _Entry {
  _Entry({required this.expires, required this.json, this.value});

  /// Milliseconds since the epoch, or null when the entry does not expire.
  final int? expires;

  /// The saved form of the response, or null when it cannot be saved.
  final String? json;

  /// The response, once it has been decoded.
  WordpressRawResponse? value;

  bool get isExpired =>
      expires != null && DateTime.now().millisecondsSinceEpoch > expires!;

  /// The response, or null when it was saved by an incompatible version.
  WordpressRawResponse? read() {
    try {
      return value ??= WordpressRawResponse.fromJson(
        jsonDecode(json!) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }
}
