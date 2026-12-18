import 'package:flutter/material.dart';

import '../models/base_entity.dart';
import '../models/entity_feed_page.dart';
import '../models/refresh_result.dart';
import '../services/entity_service.dart';
import '../services/feed_cache.dart';
import '../services/like_stats_cache.dart';
import '../services/my_profile_store.dart';
import '../services/profile_cache.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/board_top_section.dart';
import '../widgets/post_card.dart';
import 'image_gallery_page.dart';
import 'post_detail_page.dart';
import 'profile_page.dart';
import 'video_player_page.dart';
import '../utils/error_text.dart';

/// 发布或删除后触发列表刷新（+1）。
final ValueNotifier<int> feedRefreshTick = ValueNotifier<int>(0);

class PostsListWidget extends StatefulWidget {
  const PostsListWidget({
    super.key,
    this.topInset = 0,
    this.circleIds,
    this.emptyTitle,
    this.emptyDescription,
    this.pinSection,
    this.showBanner = false,
    this.header,
  });

  /// 列表顶部的留白（首页把顶栏做成浮层后，用它让首条内容落在顶栏下方）。
  /// 这段留白属于滚动内容，会和列表一起滚走，不会在顶部留下空白。
  final double topInset;

  /// 列表最上方的自定义头（例如 ?圈 的当前圈子栏）。
  /// 放进列表里一起滚动，这样在头部区域下拉也能触发下拉刷新。
  final Widget? header;

  /// 非空时只展示这些圈子下的帖子；为空时是 sk社区。
  final List<String>? circleIds;

  /// 空列表时的文案。
  final String? emptyTitle;
  final String? emptyDescription;

  /// 非空时在列表最上方加一块板块置顶大图区（见 [BoardSection]）。
  /// 个人主页等场景不传，就不会有多余的置顶区域。
  final String? pinSection;

  /// 是否在置顶区上方显示公告横幅。只有首页板块需要。
  final bool showBanner;

  @override
  State<PostsListWidget> createState() => PostsListWidgetState();
}

class PostsListWidgetState extends State<PostsListWidget>
    with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 20;

  final EntityService _entityService = EntityService();
  final Map<String, int> _likeCounts = {};
  final Set<String> _likedIds = {};
  final Set<String> _likeInFlight = {};
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<BoardTopSectionState> _topKey =
      GlobalKey<BoardTopSectionState>();

  final List<BaseEntity> _posts = <BaseEntity>[];
  bool _initialLoading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _profilesLoading = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    feedRefreshTick.addListener(_onExternalRefresh);
    MyProfileStore.changedTick.addListener(_onProfileChanged);
    _loadInitial();
  }

  @override
  void dispose() {
    feedRefreshTick.removeListener(_onExternalRefresh);
    MyProfileStore.changedTick.removeListener(_onProfileChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  /// 自己的资料（昵称/地区）变了：清掉作者缓存再拉一次。
  void _onProfileChanged() {
    if (!mounted) return;
    final myId = MyProfileStore.userId;
    if (myId != null) ProfileCache.invalidate(myId);
    reloadProfiles();
  }

  /// 重新拉一遍当前列表所有作者的资料（地区标签会跟着更新）。
  Future<void> reloadProfiles() async {
    if (!mounted) return;
    final posts = List<BaseEntity>.from(_posts);
    if (posts.isEmpty) return;
    await _loadProfiles(posts, force: true);
  }

  void _onExternalRefresh() {
    if (mounted) _refresh();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  @override
  void didUpdateWidget(covariant PostsListWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_circleKey(oldWidget.circleIds) != _circleKey(widget.circleIds)) {
      _loadInitial();
    }
  }

  static String _circleKey(List<String>? ids) =>
      (ids ?? const <String>[]).join('|');

  bool get _isCircleFeed => (widget.circleIds ?? const <String>[]).isNotEmpty;

  /// 首屏数据在 [FeedCache] 里的 key，开屏预取用的是同一个。
  String get _feedKey => _isCircleFeed
      ? FeedCache.circleKey(widget.circleIds!)
      : FeedCache.homeKey;

  Future<List<BaseEntity>> _fetchPage(int offset) async {
    final page = await _fetchMergedPage(offset);
    return page.posts;
  }

  /// 优先走合并查询；RPC 不可用（迁移没跑 / 网络异常）时回退到老路径。
  ///
  /// 合并查询顺手把作者资料和点赞状态带回来，直接灌进全局缓存，
  /// 这样后面的 [_loadProfiles] / [_loadLikeStats] 都不用再发请求。
  Future<EntityFeedPage> _fetchMergedPage(int offset) async {
    try {
      final page = await _entityService.fetchFeedMerged(
        circleIds: _isCircleFeed ? widget.circleIds : null,
        limit: _pageSize,
        offset: offset,
      );
      ProfileCache.prime(page.profiles);
      LikeStatsCache.putAll(page.likeCounts, page.likedIds);
      return page;
    } catch (error) {
      debugPrint('合并信息流查询失败，回退多请求路径: $error');
      final posts = _isCircleFeed
          ? await _entityService.fetchCirclePosts(
              circleIds: widget.circleIds!,
              limit: _pageSize,
              offset: offset,
            )
          : await _entityService.fetchSkCommunity(
              limit: _pageSize,
              offset: offset,
            );
      return EntityFeedPage(
        posts: posts,
        profiles: const {},
        likeCounts: const {},
        likedIds: const {},
      );
    }
  }

  Future<void> _loadInitial({
    bool showSkeleton = true,
    bool forceProfiles = false,
  }) async {
    if (showSkeleton) {
      setState(() {
        _initialLoading = true;
        _error = null;
      });
    } else {
      // 下拉刷新时保留现有内容，避免列表闪成骨架屏。
      setState(() => _error = null);
    }
    try {
      // 首屏优先吃开屏期间的预取结果；刷新则强制换新。
      final posts = await (showSkeleton
          ? FeedCache.load<List<BaseEntity>>(_feedKey, () => _fetchPage(0))
          : FeedCache.refresh<List<BaseEntity>>(_feedKey, () => _fetchPage(0)));
      if (!mounted) return;
      final known = _posts.map((item) => item.id).toSet();
      setState(() {
        _posts
          ..clear()
          ..addAll(posts);
        _hasMore = posts.length >= _pageSize;
        _initialLoading = false;
      });
      _lastNewCount = known.isEmpty
          ? 0
          : posts.where((item) => !known.contains(item.id)).length;
      _lastFailed = false;
      _loadProfiles(posts, force: forceProfiles);
      _loadLikeStats(posts);
    } catch (e) {
      if (!mounted) return;
      _lastFailed = true;
      setState(() {
        _error = e.toString();
        _initialLoading = false;
      });
    }
  }

  /// 最近一次刷新的增量与失败状态，供 [refreshNow] 返回。
  int _lastNewCount = 0;
  bool _lastFailed = false;

  Future<void> _refresh() =>
      _loadInitial(showSkeleton: false, forceProfiles: true);

  /// 下拉刷新：返回相比刷新前「新增」的条数。
  Future<RefreshResult> refreshNow() async {
    // 置顶区和公告跟着一起换新，否则撤掉置顶后要等下次重进才消失。
    await _topKey.currentState?.refresh();
    await _loadInitial(showSkeleton: false, forceProfiles: true);
    if (_lastFailed) return RefreshResult.failure;
    return RefreshResult(newCount: _lastNewCount, total: _posts.length);
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _initialLoading) return;
    setState(() => _loadingMore = true);
    try {
      final more = await _fetchPage(_posts.length);
      if (!mounted) return;
      final existing = _posts.map((item) => item.id).toSet();
      final fresh = more.where((item) => !existing.contains(item.id)).toList();
      setState(() {
        _posts.addAll(fresh);
        _hasMore = more.length >= _pageSize;
        _loadingMore = false;
      });
      if (fresh.isNotEmpty) {
        _loadProfiles(fresh);
        _loadLikeStats(fresh);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _loadProfiles(
    List<BaseEntity> posts, {
    bool force = false,
  }) async {
    if (!mounted) return;
    final userIds = posts.map((post) => post.userId).toSet().toList();
    final needsLoad =
        force || userIds.any((userId) => ProfileCache.get(userId) == null);
    if (!needsLoad) {
      if (_profilesLoading) setState(() => _profilesLoading = false);
      return;
    }

    setState(() => _profilesLoading = true);
    try {
      await ProfileCache.ensure(userIds, force: force);
    } finally {
      if (mounted) setState(() => _profilesLoading = false);
    }
  }

  Future<void> _loadLikeStats(List<BaseEntity> posts) async {
    final ids = posts.map((item) => item.id).toList();
    if (ids.isEmpty) return;

    // 合并查询已经带回了点赞状态，先用缓存里的，只补缺的那些。
    final seededCounts = <String, int>{};
    final seededLiked = <String>{};
    final missing = <String>[];
    for (final id in ids) {
      final count = LikeStatsCache.countOf(id);
      final liked = LikeStatsCache.likedOf(id);
      if (count != null && liked != null) {
        seededCounts[id] = count;
        if (liked) seededLiked.add(id);
      } else {
        missing.add(id);
      }
    }
    if (seededCounts.isNotEmpty && mounted) {
      setState(() {
        _likeCounts.addAll(seededCounts);
        _likedIds.addAll(seededLiked);
      });
    }
    if (missing.isEmpty) return;

    try {
      // 两个查询互不依赖，并行发；串行会白白多等一个来回。
      final results = await Future.wait<Object>([
        _entityService.fetchLikeCounts(missing),
        _entityService.fetchLikedEntityIds(missing),
      ]);
      if (!mounted) return;
      final counts = results[0] as Map<String, int>;
      final liked = results[1] as Set<String>;
      LikeStatsCache.putAll(counts, liked);
      setState(() {
        _likeCounts.addAll(counts);
        _likedIds.addAll(liked);
      });
    } catch (e) {
      debugPrint('加载点赞统计失败: $e');
    }
  }

  Future<void> _toggleLike(BaseEntity post) async {
    if (_likeInFlight.contains(post.id)) return;
    _likeInFlight.add(post.id);
    final likedBefore = _likedIds.contains(post.id);
    final countBefore = _likeCounts[post.id] ?? 0;
    setState(() {
      if (likedBefore) {
        _likedIds.remove(post.id);
        _likeCounts[post.id] = countBefore > 0 ? countBefore - 1 : 0;
      } else {
        _likedIds.add(post.id);
        _likeCounts[post.id] = countBefore + 1;
      }
    });
    LikeStatsCache.setLike(
      post.id,
      liked: !likedBefore,
      count: _likeCounts[post.id],
    );
    try {
      await _entityService.toggleVote(entityId: post.id, score: 5);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (likedBefore) {
          _likedIds.add(post.id);
        } else {
          _likedIds.remove(post.id);
        }
        _likeCounts[post.id] = countBefore;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    } finally {
      _likeInFlight.remove(post.id);
    }
  }

  void _openDetail(String postId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PostDetailPage(postId: postId)),
    );
  }

  void _openProfile(String userId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_initialLoading) {
      return const AppLoadingSkeleton();
    }

    final hasHeader = widget.header != null;

    if (_error != null && _posts.isEmpty) {
      final message = _error!;
      final text = message.contains('network:')
          ? '网络连接失败，请检查网络'
          : message.contains('permission:')
          ? '权限不足，无法加载内容'
          : '暂时没有加载出来';
      // 用可滚动容器包住错误态：这样下拉刷新依然可用，不会卡死在错误页。
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: widget.topInset),
        children: [
          if (hasHeader) widget.header!,
          AppStateView(
            icon: AppIcons.alert,
            title: text,
            description: '请检查网络后再试一次。',
            actionLabel: '重新加载',
            onAction: _loadInitial,
          ),
        ],
      );
    }

    // 置顶区是列表的第 0 项（有 pinSection 时才有），
    // 这样它会跟着内容一起滚走，不会长期占着首屏。
    final hasPin = (widget.pinSection ?? '').isNotEmpty;
    final headerCount = (hasHeader ? 1 : 0) + (hasPin ? 1 : 0);

    if (_posts.isEmpty && !hasPin && !hasHeader) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: widget.topInset),
        children: [
          AppStateView(
            icon: AppIcons.mountain,
            title: widget.emptyTitle ?? '还没有动态',
            description: widget.emptyDescription ?? '留一点空白，等下一段雪上的故事。',
          ),
        ],
      );
    }

    // 有置顶区但还没有帖子时，空状态也放进列表里，
    // 否则整块置顶会连同空状态一起被挡住。
    final tailCount = _posts.isEmpty ? 1 : (_hasMore ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: widget.topInset, bottom: 92),
      itemCount: headerCount + _posts.length + tailCount,
      itemBuilder: (context, index) {
        if (index < headerCount) {
          if (hasHeader && index == 0) return widget.header!;
          return BoardTopSection(
            key: _topKey,
            section: widget.pinSection!,
            showBanner: widget.showBanner,
            onOpenPin: _openDetail,
          );
        }
        final postIndex = index - headerCount;
        if (postIndex >= _posts.length) {
          if (_posts.isEmpty) {
            return Padding(
              padding: const EdgeInsets.only(top: AppSpace.huge),
              child: AppStateView(
                icon: AppIcons.mountain,
                title: widget.emptyTitle ?? '还没有动态',
                description:
                    widget.emptyDescription ?? '留一点空白，等下一段雪上的故事。',
              ),
            );
          }
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Center(child: _LoadMoreIndicator()),
          );
        }
        return PostCard(
          key: ValueKey<String>(_posts[postIndex].id),
          post: _posts[postIndex],
          authorName: (() {
            final nickname =
                (ProfileCache.get(_posts[postIndex].userId)?['nickname']
                        as String?)
                    ?.trim();
            if (nickname == null || nickname.isEmpty) {
              return _profilesLoading ? '加载资料…' : '雪友';
            }
            return nickname;
          })(),
          authorAvatar:
              ProfileCache.get(_posts[postIndex].userId)?['avatar_url']
                  as String?,
          region:
              ProfileCache.get(_posts[postIndex].userId)?['resident_region']
                  as String?,
          resort:
              ProfileCache.get(_posts[postIndex].userId)?['resident_resort']
                  as String?,
          likeCount: _likeCounts[_posts[postIndex].id] ?? 0,
          liked: _likedIds.contains(_posts[postIndex].id),
          onOpenDetail: () => _openDetail(_posts[postIndex].id),
          onOpenProfile: () => _openProfile(_posts[postIndex].userId),
          onToggleLike: () => _toggleLike(_posts[postIndex]),
          onOpenImage: (urls, i) => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  ImageGalleryPage(imageUrls: urls, initialIndex: i),
            ),
          ),
          onOpenVideo: (media) => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => VideoPlayerPage(url: media.url)),
          ),
        );
      },
    );
  }
}

/// 列表底部的「加载更多历史内容」小动画：三个点依次起伏。
class _LoadMoreIndicator extends StatefulWidget {
  const _LoadMoreIndicator();

  @override
  State<_LoadMoreIndicator> createState() => _LoadMoreIndicatorState();
}

class _LoadMoreIndicatorState extends State<_LoadMoreIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _dotOpacity(int index) {
    final t = (_controller.value - index * 0.16) % 1.0;
    final wave = t < 0.5 ? t * 2 : (1 - t) * 2;
    return 0.25 + 0.75 * Curves.easeInOut.transform(wave.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2.5),
                  child: Opacity(
                    opacity: _dotOpacity(i),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.muted,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        Text(
          '正在加载更多历史内容',
          style: AppText.caption.copyWith(color: colors.muted),
        ),
      ],
    );
  }
}
