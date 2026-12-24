import '../cache_entry.dart';
import '../selective_cache.dart';

/// A cache kept in memory.
///
/// Holds at most [maxEntries] values. When it is full, the value that has gone
/// unused the longest makes room.
class MemoryCacheStore<T> implements ISelectiveCache<T> {
  MemoryCacheStore({this.maxEntries = 500})
      : assert(maxEntries > 0, 'maxEntries must be positive');

  /// The most values kept at once.
  final int maxEntries;

  final Map<String, CacheEntry<T>> _cache = {};

  @override
  void set(String key, T value, {Duration? expiry}) {
    final expiryTime = expiry != null ? DateTime.now().add(expiry) : null;
    // Maps keep insertion order: the first key is the least recently used.
    _cache.remove(key);
    _cache[key] = CacheEntry(value, expiryTime);

    if (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  @override
  T? get(String key) {
    final entry = _cache[key];

    if (entry == null || entry.isExpired) {
      _cache.remove(key);

      return null;
    }

    _cache.remove(key);
    _cache[key] = entry;

    return entry.value;
  }

  @override
  void remove(String key) {
    _cache.remove(key);
  }

  @override
  void removeWhere(bool Function(String key) test) {
    _cache.removeWhere((key, _) => test(key));
  }

  @override
  void clear() {
    _cache.clear();
  }
}
