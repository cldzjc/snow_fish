import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/upload_queue.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app/app_bottom_nav.dart';
import '../widgets/app/immersive.dart';
import 'activity_list_widget.dart';
import 'circle_feed_widget.dart';
import 'home_page.dart';
import 'login_page.dart';
import 'message_placeholder_page.dart';
import 'notifications_page.dart';
import 'posts_list_widget.dart';
import 'profile_page.dart';
import 'publish_hub_page.dart';

class HomeTabs extends StatefulWidget {
  const HomeTabs({super.key});

  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> {
  /// IndexedStack 下标：0 首页 / 1 私信 / 2 通知 / 3 我的。
  /// 「发布」不占栈位，是动作。
  int _stackIndex = 0;
  late final StreamSubscription<AuthState> _authSubscription;

  /// 栈下标 → 底部导航槽位。
  static const List<int> _navSlots = <int>[0, 1, 3, 4];

  @override
  void initState() {
    super.initState();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      _,
    ) {
      if (mounted) setState(() {});
    });
    UploadQueue.finishedTick.addListener(_onUploadFinished);
  }

  @override
  void dispose() {
    UploadQueue.finishedTick.removeListener(_onUploadFinished);
    _authSubscription.cancel();
    super.dispose();
  }

  /// 后台上传 / 审核完成后刷一次信息流，不用用户手动下拉。
  void _onUploadFinished() {
    feedRefreshTick.value++;
    activityRefreshTick.value++;
  }

  Future<void> _openPublish() async {
    if (Supabase.instance.client.auth.currentSession == null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (!mounted) return;
      if (Supabase.instance.client.auth.currentSession == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('登录后才能发布')));
        return;
      }
    }
    if (!mounted) return;
    // 在「?圈」发布就必须知道发到哪个圈，没入圈时先提示。
    final circle = homeCircleTabActive.value
        ? activeCircleForPublish.value
        : null;
    if (homeCircleTabActive.value && circle == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('先入圈才能发布圈内帖子')));
      return;
    }
    final published = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PublishHubPage(
          defaultActivity: homeActivityTabActive.value,
          circle: circle,
        ),
      ),
    );
    if (published == true) {
      feedRefreshTick.value++;
      activityRefreshTick.value++;
    }
  }

  void _onSelect(int slot) {
    if (slot == 2) {
      _openPublish();
      return;
    }
    final next = _navSlots.indexOf(slot);
    if (next < 0 || next == _stackIndex) return;
    revealChrome();
    setState(() => _stackIndex = next);
    // 通知页有 keepAlive，不会重新 initState，这里补一次角标刷新。
    if (slot == 3) unawaited(refreshNotificationUnread());
  }

  @override
  Widget build(BuildContext context) {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final pages = <Widget>[
      const HomePage(),
      const MessagePlaceholderPage(),
      NotificationsPage(key: ValueKey('notif-${userId ?? 'guest'}')),
      ProfilePage(key: ValueKey('me-${userId ?? 'guest'}'), userId: userId),
    ];

    return Scaffold(
      // 底部导航浮在内容之上，收起时不会留下白色占位。
      extendBody: true,
      body: IndexedStack(index: _stackIndex, children: pages),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _UploadBanner(),
          ImmersiveHide(
            hideOffset: const Offset(0, 96),
            child: ValueListenableBuilder<int>(
              valueListenable: notificationUnreadCount,
              builder: (context, unread, _) => SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.xs),
                  child: AppBottomNav(
                    selected: _navSlots[_stackIndex],
                    onSelect: _onSelect,
                    unread: unread,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 后台媒体上传进度条。发布页已经退出，这里负责让用户知道还没传完。
class _UploadBanner extends StatelessWidget {
  const _UploadBanner();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ValueListenableBuilder<int>(
      valueListenable: UploadQueue.pending,
      builder: (context, count, _) {
        if (count <= 0) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          color: colors.soft,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.sm,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpace.sm),
              ValueListenableBuilder<String?>(
                valueListenable: UploadQueue.statusText,
                builder: (context, status, _) => Text(
                  status ?? '还有 $count 个媒体在上传，请不要关闭页面',
                  style: AppText.caption.copyWith(color: colors.muted),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
