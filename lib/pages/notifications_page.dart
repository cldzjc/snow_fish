import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/notification_group.dart';
import '../services/entity_service.dart';
import '../services/moderation_service.dart';
import '../services/notification_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../widgets/app/notification_tile.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/app_tabs.dart';
import 'login_page.dart';
import 'post_detail_page.dart';
import 'profile_page.dart';

/// 底部导航红点监听的未读数量。
final ValueNotifier<int> notificationUnreadCount = ValueNotifier<int>(0);

/// 只刷新未读数量（一次极小的 RPC），不重新拉通知列表。
///
/// 底部导航切到通知页、或 App 回到前台时调用，保证角标是新的。
Future<void> refreshNotificationUnread() async {
  if (Supabase.instance.client.auth.currentUser == null) {
    notificationUnreadCount.value = 0;
    return;
  }
  try {
    final unread = await Supabase.instance.client.rpc(
      'get_notification_unread_count',
    );
    final count = unread is num ? unread.toInt() : 0;
    if (count != notificationUnreadCount.value) {
      notificationUnreadCount.value = count;
    }
  } catch (_) {
    // 后台刷新失败不打扰用户，等下一次。
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: NotificationCategory.values.length,
    vsync: this,
  );

  /// 每个分类各有一份列表，AppBar 的「全部已读」要作用在当前分类上。
  late final List<GlobalKey<_CategoryFeedState>> _feedKeys = List<
      GlobalKey<_CategoryFeedState>>.generate(
    NotificationCategory.values.length,
    (_) => GlobalKey<_CategoryFeedState>(),
  );

  /// 未读角标的后台刷新：定时 + 回到前台。
  ///
  /// 不做实时推送，靠这两个时机保证用户逛着逛着铃铛不会一直是旧数字。
  Timer? _unreadTimer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    refreshNotificationUnread();
    _unreadTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => refreshNotificationUnread(),
    );
    _lifecycle = AppLifecycleListener(onResume: refreshNotificationUnread);
  }

  @override
  void dispose() {
    _unreadTimer?.cancel();
    _lifecycle.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _markCurrentCategoryRead() async {
    final state = _feedKeys[_tabs.index].currentState;
    await state?.markAllRead();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final loggedIn = Supabase.instance.client.auth.currentUser != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('消息'),
        actions: [
          if (loggedIn)
            TextButton(
              onPressed: _markCurrentCategoryRead,
              child: Text(
                '全部已读',
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
            ),
        ],
      ),
      body: loggedIn
          ? Column(
              children: [
                Container(
                  color: colors.paper,
                  child: AppTabs(
                    tabs: NotificationCategory.values
                        .map((category) => category.label)
                        .toList(growable: false),
                    index: _tabs.index,
                    onChanged: (index) => setState(() => _tabs.index = index),
                    height: 42,
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      for (var i = 0; i < NotificationCategory.values.length; i++)
                        _CategoryFeed(
                          key: _feedKeys[i],
                          category: NotificationCategory.values[i],
                        ),
                    ],
                  ),
                ),
              ],
            )
          : AppStateView.login(
              onLogin: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LoginPage()),
              ),
            ),
    );
  }
}

/// 单个分类下的消息流：独立分页、独立下拉刷新，切换 Tab 不重新加载。
class _CategoryFeed extends StatefulWidget {
  const _CategoryFeed({super.key, required this.category});

  final NotificationCategory category;

  @override
  State<_CategoryFeed> createState() => _CategoryFeedState();
}

class _CategoryFeedState extends State<_CategoryFeed>
    with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 20;

  final ScrollController _scroll = ScrollController();

  final List<NotificationGroup> _items = <NotificationGroup>[];
  final Set<String> _readLocally = <String>{};
  Set<String> _pendingRequests = <String>{};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  bool _isUnread(NotificationGroup item) =>
      item.unread && !_readLocally.contains(item.groupKey);

  Future<void> _load({bool showSkeleton = true}) async {
    // 下拉刷新保留现有内容，只有首次加载才显示骨架。
    if (showSkeleton) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    try {
      final items = await NotificationService.fetchPage(
        category: widget.category,
        limit: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(items);
        _hasMore = items.length >= _pageSize;
        _loading = false;
        _readLocally.clear();
      });
      await _loadPending(items);
      await refreshNotificationUnread();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    setState(() => _loadingMore = true);
    try {
      final more = await NotificationService.fetchPage(
        category: widget.category,
        limit: _pageSize,
        offset: _items.length,
      );
      if (!mounted) return;
      final existing = _items.map((item) => item.groupKey).toSet();
      final fresh = more
          .where((item) => !existing.contains(item.groupKey))
          .toList(growable: false);
      setState(() {
        _items.addAll(fresh);
        // 去重后没有新增说明已经到底了，避免一直转圈。
        _hasMore = more.length >= _pageSize && fresh.isNotEmpty;
        _loadingMore = false;
      });
      await _loadPending(fresh);
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// 活动申请是否还待处理（决定是否显示同意/婉拒按钮）。
  Future<void> _loadPending(List<NotificationGroup> items) async {
    final ids = items
        .map((item) => item.requestId)
        .whereType<String>()
        .toList(growable: false);
    if (ids.isEmpty) {
      if (mounted && _pendingRequests.isNotEmpty) {
        setState(() => _pendingRequests = <String>{});
      }
      return;
    }
    final pending = await NotificationService.pendingRequestIds(ids);
    if (!mounted) return;
    setState(() => _pendingRequests = pending);
  }

  Future<void> _markRead(NotificationGroup item) async {
    if (!_isUnread(item)) return;
    // 先本地置灰，避免网络慢时点了还显示未读。
    setState(() => _readLocally.add(item.groupKey));
    final next = notificationUnreadCount.value - item.ids.length;
    notificationUnreadCount.value = next < 0 ? 0 : next;
    try {
      await NotificationService.markRead(item.ids);
    } catch (_) {
      // 标记失败不阻断跳转，下次刷新会重新算。
    }
    await refreshNotificationUnread();
  }

  Future<void> _markAllRead() async {
    try {
      await NotificationService.markAllRead(category: widget.category);
      await _load(showSkeleton: false);
      await refreshNotificationUnread();
      if (mounted) _toast('已全部标为已读');
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '操作失败'));
    }
  }

  /// 供页面顶部「全部已读」按钮调用。
  Future<void> markAllRead() async {
    await _markAllRead();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(NotificationGroup item) async {
    if (!item.targetAlive || item.entityId == null) {
      // 内容没了也要给出明确说法，不能让用户点了没反应。
      await _markRead(item);
      if (!mounted) return;
      _toast(
        item.isCommentLike || item.isComment || item.isReply
            ? '这条内容已被删除或隐藏'
            : '目标内容已不可见',
      );
      return;
    }
    await _markRead(item);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostDetailPage(
          postId: item.entityId!,
          highlightCommentId: item.commentId,
        ),
      ),
    );
    if (mounted) await _load(showSkeleton: false);
  }

  Future<void> _respondRequest(NotificationGroup item, bool accept) async {
    final requestId = item.requestId;
    if (requestId == null) return;
    try {
      await EntityService().respondActivityRequest(requestId, accept: accept);
      await _markRead(item);
      await _load(showSkeleton: false);
      if (!mounted) return;
      _toast(accept ? '已同意，对方会收到通知' : '已婉拒，对方会收到通知');
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '操作失败'));
    }
  }

  Future<void> _showApplicantPhone(NotificationGroup item) async {
    final requestId = item.requestId;
    if (requestId == null) return;
    try {
      final phone = await EntityService().activityContact(requestId);
      if (!mounted) return;
      await showAppInfo(
        context,
        title: '申请人的手机号',
        child: SelectableText(
          phone,
          style: AppText.title.copyWith(color: context.colors.ink),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '暂时拿不到手机号'));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_loading) return const AppLoadingSkeleton(rows: 3);
    if (_error != null) return AppStateView.error(onRetry: _load);

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(showSkeleton: false),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 92),
          children: [
            if (widget.category == NotificationCategory.all)
              const _PushUnavailableBanner(),
            const SizedBox(height: 72),
            AppStateView(
              icon: AppIcons.bell,
              title: widget.category == NotificationCategory.all
                  ? '暂时没有消息'
                  : '这个分类还没有消息',
              description: widget.category == NotificationCategory.interaction
                  ? '有人点赞、评论或回复你时，会出现在这里。'
                  : '有新消息时会在这里提醒你。',
            ),
          ],
        ),
      );
    }

    final headerCount = widget.category == NotificationCategory.all ? 1 : 0;

    return RefreshIndicator(
      onRefresh: () => _load(showSkeleton: false),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 92),
        itemCount: headerCount + _items.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index < headerCount) return const _PushUnavailableBanner();
          final itemIndex = index - headerCount;
          if (itemIndex >= _items.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpace.xxl),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          final item = _items[itemIndex];
          return NotificationTile(
            item: item,
            unread: _isUnread(item),
            onTap: () => _open(item),
            onOpenActor: item.actors.isEmpty
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProfilePage(userId: item.actors.first.id),
                    ),
                  ),
            actions: _buildActions(item),
          );
        },
      ),
    );
  }

  /// 活动申请 / 风控告警的专属操作。
  Widget? _buildActions(NotificationGroup item) {
    if (item.type == 'activity_request') {
      final requestId = item.requestId;
      if (requestId == null || !_pendingRequests.contains(requestId)) {
        return null;
      }
      return Wrap(
        spacing: AppSpace.sm,
        children: [
          TextButton(
            onPressed: () => _showApplicantPhone(item),
            child: const Text('获取手机号'),
          ),
          TextButton(
            onPressed: () => _respondRequest(item, false),
            child: const Text('婉拒'),
          ),
          TextButton(
            onPressed: () => _respondRequest(item, true),
            child: const Text('同意'),
          ),
        ],
      );
    }
    if (item.type == 'risk_alert') {
      final actorId = item.actors.isEmpty ? null : item.actors.first.id;
      if (actorId == null) return null;
      return Wrap(
        spacing: AppSpace.sm,
        children: [
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => ProfilePage(userId: actorId)),
            ),
            child: const Text('看这个人的主页'),
          ),
          TextButton(
            onPressed: () => _dismissRisk(item),
            child: const Text('不必理会'),
          ),
          TextButton(
            onPressed: () => _banFromRisk(item, actorId),
            child: Text(
              '封禁该用户',
              style: TextStyle(color: context.colors.danger),
            ),
          ),
        ],
      );
    }
    return null;
  }

  Future<void> _dismissRisk(NotificationGroup item) async {
    try {
      await Supabase.instance.client.rpc(
        'dismiss_risk_alert',
        params: {'p_notification_id': item.ids.first},
      );
      setState(() => _readLocally.add(item.groupKey));
      await refreshNotificationUnread();
      if (!mounted) return;
      _toast('已忽略这条告警');
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '操作失败'));
    }
  }

  Future<void> _banFromRisk(NotificationGroup item, String userId) async {
    final confirmed = await showAppConfirm(
      context,
      title: '封禁这个账号？',
      message: '封禁后对方无法发布内容、评论和参与活动，已有内容会被隐藏。解封可恢复。',
      confirmLabel: '封禁',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      final hidden = await ModerationService().suspendUser(
        userId: userId,
        reason: '疑似刷屏（来自风控告警）',
      );
      await _dismissRisk(item);
      if (!mounted) return;
      _toast('已封禁，隐藏了 $hidden 条内容');
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '封禁失败'));
    }
  }
}


/// 消息页顶部的常驻横幅。
///
/// 站外推送（Web Push）在国内安卓浏览器基本不可用，苹果也要用户先「添加到主屏幕」，
/// 与其做一半不如不开这个口子，用一条真诚的提示把用户请回站内。
class _PushUnavailableBanner extends StatelessWidget {
  const _PushUnavailableBanner();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.md,
        AppSpace.xl,
        AppSpace.xs,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: AppSpace.md,
      ),
      decoration: BoxDecoration(
        color: colors.soft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.info, size: 16, color: colors.muted),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              '当前作者因为没钱，没法做站外消息推送，还请大家常回家看看~',
              style: AppText.caption.copyWith(color: colors.muted, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
