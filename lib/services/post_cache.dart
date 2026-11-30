import '../models/base_entity.dart';

/// 帖子详情的「先展示、再刷新」缓存。
///
/// 列表里已经拿到了完整的帖子数据（含媒体），点开详情时没必要再等一次网络。
/// 这里把列表用过的帖子存一份，详情页先用它渲染，随后照常静默拉取最新数据。
/// 只放内存，不落盘：内容变化（点赞数、评论数、被隐藏）都能在下一次打开时刷新。
class PostCache {
  PostCache._();

  static const Duration _ttl = Duration(minutes: 10);
  static const int _maxEntries = 200;

  static final Map<String, _Entry> _entries = <String, _Entry>{};

  static void put(BaseEntity post) {
    if (post.id.isEmpty) return;
    if (_entries.length >= _maxEntries) {
      // 最简单的淘汰：清掉最早的一半，避免无限增长。
      final keys = _entries.keys.take(_maxEntries ~/ 2).toList();
      for (final key in keys) {
        _entries.remove(key);
      }
    }
    _entries[post.id] = _Entry(post, DateTime.now());
  }

  static BaseEntity? get(String id) {
    final entry = _entries[id];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > _ttl) {
      _entries.remove(id);
      return null;
    }
    return entry.post;
  }

  static void invalidate(String id) => _entries.remove(id);

  static void clear() => _entries.clear();
}

class _Entry {
  const _Entry(this.post, this.at);

  final BaseEntity post;
  final DateTime at;
}
