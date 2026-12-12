import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../services/entity_service.dart';
import '../services/moderation_service.dart';
import '../utils/time_utils.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import 'login_page.dart';
import 'post_detail_page.dart';
import 'profile_page.dart';
import '../utils/error_text.dart';

/// 底部导航红点监听的未读数量。
final ValueNotifier<int> notificationUnreadCount = ValueNotifier<int>(0);

/// 只刷新未读数量（一次极小的 RPC），不重新拉通知列表。
///
/// 底部导航切到通知页、或 App 回到前台时调用，保证角标是新的。
Future<void> refreshNotificationUnread() async {
  final client = Supabase.instance.client;
  if (client.auth.currentUser == null) {
    notificationUnreadCount.value = 0;
    return;
  }
  try {
    final unread = await client.rpc('get_notification_unread_count');
    final count = unread is int ? unread : (unread as num?)?.toInt() ?? 0;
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
    with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 50;

  final SupabaseClient _client = Supabase.instance.client;
  final Set<String> _markedLocally = <String>{};

  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  Set<String> _pendingRequests = <String>{};
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  /// 未读角标的后台刷新：定时 + 回到前台。
  ///
  /// 原来只在 initState 里算一次，整个会话都不会再更新，
  /// 用户逛着逛着收到新消息，底部铃铛一直是旧的。
  Timer? _unreadTimer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _load();
    _unreadTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _refreshUnreadOnly(),
    );
    _lifecycle = AppLifecycleListener(onResume: _refreshUnreadOnly);
  }

  @override
  void dispose() {
    _unreadTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// 只更新角标数字，不重新拉整页列表。
  Future<void> _refreshUnreadOnly() => refreshNotificationUnread();

  Future<void> _load() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      if (!mounted) return;
      setState(() {
        _items = <Map<String, dynamic>>[];
        _loading = false;
        _error = null;
      });
      notificationUnreadCount.value = 0;
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _client
          .from('notifications')
          .select()
          .eq('recipient_id', userId)
          .order('created_at', ascending: false)
          .limit(_pageSize);
      final unread = await _client.rpc('get_notification_unread_count');
      if (!mounted) return;
      final pending = await _loadPendingRequests(rows as List);
      if (!mounted) return;
      setState(() {
        _items = List<Map<String, dynamic>>.from(rows);
        _pendingRequests = pending;
        _markedLocally.clear();
        _loading = false;
      });
      notificationUnreadCount.value = unread is int
          ? unread
          : (unread as num?)?.toInt() ?? 0;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  bool _isUnread(Map<String, dynamic> item) =>
      item['read_at'] == null && !_markedLocally.contains(item['id']);

  /// 哪些活动申请还没被处理（决定通知里是否显示操作按钮）。
  Future<Set<String>> _loadPendingRequests(List<dynamic> rows) async {
    final ids = rows
        .where((row) => row['notification_type'] == 'activity_request')
        .map((row) => row['request_id'] as String?)
        .whereType<String>()
        .toSet();
    if (ids.isEmpty) return <String>{};
    try {
      final result = await _client
          .from('activity_requests')
          .select('id')
          .inFilter('id', ids.toList())
          .eq('status', 'pending');
      return (result as List)
          .map((row) => row['id'] as String)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _markRead(Map<String, dynamic> item) async {
    if (!_isUnread(item)) return;
    try {
      await _client.rpc(
        'mark_notification_read',
        params: {'p_notification_id': item['id']},
      );
      if (!mounted) return;
      setState(() => _markedLocally.add(item['id'] as String));
      final next = notificationUnreadCount.value - 1;
      notificationUnreadCount.value = next < 0 ? 0 : next;
    } catch (_) {
      // 标记失败不阻断后续跳转。
    }
  }

  Future<void> _markAllRead() async {
    try {
      await _client.rpc('mark_all_notifications_read');
      notificationUnreadCount.value = 0;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    }
  }

  Future<void> _handleTap(Map<String, dynamic> item) async {
    await _markRead(item);
    final entityId = item['entity_id'] as String?;
    if (!mounted || entityId == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PostDetailPage(postId: entityId)),
    );
    if (mounted) await _load();
  }

  /// 发起者处理活动申请。
  Future<void> _respondRequest(Map<String, dynamic> item, bool accept) async {
    final requestId = item['request_id'] as String?;
    if (requestId == null || requestId.isEmpty) return;
    try {
      await EntityService().respondActivityRequest(requestId, accept: accept);
      await _markRead(item);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(accept ? '已同意，对方会收到通知' : '已婉拒，对方会收到通知'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    }
  }

  /// 发起者查看申请人手机号。
  Future<void> _showApplicantPhone(Map<String, dynamic> item) async {
    final requestId = item['request_id'] as String?;
    if (requestId == null || requestId.isEmpty) return;
    try {
      final phone = await EntityService().activityContact(requestId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('申请人的手机号'),
          content: SelectableText(phone),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '暂时拿不到手机号'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('通知'),
        actions: [
          TextButton(
            onPressed: _items.isEmpty ? null : _markAllRead,
            child: Text(
              '全部已读',
              style: AppText.bodySmall.copyWith(color: colors.muted),
            ),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const AppLoadingSkeleton(rows: 3);
    if (_client.auth.currentUser == null) {
      return AppStateView.login(
        onLogin: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LoginPage()),
        ),
      );
    }
    if (_error != null) return AppStateView.error(onRetry: _load);
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 92),
          children: const [
            _PushUnavailableBanner(),
            SizedBox(height: 96),
            AppStateView(
              icon: AppIcons.bell,
              title: '暂时没有通知',
              description: '有人点赞、评论或回复你时，会出现在这里。',
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 92),
        // 顶部多一条常驻横幅，告诉用户为什么收不到站外推送。
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) return const _PushUnavailableBanner();
          final item = _items[index - 1];
          return _NotificationRow(
            item: item,
            unread: _isUnread(item),
            onTap: () => _handleTap(item),
            actions: _buildRequestActions(item) ?? _buildRiskActions(item),
          );
        },
      ),
    );
  }

  /// 活动申请通知里的三个操作。
  Widget? _buildRequestActions(Map<String, dynamic> item) {
    if (item['notification_type'] != 'activity_request') return null;
    final requestId = item['request_id'] as String?;
    if (requestId == null || !_pendingRequests.contains(requestId)) return null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.sm),
      child: Wrap(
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
      ),
    );
  }

  /// 风控告警：封禁 / 不必理会。
  Widget? _buildRiskActions(Map<String, dynamic> item) {
    if (item['notification_type'] != 'risk_alert') return null;
    final actorId = item['actor_id'] as String?;
    if (actorId == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.sm),
      child: Wrap(
        spacing: AppSpace.sm,
        children: [
          TextButton(
            onPressed: () => _openActorProfile(actorId),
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
      ),
    );
  }

  Future<void> _openActorProfile(String userId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)),
    );
    if (mounted) await _load();
  }

  Future<void> _dismissRisk(Map<String, dynamic> item) async {
    try {
      await _client.rpc(
        'dismiss_risk_alert',
        params: {'p_notification_id': item['id']},
      );
      if (!mounted) return;
      setState(() => _markedLocally.add(item['id'] as String));
      final next = notificationUnreadCount.value - 1;
      notificationUnreadCount.value = next < 0 ? 0 : next;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已忽略这条告警')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    }
  }

  Future<void> _banFromRisk(Map<String, dynamic> item, String userId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('封禁这个账号？'),
        content: const Text('封禁后对方无法发布内容、评论和参与活动，已有内容会被隐藏。解封可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('封禁'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final hidden = await ModerationService().suspendUser(
        userId: userId,
        reason: '疑似刷屏（来自风控告警）',
      );
      await _dismissRisk(item);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已封禁，隐藏了 $hidden 条内容')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '封禁失败'))),
      );
    }
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.item,
    required this.unread,
    required this.onTap,
    this.actions,
  });

  final Map<String, dynamic> item;
  final bool unread;
  final VoidCallback onTap;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final createdAt = DateTime.tryParse(item['created_at']?.toString() ?? '');
    final hasTarget = item['entity_id'] != null;

    return Semantics(
      button: true,
      label: unread ? '未读通知' : '已读通知',
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.line)),
          ),
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.lg,
            AppSpace.lg,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: unread ? colors.ink : colors.soft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  AppIcons.bell,
                  size: 18,
                  color: unread ? colors.paper : colors.muted,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item['title']?.toString() ?? '系统通知',
                      style: AppText.body.copyWith(
                        color: colors.ink,
                        fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      item['body']?.toString() ?? '',
                      style: AppText.bodySmall.copyWith(color: colors.muted),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Text(
                      [
                        unread ? '未读' : '已读',
                        if (createdAt != null)
                          TimeUtils.formatRelativeTime(createdAt),
                      ].join(' · '),
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                    if (actions != null) actions!,
                  ],
                ),
              ),
              if (hasTarget && actions == null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.sm),
                  child: Icon(AppIcons.chevron, size: 18, color: colors.muted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 通知页顶部的常驻横幅。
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
              style: AppText.caption.copyWith(
                color: colors.muted,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
