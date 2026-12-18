import 'package:flutter/material.dart';

import '../../services/banner_dismiss_store.dart';
import '../../services/site_banner_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'app_icons.dart';

/// 顶部公告横幅。
///
/// 行为约定：
///   * 没有生效公告时不占任何空间（[SizedBox.shrink]）。
///   * 叉掉后只在本地记住这条公告的 id，换新公告照常出现。
///   * 读公告失败不出错、不重试刷屏，静默什么都不显示。
///
/// 刷新时机：首次挂载 + 每次 [refresh] 被调用（首页下拉刷新）。
/// 不做轮询：公告是低频运营动作，没必要为了它每隔几秒打一次请求。
class SiteBannerBar extends StatefulWidget {
  const SiteBannerBar({super.key, this.loadBanner, this.section});

  /// 取数入口，默认走 [SiteBannerService]；测试时注入假数据。
  final Future<SiteBanner?> Function()? loadBanner;

  /// 当前所在板块（sk / circle / activity）。
  /// 公告只会展示在管理员勾选过的板块里。
  final String? section;

  @override
  State<SiteBannerBar> createState() => SiteBannerBarState();
}

class SiteBannerBarState extends State<SiteBannerBar> {
  SiteBanner? _banner;

  @override
  void initState() {
    super.initState();
    BannerDismissStore.dismissedTick.addListener(_onDismissedElsewhere);
    SiteBannerService.refreshTick.addListener(_onRefreshRequested);
    // 先拿内存缓存垫一下首帧，避免滚出屏幕再回来时横幅先消失再冒出来。
    if (widget.loadBanner == null) {
      final cached = SiteBannerService.cachedActive(section: widget.section);
      if (cached != null && !BannerDismissStore.isDismissedSync(cached.id)) {
        _banner = cached;
      }
    }
    refresh();
  }

  @override
  void dispose() {
    BannerDismissStore.dismissedTick.removeListener(_onDismissedElsewhere);
    SiteBannerService.refreshTick.removeListener(_onRefreshRequested);
    super.dispose();
  }

  void _onRefreshRequested() {
    if (mounted) refresh();
  }

  /// 别的板块把这条公告叉掉了：这里同步收起，避免切换 Tab 后又冒出来。
  Future<void> _onDismissedElsewhere() async {
    final banner = _banner;
    if (!mounted || banner == null) return;
    if (await BannerDismissStore.isDismissed(banner.id) && mounted) {
      setState(() => _banner = null);
    }
  }

  /// 重新读一次公告（首页下拉刷新时会调用）。
  Future<void> refresh() async {
    final loader =
        widget.loadBanner ??
        () => SiteBannerService.fetchActive(section: widget.section);
    final banner = await loader();
    if (!mounted) return;
    final section = widget.section;
    if (banner == null || (section != null && !banner.covers(section))) {
      setState(() => _banner = null);
      return;
    }
    final dismissed = await BannerDismissStore.isDismissed(banner.id);
    if (!mounted) return;
    setState(() => _banner = dismissed ? null : banner);
  }

  Future<void> _dismiss() async {
    final banner = _banner;
    setState(() => _banner = null);
    if (banner != null) await BannerDismissStore.dismiss(banner.id);
  }

  @override
  Widget build(BuildContext context) {
    final banner = _banner;
    if (banner == null) {
      // 首帧还没读到时不占位，读到后直接出现，避免先撑开再塌陷。
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.sm,
        AppSpace.lg,
        0,
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.sm,
        AppSpace.xs,
        AppSpace.sm,
      ),
      decoration: BoxDecoration(
        color: colors.soft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(AppIcons.info, size: 15, color: colors.muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              banner.content,
              style: AppText.bodySmall.copyWith(color: colors.ink),
            ),
          ),
          InkResponse(
            radius: 18,
            onTap: _dismiss,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(AppIcons.close, size: 15, color: colors.muted),
            ),
          ),
        ],
      ),
    );
  }
}
