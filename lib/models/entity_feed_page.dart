import 'base_entity.dart';

/// 一次合并查询拿回来的信息流页。
///
/// 服务端 `feed_page` RPC 把帖子、媒体、作者资料、点赞数和「我是否点过赞」
/// 一起返回，省掉作者和点赞两次跟随请求，首屏少一层「请求瀑布」。
class EntityFeedPage {
  const EntityFeedPage({
    required this.posts,
    required this.profiles,
    required this.likeCounts,
    required this.likedIds,
  });

  final List<BaseEntity> posts;

  /// userId → user_profiles 行，可直接灌进 [ProfileCache]。
  final Map<String, Map<String, dynamic>> profiles;

  /// entityId → 点赞数。
  final Map<String, int> likeCounts;

  /// 当前用户点过赞的 entityId。
  final Set<String> likedIds;

  bool get isEmpty => posts.isEmpty;
}
