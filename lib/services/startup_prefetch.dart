import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../models/base_entity.dart';
import '../theme/app_spacing.dart';
import '../utils/media_url.dart';
import 'circle_repository.dart';
import 'entity_service.dart';
import 'feed_cache.dart';
import 'like_stats_cache.dart';
import 'my_profile_store.dart';
import 'profile_cache.dart';

/// 开屏动画期间把首屏要用的数据先拉回来。
///
/// 首页列表、约约约、圈信息流和作者头像都在这里预热；
/// 任何一个请求失败都只影响它自己，不会拖住启动。
class StartupPrefetch {
  StartupPrefetch._();

  static Future<void>? _task;

  static Future<void> start() => _task ??= _run();

  static Future<void> _run() async {
    // 首页走合并查询：一次拿回帖子 + 作者 + 点赞状态，并把结果灌进全局缓存，
    // 列表渲染时就不用再补两次请求。
    final home = _guard(_loadHomeMerged(), const <BaseEntity>[]);

    unawaited(
      _guard(
        FeedCache.load<List<BaseEntity>>(
          FeedCache.activitiesKey(),
          () => EntityService().fetchActivities(),
        ),
        const <BaseEntity>[],
      ),
    );

    // 圈信息流要等资料回来才知道看的是哪个圈。
    final circleFeed = () async {
      await _guardVoid(MyProfileStore.load());
      final membership = MyProfileStore.circle;
      if (membership == null) return;
      final scope = CircleRepository.instance.scopeIds(membership.district);
      await _guard(
        FeedCache.load<List<BaseEntity>>(
          FeedCache.circleKey(scope),
          () => _loadMerged(scope),
        ),
        const <BaseEntity>[],
      );
    }();

    final posts = await home;
    // 作者资料已经在合并查询里灌好了，这里只是兜住失败的作者。
    await _guard(ProfileCache.ensure(posts.map((post) => post.userId)), false);
    _prewarmAvatars(posts);

    await circleFeed;
  }

  static Future<List<BaseEntity>> _loadHomeMerged() =>
      FeedCache.load<List<BaseEntity>>(FeedCache.homeKey, () => _loadMerged());

  /// 合并查询并把作者 / 点赞状态写进全局缓存；失败时退回老的多请求路径。
  static Future<List<BaseEntity>> _loadMerged([List<String>? circleIds]) async {
    final service = EntityService();
    try {
      final page = await service.fetchFeedMerged(circleIds: circleIds, limit: 20);
      ProfileCache.prime(page.profiles);
      LikeStatsCache.putAll(page.likeCounts, page.likedIds);
      return page.posts;
    } catch (error) {
      debugPrint('开屏合并查询失败，回退多请求路径: $error');
      return circleIds == null
          ? service.fetchSkCommunity(limit: 20)
          : service.fetchCirclePosts(circleIds: circleIds);
    }
  }

  static Future<T> _guard<T>(Future<T> future, T fallback) async {
    try {
      return await future;
    } catch (error) {
      debugPrint('开屏预取失败: $error');
      return fallback;
    }
  }

  static Future<void> _guardVoid(Future<void> future) async {
    try {
      await future;
    } catch (error) {
      debugPrint('开屏预取失败: $error');
    }
  }

  /// 把卡片头的头像提前下载进图片缓存，避免首屏一个个闪出来。
  static void _prewarmAvatars(Iterable<BaseEntity> posts) {
    final urls = <String>{};
    for (final post in posts.take(12)) {
      final raw = ProfileCache.get(post.userId)?['avatar_url'] as String?;
      final url = raw?.trim() ?? '';
      // SVG 头像 Flutter 解码不了，卡片里本来也会退化成占位图标。
      if (url.isEmpty || url.toLowerCase().contains('.svg')) continue;
      urls.add(avatarThumb(url, AppSize.avatar));
    }
    for (final url in urls) {
      _preload(url);
    }
  }

  static void _preload(String url) {
    final stream = CachedNetworkImageProvider(
      url,
    ).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void done() => stream.removeListener(listener);
    listener = ImageStreamListener((_, _) => done(), onError: (_, _) => done());
    stream.addListener(listener);
  }
}
