import 'package:flutter/material.dart';

import '../../theme/app_spacing.dart';
import 'board_pin_carousel.dart';
import 'site_banner_bar.dart';

/// 板块顶部内容区：公告横幅 + 置顶大图。
///
/// 合成一个组件而不是让每个板块各拼一遍，是因为三处（sk社区、圈子、约约约）
/// 的排版必须完全一致；同时它的整体高度为 0 时列表索引不需要特殊处理。
class BoardTopSection extends StatefulWidget {
  const BoardTopSection({
    super.key,
    required this.section,
    required this.onOpenPin,
    this.showBanner = true,
  });

  /// 板块 key，见 [BoardSection]。
  final String section;

  final void Function(String entityId) onOpenPin;

  /// 公告只在首页板块出现，其余场景可以关掉。
  final bool showBanner;

  @override
  State<BoardTopSection> createState() => BoardTopSectionState();
}

class BoardTopSectionState extends State<BoardTopSection> {
  final GlobalKey<SiteBannerBarState> _bannerKey =
      GlobalKey<SiteBannerBarState>();
  final GlobalKey<BoardPinCarouselState> _pinKey =
      GlobalKey<BoardPinCarouselState>();

  /// 下拉刷新时把横幅和置顶一起换新。
  Future<void> refresh() async {
    await Future.wait<void>([
      if (_bannerKey.currentState != null)
        _bannerKey.currentState!.refresh(),
      if (_pinKey.currentState != null) _pinKey.currentState!.refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showBanner) SiteBannerBar(key: _bannerKey),
        BoardPinCarousel(
          key: _pinKey,
          section: widget.section,
          onOpen: widget.onOpenPin,
        ),
        if (!widget.showBanner) const SizedBox(height: AppSpace.xs),
      ],
    );
  }
}
