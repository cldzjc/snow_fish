import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../services/board_pin_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/media_url.dart';
import '../../widgets/app/app_icons.dart';

/// 板块顶部的大图置顶展示区。
///
/// 参考《掌上英雄联盟》主页顶部 Banner：
///   * 一条置顶 = 一张 16:9 大图，标题压在图片右下角。
///   * 多条才出现左右滑动和分页点；只有一条时不显示任何切换控件。
///   * 不自动轮播 —— 首页是来刷内容的，不该被强行带着走。
///   * 没有置顶时整块消失，不留空白。
///
/// 它被放在列表内部（列表的第一个 item），所以会跟着内容一起滚走，
/// 不会长时间占用首屏。下拉刷新会重新拉一次置顶。
class BoardPinCarousel extends StatefulWidget {
  const BoardPinCarousel({
    super.key,
    required this.section,
    required this.onOpen,
    this.onLoaded,
    this.loadPins,
  });

  /// 板块 key，见 [BoardSection]。
  final String section;

  /// 点击卡片：交给调用方跳到帖子详情页，这里不直接依赖具体页面。
  final void Function(String entityId) onOpen;

  /// 首屏数据回来后通知调用方（用于让列表知道要不要留出这块高度）。
  final VoidCallback? onLoaded;

  /// 取数入口，默认走 [BoardPinService]；测试时注入假数据。
  final Future<List<BoardPin>> Function(String section)? loadPins;

  @override
  State<BoardPinCarousel> createState() => BoardPinCarouselState();
}

class BoardPinCarouselState extends State<BoardPinCarousel> {
  List<BoardPin> _pins = const <BoardPin>[];
  bool _loaded = false;
  int _index = 0;
  final PageController _controller = PageController();

  @override
  void initState() {
    super.initState();
    _applyCached();
    refresh();
  }

  @override
  void didUpdateWidget(covariant BoardPinCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) {
      _index = 0;
      _pins = const <BoardPin>[];
      _loaded = false;
      _applyCached();
      refresh();
    }
  }

  /// 从内存缓存里先拿一份，列表项被回收后滚回来时不会先消失再蹦出来。
  void _applyCached() {
    if (widget.loadPins != null) return;
    final cached = BoardPinService.cachedForSection(widget.section);
    if (cached != null) {
      _pins = cached;
      _loaded = true;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> refresh({bool force = false}) async {
    final loader =
        widget.loadPins ??
        (String section) =>
            BoardPinService.fetchForSection(section, force: force);
    final pins = await loader(widget.section);
    if (!mounted) return;
    final changed = pins.length != _pins.length;
    setState(() {
      _pins = pins;
      _loaded = true;
      if (_index >= pins.length) _index = 0;
    });
    if (changed) widget.onLoaded?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _pins.isEmpty) return const SizedBox.shrink();

    final multiple = _pins.length > 1;
    // 16:9 在不同宽度下都成立，所以按可用宽度算高度，不用 AspectRatio
    // 是为了让高度可预测，列表构建时不会因为测量而抖动。
    final width = MediaQuery.sizeOf(context).width;
    final maxWidth = width > AppSize.pageMax ? AppSize.pageMax : width;
    final cardHeight = (maxWidth - AppSpace.lg * 2) * 9 / 16;
    // 桌面端没有触摸屏，需要额外的左右箭头（Flutter 默认不允许鼠标拖拽）。
    final showArrows = multiple && width >= _desktopBreakpoint;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.md, bottom: AppSpace.sm),
          child: Column(
            children: [
              SizedBox(
                height: cardHeight,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: multiple
                          ? ScrollConfiguration(
                              // Web 默认 dragDevices 不含鼠标，不加这句桌面上拖不动。
                              behavior: ScrollConfiguration.of(context).copyWith(
                                dragDevices: const <PointerDeviceKind>{
                                  PointerDeviceKind.touch,
                                  PointerDeviceKind.mouse,
                                  PointerDeviceKind.stylus,
                                  PointerDeviceKind.trackpad,
                                },
                              ),
                              child: PageView.builder(
                                controller: _controller,
                                itemCount: _pins.length,
                                onPageChanged: (value) =>
                                    setState(() => _index = value),
                                itemBuilder: (context, i) =>
                                    _buildCard(_pins[i]),
                              ),
                            )
                          : _buildCard(_pins.first),
                    ),
                    if (showArrows) ...[
                      if (_index > 0)
                        Positioned(
                          left: AppSpace.lg + 4,
                          top: 0,
                          bottom: 0,
                          child: _ArrowButton(
                            icon: AppIcons.back,
                            onTap: () => _goTo(_index - 1),
                          ),
                        ),
                      if (_index < _pins.length - 1)
                        Positioned(
                          right: AppSpace.lg + 4,
                          top: 0,
                          bottom: 0,
                          child: _ArrowButton(
                            icon: AppIcons.chevron,
                            onTap: () => _goTo(_index + 1),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (multiple) ...[
                const SizedBox(height: AppSpace.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _pins.length; i++)
                      _Dot(active: i == _index),
                  ],
                ),
              ],
            ],
          ),
        ),
        // 置顶区和第一条帖子之间补一条分割线，和帖子之间的分隔一致。
        Divider(height: 1, thickness: 1, color: context.colors.line),
      ],
    );
  }

  static const double _desktopBreakpoint = 640;

  void _goTo(int index) {
    if (index < 0 || index >= _pins.length) return;
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildCard(BoardPin pin) {
    final colors = context.colors;
    final cover = pin.coverUrl;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      child: GestureDetector(
        onTap: () => widget.onOpen(pin.id),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover == null)
                _CoverPlaceholder(colors: colors)
              else
                CachedNetworkImage(
                  imageUrl: mediaThumb(
                    cover,
                    width: 900,
                    height: 506,
                    crop: false,
                  ),
                  fit: BoxFit.cover,
                  fadeInDuration: const Duration(milliseconds: 180),
                  // 图挂了不能白屏，画同款占位。
                  errorWidget: (context, url, error) =>
                      _CoverPlaceholder(colors: colors),
                  placeholder: (context, url) =>
                      ColoredBox(color: colors.soft),
                ),
              // 底部压暗，保证白底图上的白字也读得清。
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0x66000000),
                      Color(0xB3000000),
                    ],
                    stops: <double>[0, 0.45, 0.78, 1],
                  ),
                ),
              ),
              Positioned(
                left: AppSpace.lg,
                right: AppSpace.lg,
                bottom: AppSpace.md,
                child: Text(
                  pin.title.isEmpty ? '置顶内容' : pin.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: AppText.title.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    shadows: const <Shadow>[
                      Shadow(color: Color(0x66000000), blurRadius: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      margin: const EdgeInsets.symmetric(horizontal: 3),
      width: active ? 14 : 5,
      height: 5,
      decoration: BoxDecoration(
        // 未选中的点用中性灰而不是分割线色，否则在浅色底上几乎看不见。
        color: active ? colors.ink : colors.muted.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  const _ArrowButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.black38,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, size: 18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: colors.soft,
      child: Center(
        child: Icon(AppIcons.mountain, size: 28, color: colors.muted),
      ),
    );
  }
}
