import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/base_entity.dart';
import '../services/comment_service.dart';
import '../services/entity_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/time_utils.dart';
import '../widgets/app/activity_form_sheets.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/app_tabs.dart';
import '../widgets/post_card.dart';
import 'image_gallery_page.dart';
import 'post_detail_page.dart';
import 'video_player_page.dart';
import '../utils/error_text.dart';

enum MyContentKind { comments, favorites, activities }

class MyContentPage extends StatefulWidget {
  const MyContentPage({super.key, required this.kind, this.embedded = false});

  final MyContentKind kind;

  /// true 时不带自己的 Scaffold / AppBar，直接嵌进个人主页的 Tab 里。
  final bool embedded;

  String get title => switch (kind) {
    MyContentKind.comments => '我的评论',
    MyContentKind.favorites => '我的收藏',
    MyContentKind.activities => '我的活动',
  };

  @override
  State<MyContentPage> createState() => _MyContentPageState();
}

class _MyContentPageState extends State<MyContentPage> {
  final SupabaseClient _client = Supabase.instance.client;
  final EntityService _entityService = EntityService();
  final CommentService _commentService = CommentService();

  int _activityTab = 0;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _comments = <Map<String, dynamic>>[];
  final Map<String, Map<String, dynamic>> _parentPosts = {};
  final Map<String, String> _replyTargets = {};
  List<BaseEntity> _favorites = <BaseEntity>[];
  List<BaseEntity> _created = <BaseEntity>[];
  List<BaseEntity> _joined = <BaseEntity>[];
  List<BaseEntity> _ended = <BaseEntity>[];

  final Map<String, Map<String, dynamic>> _profiles = {};
  final Map<String, int> _likeCounts = {};
  final Set<String> _likedIds = {};
  final Set<String> _likeInFlight = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      switch (widget.kind) {
        case MyContentKind.comments:
          _comments = await _commentService.getMyComments();
          await _loadCommentContext();
        case MyContentKind.favorites:
          _favorites = await _loadFavorites();
          await _loadCardContext(_favorites, withLikes: true);
        case MyContentKind.activities:
          final created = await _entityService.fetchMyCreatedActivities();
          final joined = await _entityService.fetchMyJoinedActivities();
          final merged = <String, BaseEntity>{
            for (final item in [...created, ...joined]) item.id: item,
          };
          final all = merged.values.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          _created = created;
          _joined = joined;
          _ended = all
              .where((item) => _entityService.isActivityEnded(item))
              .toList();
          await _loadCardContext(all, withLikes: false);
      }
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 卡片需要的作者资料与点赞状态，按需一次性批量取回。
  Future<void> _loadCardContext(
    List<BaseEntity> entities, {
    required bool withLikes,
  }) async {
    _profiles.clear();
    _likeCounts.clear();
    _likedIds.clear();
    if (entities.isEmpty) return;
    final userIds = entities.map((item) => item.userId).toSet().toList();
    final entityIds = entities.map((item) => item.id).toList();
    try {
      final rows = await _client
          .from('user_profiles')
          .select()
          .inFilter('id', userIds);
      for (final row in (rows as List)) {
        final map = Map<String, dynamic>.from(row);
        _profiles[map['id'] as String] = map;
      }
    } catch (_) {
      // 作者资料缺失不影响列表展示。
    }
    if (!withLikes) return;
    try {
      final counts = await _entityService.fetchLikeCounts(entityIds);
      final liked = await _entityService.fetchLikedEntityIds(entityIds);
      _likeCounts.addAll(counts);
      _likedIds.addAll(liked);
    } catch (_) {
      // 点赞状态失败时退化为 0 与未点赞。
    }
  }

  Future<void> _toggleLike(BaseEntity entity) async {
    if (_likeInFlight.contains(entity.id)) return;
    _likeInFlight.add(entity.id);
    final wasLiked = _likedIds.contains(entity.id);
    setState(() {
      if (wasLiked) {
        _likedIds.remove(entity.id);
        _likeCounts[entity.id] = (_likeCounts[entity.id] ?? 1) - 1;
      } else {
        _likedIds.add(entity.id);
        _likeCounts[entity.id] = (_likeCounts[entity.id] ?? 0) + 1;
      }
    });
    try {
      final liked = await _entityService.toggleVote(
        entityId: entity.id,
        score: 5,
      );
      if (!mounted) return;
      setState(() {
        if (liked) {
          _likedIds.add(entity.id);
        } else {
          _likedIds.remove(entity.id);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (wasLiked) {
          _likedIds.add(entity.id);
          _likeCounts[entity.id] = (_likeCounts[entity.id] ?? 0) + 1;
        } else {
          _likedIds.remove(entity.id);
          _likeCounts[entity.id] = (_likeCounts[entity.id] ?? 1) - 1;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    } finally {
      _likeInFlight.remove(entity.id);
    }
  }

  String _activityMetaLine(BaseEntity entity) {
    final parts = <String>[];
    final region = entity.extraData['region_id']?.toString().trim() ?? '';
    final resort = entity.extraData['resort_id']?.toString().trim() ?? '';
    final place = [region, resort].where((item) => item.isNotEmpty).join(' · ');
    if (place.isNotEmpty) parts.add(place);
    final start = DateTime.tryParse(
      entity.extraData['start_at']?.toString() ?? '',
    );
    if (start != null) {
      final local = start.toLocal();
      String two(int value) => value.toString().padLeft(2, '0');
      parts.add(
        '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}',
      );
    }
    final max = entity.extraData['max_participants'];
    if (max != null) parts.add('限 $max 人');
    return parts.join(' · ');
  }

  Future<void> _openDetail(BaseEntity entity) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PostDetailPage(postId: entity.id)),
    );
    if (changed == true && mounted) await _load();
  }

  Future<List<BaseEntity>> _loadFavorites() async {
    final user = _client.auth.currentUser;
    if (user == null) return <BaseEntity>[];
    final rows = await _client
        .from('interactions')
        .select('entity_id')
        .eq('user_id', user.id)
        .eq('target_type', 'entity')
        .eq('interaction_type', 'favorite');
    final ids = (rows as List)
        .map((row) => row['entity_id'] as String?)
        .whereType<String>()
        .toList();
    if (ids.isEmpty) return <BaseEntity>[];
    final entities = await _client
        .from('entities')
        .select('*, media(*)')
        .inFilter('id', ids)
        .eq('moderation_status', 'visible')
        .order('created_at', ascending: false);
    return (entities as List)
        .map((row) => BaseEntity.fromJson(Map<String, dynamic>.from(row)))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        if (widget.kind == MyContentKind.activities)
          AppTabs(
            tabs: const ['我发起的', '我参与的', '已结束'],
            index: _activityTab,
            onChanged: (index) => setState(() => _activityTab = index),
          ),
        Expanded(child: _buildBody()),
      ],
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: content,
    );
  }

  Widget _buildBody() {
    if (_loading) return const AppLoadingSkeleton();
    if (_error != null) return AppStateView.error(onRetry: _load);

    switch (widget.kind) {
      case MyContentKind.comments:
        return _buildComments();
      case MyContentKind.favorites:
        return _buildEntities(_favorites, '还没有收藏内容', '在帖子详情点收藏，就会出现在这里。');
      case MyContentKind.activities:
        final items = switch (_activityTab) {
          0 => _created,
          1 => _joined,
          _ => _ended,
        };
        return _buildEntities(items, '还没有活动', '发起的与报名的活动都会出现在这里。');
    }
  }

  Widget _buildComments() {
    if (_comments.isEmpty) {
      return _emptyListView('还没有发表评论', '在帖子详情写下第一句。');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: _comments.length,
        itemBuilder: (context, index) {
          final item = _comments[index];
          final entityId = item['entity_id'] as String? ?? '';
          final post = _parentPosts[entityId];
          final createdAt = DateTime.tryParse(
            item['created_at']?.toString() ?? '',
          );
          final parentId = item['parent_id'] as String?;
          return _CommentThreadRow(
            postTitle:
                (post?['title'] as String?)?.trim().isNotEmpty == true
                ? post!['title'] as String
                : '原帖',
            postAuthorName: _nicknameOf(post?['user_id'] as String?),
            postAuthorAvatar: _avatarOf(post?['user_id'] as String?),
            replyTo: parentId == null ? null : _replyTargets[parentId],
            content: item['content']?.toString() ?? '',
            time: createdAt == null
                ? ''
                : TimeUtils.formatRelativeTime(createdAt),
            myAvatar: _myAvatar,
            onOpenPost: entityId.isEmpty
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PostDetailPage(postId: entityId),
                    ),
                  ),
          );
        },
      ),
    );
  }

  String _nicknameOf(String? userId) {
    if (userId == null) return '雪友';
    final name = (_profiles[userId]?['nickname'] as String?)?.trim() ?? '';
    return name.isEmpty ? '雪友' : name;
  }

  String? _avatarOf(String? userId) =>
      userId == null ? null : _profiles[userId]?['avatar_url'] as String?;

  String get _myAvatar {
    final me = Supabase.instance.client.auth.currentUser?.id;
    return _avatarOf(me) ?? '';
  }

  /// 原帖信息 + 被回复的人，用于把「我的评论」渲染成 X 那样的对话流。
  Future<void> _loadCommentContext() async {
    _parentPosts.clear();
    _replyTargets.clear();
    if (_comments.isEmpty) return;

    final entityIds = _comments
        .map((item) => item['entity_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();
    if (entityIds.isNotEmpty) {
      try {
        final rows = await _client
            .from('entities')
            .select('id, title, content, user_id')
            .inFilter('id', entityIds);
        for (final row in (rows as List)) {
          final map = Map<String, dynamic>.from(row as Map);
          _parentPosts[map['id'] as String] = map;
        }
      } catch (_) {
        // 原帖被删了也不影响看自己的评论。
      }
    }

    final parentIds = _comments
        .map((item) => item['parent_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();
    final parentAuthorIds = <String>[];
    if (parentIds.isNotEmpty) {
      try {
        final rows = await _client
            .from('comments')
            .select('id, user_id')
            .inFilter('id', parentIds);
        for (final row in (rows as List)) {
          final map = Map<String, dynamic>.from(row as Map);
          final authorId = map['user_id'] as String?;
          if (authorId != null) parentAuthorIds.add(authorId);
          _replyTargets[map['id'] as String] = authorId ?? '';
        }
      } catch (_) {}
    }

    // 补齐原帖作者和被回复者的昵称头像
    final userIds = <String>{
      ..._parentPosts.values
          .map((row) => row['user_id'] as String?)
          .whereType<String>(),
      ...parentAuthorIds,
      if (Supabase.instance.client.auth.currentUser?.id != null)
        Supabase.instance.client.auth.currentUser!.id,
    }.toList();
    if (userIds.isEmpty) return;
    try {
      final rows = await _client
          .from('user_profiles')
          .select()
          .inFilter('id', userIds);
      for (final row in (rows as List)) {
        final map = Map<String, dynamic>.from(row as Map);
        _profiles[map['id'] as String] = map;
      }
    } catch (_) {}

    // 把「被回复者 id」换成昵称，界面直接显示
    for (final entry in _replyTargets.entries.toList()) {
      _replyTargets[entry.key] = _nicknameOf(entry.value);
    }
  }

  Widget _buildEntities(
    List<BaseEntity> items,
    String emptyTitle,
    String emptyText,
  ) {
    if (items.isEmpty) return _emptyListView(emptyTitle, emptyText);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final profile = _profiles[item.userId];
          final isActivity = item.entityType.startsWith('activity_');
          return PostCard(
            key: ValueKey<String>(item.id),
            post: item,
            authorName: profile?['nickname'] as String?,
            authorAvatar: profile?['avatar_url'] as String?,
            region: profile?['resident_region'] as String?,
            resort: profile?['resident_resort'] as String?,
            statusText: isActivity
                ? (item.extraData['activity_status']?.toString() ??
                      'recruiting')
                : null,
            metaLine: isActivity ? _activityMetaLine(item) : null,
            likeCount: _likeCounts[item.id] ?? 0,
            liked: _likedIds.contains(item.id),
            showCommentAction: !isActivity,
            onToggleLike: widget.kind == MyContentKind.favorites
                ? () => _toggleLike(item)
                : null,
            onOpenDetail: () => _openDetail(item),
            onOpenImage: (urls, i) => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ImageGalleryPage(imageUrls: urls, initialIndex: i),
              ),
            ),
            onOpenVideo: (media) => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VideoPlayerPage(url: media.url),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _emptyListView(String title, String text) {
    return RefreshIndicator(
      onRefresh: _load,
      child: AppStateView(
        icon: AppIcons.mountain,
        title: title,
        description: text,
      ),
    );
  }
}

/// 一条「我发过的评论」，参考 X 的对话流：
///
///   原帖作者头像
///        │        作者名 · 原帖标题（点击进原帖）
///        │
///   我的头像      我 · 时间   （回复 @某人）
///                 评论内容
class _CommentThreadRow extends StatelessWidget {
  const _CommentThreadRow({
    required this.postTitle,
    required this.postAuthorName,
    required this.postAuthorAvatar,
    required this.replyTo,
    required this.content,
    required this.time,
    required this.myAvatar,
    this.onOpenPost,
  });

  final String postTitle;
  final String postAuthorName;
  final String? postAuthorAvatar;
  final String? replyTo;
  final String content;
  final String time;
  final String myAvatar;
  final VoidCallback? onOpenPost;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onOpenPost,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.line)),
        ),
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          AppSpace.lg,
          AppSpace.xl,
          AppSpace.lg,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                AppAvatar(url: postAuthorAvatar, size: 32),
                Container(width: 2, height: 28, color: colors.line),
                AppAvatar(url: myAvatar, size: 32),
              ],
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          postAuthorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption.copyWith(
                            color: colors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(AppIcons.chevron, size: 14, color: colors.muted),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    postTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodySmall.copyWith(color: colors.ink),
                  ),
                  const SizedBox(height: AppSpace.md),
                  Row(
                    children: [
                      Text(
                        '我',
                        style: AppText.caption.copyWith(
                          color: colors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (replyTo != null && replyTo!.isNotEmpty) ...[
                        const SizedBox(width: AppSpace.xs),
                        Flexible(
                          child: Text(
                            '回复 @$replyTo',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.caption.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: AppSpace.xs),
                      Text(
                        '· $time',
                        style: AppText.caption.copyWith(color: colors.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    content,
                    style: AppText.body.copyWith(color: colors.ink),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
