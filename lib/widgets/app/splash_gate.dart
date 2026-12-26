import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lottie/lottie.dart';

import '../../services/startup_prefetch.dart';
import '../../theme/app_colors.dart';

/// 开屏动画。
///
/// 素材放在 `assets/brand/splash.json`（Lottie）。文件不存在时静默跳过，
/// 不阻塞首帧，也不会留下空白遮罩。
///
/// 动画播放的同时会预取首屏数据（首页 / 圈 / 约约约 / 作者头像），
/// 动画结束时内容基本已经就位。
///
/// 网页端的静态开屏（`web/index.html` 内联 SVG，由 tool/export_splash_svg.mjs 生成）就是这份
/// 动画的第 0 帧：[loadComposition] 在 `runApp` 之前解析好传进来，第一帧
/// 就直接画动画本身，和静态开屏无缝衔接，不会先闪一下首页。
class SplashGate extends StatefulWidget {
  const SplashGate({
    super.key,
    required this.child,
    this.composition,
    this.prefetch,
  });

  final Widget child;

  /// 预先解析好的开屏动画；为空时首帧之后再自己加载（没有素材就不显示开屏）。
  final LottieComposition? composition;

  /// 开屏期间的首屏预取，默认 [StartupPrefetch.start]；测试里可替换成空实现。
  final Future<void> Function()? prefetch;

  static const String assetPath = 'assets/brand/splash.json';

  /// 预加载并解析开屏动画。素材不存在或解析失败时返回 null。
  static Future<LottieComposition?> loadComposition() async {
    try {
      final data = await rootBundle.load(assetPath);
      return await LottieComposition.fromByteData(data);
    } catch (_) {
      return null;
    }
  }

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  static const Duration _minDuration = Duration(milliseconds: 1600);

  /// 预取最多拖住开屏这么久，网慢也不会一直卡在白屏上。
  static const Duration _prefetchBudget = Duration(seconds: 4);

  LottieComposition? _composition;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    // 已预加载好时首帧就带着开屏（和网页静态开屏是同一帧），不能等 setState。
    final composition = widget.composition;
    if (composition != null) {
      _composition = composition;
      _visible = true;
    }
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final startPrefetch = widget.prefetch ?? StartupPrefetch.start;
      final prefetch = startPrefetch()
          .timeout(_prefetchBudget, onTimeout: () {})
          // 预取出任何问题都只是少预热一点数据，不能把开屏流程弄挂。
          .catchError((Object _) {});
      if (_composition == null) {
        final composition = await SplashGate.loadComposition();
        if (composition == null) {
          // 还没有放素材，直接进入应用；预取继续在后台跑。
          await prefetch;
          return;
        }
        if (!mounted) return;
        setState(() {
          _composition = composition;
          _visible = true;
        });
      }
      await Future.wait<void>([
        Future<void>.delayed(_minDuration),
        prefetch,
      ]);
      if (!mounted) return;
      setState(() => _visible = false);
      // 动画播完后再释放资源。
      await Future<void>.delayed(const Duration(milliseconds: 320));
      if (!mounted) return;
      setState(() => _composition = null);
    } catch (error) {
      debugPrint('开屏准备失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final composition = _composition;
    if (composition == null) return widget.child;
    final colors = context.colors;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_visible,
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: const Duration(milliseconds: 300),
              child: ColoredBox(
                color: colors.paper,
                child: Center(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = (constraints.maxWidth * 0.68).clamp(
                        0.0,
                        420.0,
                      );
                      return SizedBox(
                        width: size,
                        height: size,
                        child: Lottie(
                          composition: composition,
                          repeat: false,
                          fit: BoxFit.contain,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
