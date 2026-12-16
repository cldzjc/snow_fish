import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

/// 打开裁剪界面，返回裁好的 JPEG 字节。
///
/// 传字节而不是文件路径：Web 上根本没有可读的本地文件（FilePicker 只给 blob URL），
/// 原来用 `File(path).readAsBytes()` 在浏览器里会直接抛 UnsupportedError。
///
/// 交互按主流社媒（Instagram / X）的做法：
///   * 中间是固定比例的取景框，框外压暗；
///   * 单指拖动 / 鼠标拖动平移，双指或滚轮缩放；
///   * 图片始终盖满取景框，不会拖出白边；
///   * 取景框里看到的就是最后裁出来的。
Future<Uint8List?> cropImageWithUi(
  BuildContext context,
  Uint8List bytes, {
  double aspectRatio = 16 / 9,
  String title = '裁剪背景图',
}) async {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  return Navigator.push<Uint8List?>(
    context,
    MaterialPageRoute(
      builder: (_) => _CustomCropperPage(
        bytes: bytes,
        image: decoded,
        aspectRatio: aspectRatio,
        title: title,
      ),
    ),
  );
}

class _CustomCropperPage extends StatefulWidget {
  const _CustomCropperPage({
    required this.bytes,
    required this.image,
    required this.aspectRatio,
    required this.title,
  });

  final Uint8List bytes;
  final img.Image image;
  final double aspectRatio;
  final String title;

  @override
  State<_CustomCropperPage> createState() => _CustomCropperPageState();
}

class _CustomCropperPageState extends State<_CustomCropperPage> {
  static const double _maxScale = 4;

  /// 显示区域里的取景框（屏幕坐标）。
  Rect _frameRect = Rect.zero;

  /// 取景框尺寸。
  Size _frameSize = Size.zero;

  /// scale = 1 时的图片显示尺寸（已经按「盖满取景框」算好）。
  Size _baseSize = Size.zero;

  /// 当前缩放倍数，1 = 刚好盖满取景框。
  double _scale = 1;

  /// 图片左上角相对取景框左上角的偏移，永远是 ≤ 0 的（图片比框大）。
  Offset _offset = Offset.zero;

  double _startScale = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  bool _cropping = false;

  Size get _displaySize => Size(
    _baseSize.width * _scale,
    _baseSize.height * _scale,
  );

  Offset _clampOffset(Offset value, double scale) {
    final w = _baseSize.width * scale;
    final h = _baseSize.height * scale;
    final minX = _frameSize.width - w;
    final minY = _frameSize.height - h;
    return Offset(
      value.dx.clamp(math.min(minX, 0), 0.0),
      value.dy.clamp(math.min(minY, 0), 0.0),
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startScale = _scale;
    _startOffset = _offset;
    _startFocal = details.localFocalPoint - _frameRect.topLeft;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final newScale = (_startScale * details.scale).clamp(1.0, _maxScale);
    final focal = details.localFocalPoint - _frameRect.topLeft;
    // 保持手指/鼠标下面的那个像素不动。
    final anchor = (_startFocal - _startOffset) / _startScale;
    final raw = focal - anchor * newScale;
    setState(() {
      _scale = newScale;
      _offset = _clampOffset(raw, newScale);
    });
  }

  void _zoomAt(Offset focalLocal, double deltaY) {
    final newScale = (_scale * (deltaY > 0 ? 0.92 : 1.08)).clamp(
      1.0,
      _maxScale,
    );
    if (newScale == _scale) return;
    final anchor = (focalLocal - _offset) / _scale;
    final raw = focalLocal - anchor * newScale;
    setState(() {
      _scale = newScale;
      _offset = _clampOffset(raw, newScale);
    });
  }

  Future<void> _confirm() async {
    if (_cropping) return;
    setState(() => _cropping = true);
    try {
      final cropped = _cropToBytes();
      if (!mounted) return;
      Navigator.pop(context, cropped);
    } finally {
      if (mounted) setState(() => _cropping = false);
    }
  }

  Uint8List? _cropToBytes() {
    final region = computeCropRegion(
      imageSize: Size(
        widget.image.width.toDouble(),
        widget.image.height.toDouble(),
      ),
      frameSize: _frameSize,
      baseSize: _baseSize,
      scale: _scale,
      offset: _offset,
    );
    if (region == null) return null;

    var cropped = img.copyCrop(
      widget.image,
      x: region.x,
      y: region.y,
      width: region.width,
      height: region.height,
    );
    // 输出不必比屏幕上用到的更大；后续上传还会再压一次。
    const maxOutWidth = 1600;
    if (cropped.width > maxOutWidth) {
      cropped = img.copyResize(cropped, width: maxOutWidth);
    }
    return Uint8List.fromList(img.encodeJpg(cropped, quality: 90));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _layoutFor(constraints.biggest);
                  final display = _displaySize;
                  final imageLeft = _frameRect.left + _offset.dx;
                  final imageTop = _frameRect.top + _offset.dy;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: _onScaleStart,
                    onScaleUpdate: _onScaleUpdate,
                    child: Listener(
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent) {
                          _zoomAt(
                            event.localPosition - _frameRect.topLeft,
                            event.scrollDelta.dy,
                          );
                        }
                      },
                      child: Stack(
                        children: [
                          Positioned(
                            left: imageLeft,
                            top: imageTop,
                            width: display.width,
                            height: display.height,
                            child: Image.memory(
                              widget.bytes,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                            ),
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _CropOverlayPainter(
                                  cropRect: _frameRect,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 12,
                            child: IgnorePointer(
                              child: Text(
                                '拖动调整位置 · 双指或滚轮缩放',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 根据可用区域算取景框和初始位置。只在尺寸变化时重置，避免每次重建都弹回原位。
  void _layoutFor(Size area) {
    const padding = 16.0;
    var cropWidth = math.max(1.0, area.width - padding * 2);
    var cropHeight = cropWidth / widget.aspectRatio;
    final maxHeight = math.max(1.0, area.height - padding * 2);
    if (cropHeight > maxHeight) {
      cropHeight = maxHeight;
      cropWidth = cropHeight * widget.aspectRatio;
    }
    final frameSize = Size(cropWidth, cropHeight);
    _frameRect = Rect.fromCenter(
      center: Offset(area.width / 2, area.height / 2),
      width: cropWidth,
      height: cropHeight,
    );
    if (_frameSize == frameSize) return;

    _frameSize = frameSize;
    _baseSize = _coverSize(
      frameSize: frameSize,
      imageWidth: widget.image.width.toDouble(),
      imageHeight: widget.image.height.toDouble(),
    );
    _scale = 1;
    // 初始居中：图片比框大，所以偏移是负的。
    _offset = Offset(
      (frameSize.width - _baseSize.width) / 2,
      (frameSize.height - _baseSize.height) / 2,
    );
  }

  Widget _buildTopBar() {
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          IconButton(
            tooltip: '取消',
            icon: const Icon(Icons.close_rounded, color: Colors.white),
            onPressed: () => Navigator.pop(context, null),
          ),
          Expanded(
            child: Text(
              widget.title,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(
              onPressed: _cropping ? null : _confirm,
              style: TextButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                minimumSize: const Size(0, 34),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              child: const Text('完成'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 取景框里的裁切结果对应的原图像素区域。
class CropRegion {
  const CropRegion({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int x;
  final int y;
  final int width;
  final int height;
}

/// 把界面上「图片相对取景框的位置」换算成原图里的像素区域。
///
/// 抽出来是为了能单测：这里的换算错一个符号，裁出来的内容就整个偏掉。
CropRegion? computeCropRegion({
  required Size imageSize,
  required Size frameSize,
  required Size baseSize,
  required double scale,
  required Offset offset,
}) {
  final displayWidth = baseSize.width * scale;
  final displayHeight = baseSize.height * scale;
  if (displayWidth <= 0 ||
      displayHeight <= 0 ||
      frameSize.width <= 0 ||
      frameSize.height <= 0) {
    return null;
  }

  final scaleX = imageSize.width / displayWidth;
  final scaleY = imageSize.height / displayHeight;

  var x = (-offset.dx * scaleX).round();
  var y = (-offset.dy * scaleY).round();
  var width = (frameSize.width * scaleX).round();
  var height = (frameSize.height * scaleY).round();

  final maxX = imageSize.width.round() - 1;
  final maxY = imageSize.height.round() - 1;
  x = x.clamp(0, maxX);
  y = y.clamp(0, maxY);
  width = width.clamp(1, imageSize.width.round() - x);
  height = height.clamp(1, imageSize.height.round() - y);

  return CropRegion(x: x, y: y, width: width, height: height);
}

/// 让图片刚好盖满取景框时，图片应该显示多大（cover）。
Size _coverSize({
  required Size frameSize,
  required double imageWidth,
  required double imageHeight,
}) {
  final imageAspect = imageWidth / imageHeight;
  final frameAspect = frameSize.width / frameSize.height;
  if (imageAspect >= frameAspect) {
    return Size(frameSize.height * imageAspect, frameSize.height);
  }
  return Size(frameSize.width, frameSize.width / imageAspect);
}

/// 取景框外的压暗遮罩 + 白边 + 三分线。
class _CropOverlayPainter extends CustomPainter {
  _CropOverlayPainter({required this.cropRect});

  final Rect cropRect;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final full = Offset.zero & size;
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(full)
      ..addRect(cropRect);
    canvas.drawPath(path, mask);

    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 0.5;
    for (var i = 1; i < 3; i++) {
      final dx = cropRect.left + cropRect.width * i / 3;
      canvas.drawLine(
        Offset(dx, cropRect.top),
        Offset(dx, cropRect.bottom),
        gridPaint,
      );
      final dy = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(
        Offset(cropRect.left, dy),
        Offset(cropRect.right, dy),
        gridPaint,
      );
    }

    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(cropRect, border);
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.cropRect != cropRect;
  }
}
