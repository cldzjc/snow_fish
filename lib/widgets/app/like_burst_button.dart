import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import 'app_icons.dart';

/// X 风格的点赞按钮：点下去时红心「炸开」——心形弹一下、周围散出一圈红点。
///
/// 只在这一处做动效，列表里几十个按钮同时存在也不会有性能压力：
/// 粒子用 CustomPainter 画，动画只在点赞瞬间跑 560ms。
class LikeBurstButton extends StatefulWidget {
  const LikeBurstButton({
    super.key,
    required this.liked,
    required this.onTap,
    this.count,
    this.iconSize = 19,
  });

  final bool liked;
  final int? count;
  final VoidCallback onTap;
  final double iconSize;

  @override
  State<LikeBurstButton> createState() => _LikeBurstButtonState();
}

class _LikeBurstButtonState extends State<LikeBurstButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );

  @override
  void didUpdateWidget(covariant LikeBurstButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只在「从没赞到已赞」时放动画，取消点赞不应该炸。
    if (widget.liked && !oldWidget.liked) {
      _controller.forward(from: 0);
    } else if (!widget.liked && oldWidget.liked) {
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTap() {
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = widget.liked ? colors.danger : colors.muted;
    final size = widget.iconSize;

    return Semantics(
      button: true,
      label: widget.liked ? '取消点赞' : '点赞',
      child: InkResponse(
        radius: 22,
        onTap: _handleTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: size + 14,
                height: size + 14,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    final t = _controller.value;
                    // 心形：先放大到 1.32 再回弹到 1.0。
                    final pop = t == 0
                        ? 1.0
                        : 1 +
                              (t < 0.28
                                      ? _easeOut(t / 0.28) * 0.32
                                      : 0.32 *
                                            (1 -
                                                _easeOut((t - 0.28) / 0.72)));
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        if (t > 0 && t < 1)
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _BurstPainter(
                                progress: t,
                                color: colors.danger,
                              ),
                            ),
                          ),
                        Transform.scale(
                          scale: pop,
                          child: Icon(
                            widget.liked
                                ? AppIcons.heartFilled
                                : AppIcons.heart,
                            size: size,
                            color: color,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if ((widget.count ?? 0) > 0) ...[
                const SizedBox(width: 2),
                Text(
                  '${widget.count}',
                  style: AppText.bodySmall.copyWith(color: color),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static double _easeOut(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return 1 - math.pow(1 - clamped, 3).toDouble();
  }
}

/// 心形外面那一圈散开的红点和光环。
class _BurstPainter extends CustomPainter {
  _BurstPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  static const int _dotCount = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2 - 1;

    // 光环：0~0.5 之间扩张并淡出。
    if (progress < 0.55) {
      final ringT = progress / 0.55;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * (1 - ringT) + 0.5
        ..color = color.withValues(alpha: (1 - ringT) * 0.55);
      canvas.drawCircle(center, 5 + maxRadius * 0.85 * _easeOut(ringT), paint);
    }

    // 小红点：向外扩散，越远越淡，同时缩到看不见。
    final dotPaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < _dotCount; i++) {
      final angle = (2 * math.pi / _dotCount) * i - math.pi / 2;
      final t = (progress * 1.35).clamp(0.0, 1.0);
      final distance = 4 + maxRadius * 0.95 * _easeOut(t);
      final offset = Offset(
        center.dx + math.cos(angle) * distance,
        center.dy + math.sin(angle) * distance,
      );
      final dotRadius = 2.1 * (1 - t) + 0.4;
      dotPaint.color = color.withValues(alpha: (1 - t) * 0.9);
      canvas.drawCircle(offset, dotRadius, dotPaint);
    }
  }

  static double _easeOut(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return 1 - math.pow(1 - clamped, 3).toDouble();
  }

  @override
  bool shouldRepaint(_BurstPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
