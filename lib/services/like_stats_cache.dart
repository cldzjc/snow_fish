/// 点赞状态的共享缓存。
///
/// 合并查询 `feed_page` 顺手把点赞数和「我是否点过赞」带回来了，
/// 存一份下来，列表、详情页、我的帖子都能直接用，不必各自再查一遍。
class LikeStatsCache {
  LikeStatsCache._();

  static final Map<String, int> _counts = <String, int>{};
  static final Set<String> _liked = <String>{};

  static void putAll(Map<String, int> counts, Iterable<String> likedIds) {
    _counts.addAll(counts);
    _liked.addAll(likedIds);
  }

  static int? countOf(String entityId) => _counts[entityId];

  /// 当前用户是否点过赞；未知时返回 null，调用方据此决定要不要去查。
  static bool? likedOf(String entityId) =>
      _counts.containsKey(entityId) || _liked.contains(entityId)
      ? _liked.contains(entityId)
      : null;

  /// 点赞 / 取消点赞后同步缓存，避免返回列表时闪回旧状态。
  static void setLike(String entityId, {required bool liked, int? count}) {
    if (liked) {
      _liked.add(entityId);
    } else {
      _liked.remove(entityId);
    }
    if (count != null) _counts[entityId] = count;
  }

  static void invalidate(String entityId) {
    _counts.remove(entityId);
    _liked.remove(entityId);
  }

  static void clear() {
    _counts.clear();
    _liked.clear();
  }
}
