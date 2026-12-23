import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';

import '../../models/media_model.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/media_url.dart';
import '../../utils/video_element_tap.dart';
import 'app_icons.dart';

/// 当前正在自动播放的视频实例（全局只允许一个）。
///
/// 存的是实例身份而不是 url：同一个视频可能同时挂在信息流和详情页里，
/// 按 url 判断会把两个实例都当成 active。
final ValueNotifier<Object?> activeFeedVideo = ValueNotifier<Object?>(null);

/// 每个视频实例上报的可见比例。滚动时统一选「露出最多」的那一个播放，
/// 这样两个视频同时在屏幕里也不会互相抢着播。
final Map<Object, double> _videoVisibility = <Object, double>{};

void _recomputeActiveVideo() {
  Object? best;
  var bestRatio = 0.0;
  _videoVisibility.forEach((owner, ratio) {
    // 被其他页面盖住的视频不参与竞争，否则详情页的视频抢不到播放权。
    if (owner is _AutoplayVideoPreviewState && !owner._isRouteCurrent) return;
    if (ratio > bestRatio) {
      bestRatio = ratio;
      best = owner;
    }
  });
  final chosen = bestRatio >= 0.5 ? best : null;
  if (!identical(activeFeedVideo.value, chosen)) {
    activeFeedVideo.value = chosen;
  }
}

void _reportVisibility(Object owner, double ratio) {
  if (ratio <= 0.05) {
    if (_videoVisibility.remove(owner) == null) return;
  } else {
    _videoVisibility[owner] = ratio;
  }
  _recomputeActiveVideo();
}

/// 挂载中的自动播放预览：url -> 实例。
///
/// Flutter Web 的 `<video>` 是盖在画布上的 HTML 元素，会吃掉点击，所以由
/// index.html 里的脚本把原生点击转发给 Dart，再按 url 找到这里对应的实例。
final Map<String, Set<_AutoplayVideoPreviewState>> _videoTapTargets =
    <String, Set<_AutoplayVideoPreviewState>>{};
bool _videoTapBridgeReady = false;

String _baseVideoUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  return uri.replace(query: '', fragment: '').toString();
}

void _ensureVideoTapBridge() {
  if (_videoTapBridgeReady) return;
  _videoTapBridgeReady = true;
  registerVideoElementTapHandler(_handleNativeVideoTap);
}

void _registerVideoTapTarget(String url, _AutoplayVideoPreviewState state) {
  _videoTapTargets.putIfAbsent(url, () => <_AutoplayVideoPreviewState>{}).add(
    state,
  );
}

void _unregisterVideoTapTarget(String url, _AutoplayVideoPreviewState state) {
  final targets = _videoTapTargets[url];
  if (targets == null) return;
  targets.remove(state);
  if (targets.isEmpty) _videoTapTargets.remove(url);
}

bool _handleNativeVideoTap(String url) {
  Set<_AutoplayVideoPreviewState>? targets = _videoTapTargets[url];
  if (targets == null) {
    final base = _baseVideoUrl(url);
    for (final entry in _videoTapTargets.entries) {
      if (_baseVideoUrl(entry.key) == base) {
        targets = entry.value;
        break;
      }
    }
  }
  if (targets == null) return false;
  for (final target in targets.toList()) {
    if (!target.mounted || !target._isRouteCurrent) continue;
    target._open();
    return true;
  }
  return false;
}

/// 是否应该自动播放：只有当这条内容本身就是一条视频时。
///
/// 多图混排的卡片不自动播，避免一屏里同时初始化好几个播放器。
bool shouldAutoplay(List<MediaModel> media) =>
    media.length == 1 && media.first.mediaType == 'video';

/// 超过这个体积不在信息流里自动播。
///
/// 视频不做转码（OSS 只支持截帧、不支持 convert），所以原文件多大就是多大。
/// 实测一条 73MB / 2 分 15 秒 / 1440p 的片子，在信息流里自动播基本一直在缓冲，
/// 观感比不播更差。这类视频只显示封面，点开再播。
const int _autoplayMaxBytes = 25 * 1024 * 1024;

Future<int?> _remoteSize(String url) async {
  try {
    final response = await http.head(Uri.parse(url)).timeout(
      const Duration(seconds: 6),
    );
    final raw = response.headers['content-length'];
    return raw == null ? null : int.tryParse(raw);
  } catch (_) {
    // 拿不到大小就不拦，按小视频处理。
    return null;
  }
}

/// 静音自动播放的视频预览，点击进入全屏播放页。
class AutoplayVideoPreview extends StatefulWidget {
  const AutoplayVideoPreview({
    super.key,
    required this.media,
    required this.onOpen,
    required this.fit,
    this.onAspectRatio,
  });

  final MediaModel media;
  final VoidCallback onOpen;
  final BoxFit fit;

  /// 播放器拿到真实尺寸后回调宽高比，卡片用来修正排版。
  final ValueChanged<double>? onAspectRatio;

  @override
  State<AutoplayVideoPreview> createState() => _AutoplayVideoPreviewState();
}

class _AutoplayVideoPreviewState extends State<AutoplayVideoPreview> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _playing = false;
  bool _initStarted = false;
  ScrollPosition? _scroll;
  ModalRoute<dynamic>? _route;

  bool get _active => identical(activeFeedVideo.value, this);

  bool get _isRouteCurrent => _route == null || _route!.isCurrent;

  @override
  void initState() {
    super.initState();
    activeFeedVideo.addListener(_onActiveChanged);
    _ensureVideoTapBridge();
    _registerVideoTapTarget(widget.media.url, this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisibility());
  }

  @override
  void didUpdateWidget(covariant AutoplayVideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.url == widget.media.url) return;
    // 列表刷新后同一个位置换成了另一条视频：必须丢掉旧播放器，
    // 否则卡片会继续播旧视频，直到整页刷新才换过来。
    _unregisterVideoTapTarget(oldWidget.media.url, this);
    _registerVideoTapTarget(widget.media.url, this);
    _reportVisibility(this, 0);
    _controller?.dispose();
    _controller = null;
    _ready = false;
    _playing = false;
    _initStarted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisibility());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _scroll) {
      _scroll?.removeListener(_updateVisibility);
      _scroll = position;
      _scroll?.addListener(_updateVisibility);
    }
  }

  /// 自己有多少比例在屏幕内。列表里同时存在多条视频时，用可见度决定谁播。
  double _visibleRatio() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return 0;
    final screenHeight = MediaQuery.of(context).size.height;
    final top = box.localToGlobal(Offset.zero).dy;
    final height = box.size.height;
    if (height <= 0) return 0;
    final visible =
        (top + height).clamp(0.0, screenHeight) - top.clamp(0.0, screenHeight);
    return (visible / height).clamp(0.0, 1.0);
  }

  void _updateVisibility() {
    if (!mounted) return;
    final ratio = _isRouteCurrent ? _visibleRatio() : 0.0;
    _reportVisibility(this, ratio);
    if (ratio >= 0.5 && !_initStarted) {
      _initStarted = true;
      _init();
    }
  }

  Future<void> _init() async {
    final mediaUrl = widget.media.url;
    // 太大的视频不自动播：下载一集要几十兆，滚动时会一直转圈。
    // 优先用上传时记在 media.metadata 里的体积，省掉一次网络请求。
    final size = widget.media.sizeBytes ?? await _remoteSize(mediaUrl);
    if (!mounted || widget.media.url != mediaUrl) return;
    if (size != null && size > _autoplayMaxBytes) {
      // 不参与自动播放竞争，让屏幕里其他可播的视频顶上。
      _reportVisibility(this, 0);
      return;
    }

    final controller = VideoPlayerController.networkUrl(Uri.parse(mediaUrl));
    _controller = controller;
    controller.addListener(_onControllerChanged);
    try {
      await controller.initialize();
      if (!mounted || widget.media.url != mediaUrl) {
        await controller.dispose();
        return;
      }
      final videoRatio = controller.value.aspectRatio;
      if (videoRatio > 0) widget.onAspectRatio?.call(videoRatio);
      await controller.setVolume(0);
      await controller.setLooping(true);
      if (!mounted || widget.media.url != mediaUrl) {
        await controller.dispose();
        return;
      }
      setState(() => _ready = true);
      if (_active) {
        try {
          await controller.play();
        } catch (_) {
          // 浏览器拦截了自动播放：保留暂停画面和播放按钮，点开全屏播放即可。
        }
      }
    } catch (_) {
      // 解码失败时保持封面图，用户点开可以看到详细的错误提示。
      _reportVisibility(this, 0);
      if (mounted) setState(() => _ready = false);
    }
  }

  void _onActiveChanged() {
    final controller = _controller;
    if (controller == null || !_ready) return;
    if (_active && !controller.value.isPlaying) {
      controller.play().catchError((_) {});
    } else if (!_active && controller.value.isPlaying) {
      controller.pause().catchError((_) {});
    }
  }

  /// 播放器状态变化（开始/暂停播放）时同步中间的播放按钮和静音角标。
  void _onControllerChanged() {
    final playing = _ready && (_controller?.value.isPlaying ?? false);
    if (playing == _playing) return;
    _playing = playing;
    if (mounted) setState(() {});
  }

  DateTime? _lastOpenAt;

  void _open() {
    // Flutter 的点击和原生 video 的点击可能同时到达，防抖避免连开两级页面。
    final now = DateTime.now();
    final last = _lastOpenAt;
    if (last != null && now.difference(last) < const Duration(milliseconds: 700)) {
      return;
    }
    _lastOpenAt = now;
    // 进入全屏前先暂停，避免两路同时出声。
    activeFeedVideo.value = null;
    widget.onOpen();
  }

  @override
  void dispose() {
    activeFeedVideo.removeListener(_onActiveChanged);
    _scroll?.removeListener(_updateVisibility);
    _unregisterVideoTapTarget(widget.media.url, this);
    _reportVisibility(this, 0);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final playing = _ready && _playing;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _open,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 封面用 OSS 截帧，播放器就绪后覆盖在上面，切换不会闪黑。
          CachedNetworkImage(
            imageUrl: videoPoster(widget.media.url),
            fit: widget.fit,
            memCacheWidth: (MediaQuery.sizeOf(context).width *
                    MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(320, 1440),
            fadeInDuration: const Duration(milliseconds: 150),
            placeholder: (_, __) =>
                ColoredBox(color: context.colors.soft),
            errorWidget: (_, __, ___) =>
                ColoredBox(color: context.colors.soft),
          ),
          if (_ready && controller != null)
            FittedBox(
              fit: BoxFit.contain,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: VideoPlayer(controller),
              ),
            ),
          // 播放按钮常驻右下角：静音自动播时也留一个进有声全屏的入口，不挡画面主体。
          Positioned(
            right: AppSpace.sm,
            bottom: AppSpace.sm,
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                shape: BoxShape.circle,
              ),
              child: const Padding(
                // 播放三角形视觉重心偏左，右移一点看起来才居中。
                padding: EdgeInsets.only(left: 2),
                child: Icon(
                  AppIcons.play,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
          ),
          // 自动播放是静音的，给个角标说明，符合常见做法。
          if (playing)
            Positioned(
              left: AppSpace.sm,
              bottom: AppSpace.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.volume_off_rounded,
                      color: Colors.white,
                      size: 13,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '静音播放',
                      style: AppText.caption.copyWith(
                        color: Colors.white,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 帖子 / 活动的媒体区：横向滑动，视频显示缩略图与播放角标。
class MediaStrip extends StatelessWidget {
  const MediaStrip({
    super.key,
    required this.media,
    required this.onOpenImage,
    required this.onOpenVideo,
    this.height = 240,
    this.itemWidthFactor = 0.92,
  });

  final List<MediaModel> media;
  final void Function(List<String> urls, int index) onOpenImage;
  final void Function(MediaModel media) onOpenVideo;
  final double height;
  final double itemWidthFactor;

  @override
  Widget build(BuildContext context) {
    if (media.isEmpty) return const SizedBox.shrink();
    final imageUrls = media
        .where((item) => item.mediaType != 'video')
        .map((item) => item.url)
        .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        // 单条视频：按真实比例排版（类似 Threads）——
        // 竖屏视频给一张限高的竖卡片靠左摆放，不再塞进固定高度的横向框里。
        if (media.length == 1 && media.first.mediaType == 'video') {
          final screenHeight = MediaQuery.sizeOf(context).height;
          final maxHeight = (screenHeight * 0.62).clamp(240.0, 560.0);
          return Align(
            alignment: Alignment.centerLeft,
            child: _AdaptiveVideoCard(
              key: ValueKey<String>(media.first.url),
              media: media.first,
              maxWidth: constraints.maxWidth,
              maxHeight: maxHeight,
              onOpen: () => onOpenVideo(media.first),
            ),
          );
        }
        // 单张图片：按真实宽高比完整展示（Threads 的做法），不裁切。
        if (media.length == 1 && media.first.mediaType != 'video') {
          final screenHeight = MediaQuery.sizeOf(context).height;
          final maxHeight = (screenHeight * 0.68).clamp(240.0, 620.0);
          return _AdaptiveImageCard(
            key: ValueKey<String>(media.first.url),
            item: media.first,
            maxWidth: constraints.maxWidth,
            maxHeight: maxHeight,
            onOpen: () => onOpenImage(imageUrls, 0),
          );
        }
        final multiple = media.length > 1;
        final itemWidth = multiple
            ? constraints.maxWidth * itemWidthFactor
            : constraints.maxWidth;

        return SizedBox(
          height: height,
          child: Stack(
            children: [
              ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: media.length,
                separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
                itemBuilder: (context, index) {
                  final item = media[index];
                  final isVideo = item.mediaType == 'video';
                  final autoplay = isVideo && shouldAutoplay(media);
                  return Semantics(
                    button: true,
                    label: isVideo ? '播放视频' : '查看第 ${index + 1} 张图片',
                    child: GestureDetector(
                      onTap: () {
                        if (isVideo) {
                          onOpenVideo(item);
                        } else {
                          final innerIndex = imageUrls.indexOf(item.url);
                          onOpenImage(
                            imageUrls,
                            innerIndex < 0 ? 0 : innerIndex,
                          );
                        }
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                        child: SizedBox(
                          width: itemWidth,
                          child: autoplay
                              ? AutoplayVideoPreview(
                                  key: ValueKey<String>(item.url),
                                  media: item,
                                  fit: BoxFit.cover,
                                  onOpen: () => onOpenVideo(item),
                                )
                              : _Preview(
                                  key: ValueKey<String>(item.url),
                                  item: item,
                                  displayWidth: itemWidth,
                                ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (multiple && media.every((item) => item.mediaType != 'video'))
                Positioned(
                  right: AppSpace.md,
                  bottom: AppSpace.md,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.sm,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Text(
                      '${media.length} 图',
                      style: AppText.caption.copyWith(color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 单条视频的自适应卡片：按真实宽高比决定大小，超过最大高度就限高、靠左。
class _AdaptiveVideoCard extends StatefulWidget {
  const _AdaptiveVideoCard({
    super.key,
    required this.media,
    required this.maxWidth,
    required this.maxHeight,
    required this.onOpen,
  });

  final MediaModel media;
  final double maxWidth;
  final double maxHeight;
  final VoidCallback onOpen;

  @override
  State<_AdaptiveVideoCard> createState() => _AdaptiveVideoCardState();
}

class _AdaptiveVideoCardState extends State<_AdaptiveVideoCard> {
  static const double _fallbackRatio = 16 / 9;
  double? _ratio;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _ratio = widget.media.aspectRatio;
    if (_ratio == null) _probePoster();
  }

  @override
  void didUpdateWidget(covariant _AdaptiveVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.url != widget.media.url) {
      _stopProbe();
      _ratio = widget.media.aspectRatio;
      if (_ratio == null) _probePoster();
    }
  }

  @override
  void dispose() {
    _stopProbe();
    super.dispose();
  }

  /// 没有存宽高的老视频：用 OSS 截帧封面的尺寸反推比例（封面是整帧等比缩放）。
  void _probePoster() {
    final poster = videoPoster(widget.media.url);
    if (poster.isEmpty) return;
    final stream = CachedNetworkImageProvider(
      poster,
    ).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        final width = info.image.width;
        final height = info.image.height;
        if (!mounted || width <= 0 || height <= 0) return;
        _stopProbe();
        _useVideoRatio(width / height);
      },
      onError: (_, __) => _stopProbe(),
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _stopProbe() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _useVideoRatio(double ratio) {
    if (!mounted || ratio <= 0) return;
    if (_ratio != null && (_ratio! - ratio).abs() < 0.01) return;
    setState(() => _ratio = ratio);
  }

  @override
  Widget build(BuildContext context) {
    final ratio = _ratio ?? _fallbackRatio;
    var width = widget.maxWidth;
    var height = width / ratio;
    if (height > widget.maxHeight) {
      height = widget.maxHeight;
      width = height * ratio;
    }
    return Semantics(
      button: true,
      label: '播放视频',
      child: GestureDetector(
        onTap: widget.onOpen,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: SizedBox(
            width: width,
            height: height,
            child: AutoplayVideoPreview(
              media: widget.media,
              fit: BoxFit.cover,
              onAspectRatio: _useVideoRatio,
              onOpen: widget.onOpen,
            ),
          ),
        ),
      ),
    );
  }
}

/// 单张图片的自适应卡片（参考 Threads）：按真实宽高比完整展示，不裁切；
/// 竖图最高按 9:16 限高，整体居中。
class _AdaptiveImageCard extends StatefulWidget {
  const _AdaptiveImageCard({
    super.key,
    required this.item,
    required this.maxWidth,
    required this.maxHeight,
    required this.onOpen,
  });

  final MediaModel item;
  final double maxWidth;
  final double maxHeight;
  final VoidCallback onOpen;

  @override
  State<_AdaptiveImageCard> createState() => _AdaptiveImageCardState();
}

class _AdaptiveImageCardState extends State<_AdaptiveImageCard> {
  /// 超长竖图的宽高比下限（9:16）：再长的截图就按这个比例裁切展示。
  static const double _minRatio = 9 / 16;

  /// 老数据没存宽高、图片还没解码出来时的兜底比例。
  static const double _fallbackRatio = 4 / 3;

  double? _ratio;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _ratio = _clampRatio(widget.item.aspectRatio);
    if (_ratio == null) _probeSize();
  }

  @override
  void didUpdateWidget(covariant _AdaptiveImageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.url != widget.item.url) {
      _stopProbe();
      _ratio = _clampRatio(widget.item.aspectRatio);
      if (_ratio == null) _probeSize();
    }
  }

  @override
  void dispose() {
    _stopProbe();
    super.dispose();
  }

  static double? _clampRatio(double? value) {
    if (value == null || value <= 0) return null;
    return value < _minRatio ? _minRatio : value;
  }

  String get _thumbUrl => mediaThumb(
    widget.item.url.trim(),
    width: (widget.maxWidth * 2).round().clamp(320, 1600),
    crop: false,
  );

  /// 没存宽高的老图片：加载一次缩略图，用真实像素尺寸反推宽高比。
  void _probeSize() {
    final url = _thumbUrl;
    if (url.isEmpty) return;
    final stream = CachedNetworkImageProvider(
      url,
    ).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        final width = info.image.width;
        final height = info.image.height;
        if (!mounted || width <= 0 || height <= 0) return;
        _stopProbe();
        _useRatio(width / height);
      },
      onError: (_, __) => _stopProbe(),
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _stopProbe() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _useRatio(double ratio) {
    final next = _clampRatio(ratio);
    if (!mounted || next == null) return;
    if (_ratio != null && (_ratio! - next).abs() < 0.01) return;
    setState(() => _ratio = next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ratio = _ratio ?? _fallbackRatio;
    var width = widget.maxWidth;
    var height = width / ratio;
    if (height > widget.maxHeight) {
      height = widget.maxHeight;
      width = height * ratio;
    }
    final decodeWidth =
        (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(
          160,
          1600,
        );
    return Align(
      alignment: Alignment.center,
      child: Semantics(
        button: true,
        label: '查看图片',
        child: GestureDetector(
          onTap: widget.onOpen,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: SizedBox(
              width: width,
              height: height,
              child: CachedNetworkImage(
                imageUrl: _thumbUrl,
                fit: BoxFit.cover,
                memCacheWidth: decodeWidth,
                fadeInDuration: const Duration(milliseconds: 150),
                placeholder: (_, __) => ColoredBox(color: colors.soft),
                errorWidget: (_, __, ___) => ColoredBox(
                  color: colors.soft,
                  child: Center(
                    child: Icon(AppIcons.image, color: colors.muted, size: 24),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    super.key,
    required this.item,
    required this.displayWidth,
  });

  final MediaModel item;
  final double displayWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isVideo = item.mediaType == 'video';
    final previewUrl = isVideo
        ? ((item.thumbnailUrl?.trim().isNotEmpty ?? false)
              ? item.thumbnailUrl!.trim()
              : null)
        : item.url.trim();
    // 卡片里只是预览，用 OSS 缩略图即可；点开看的才是原图。
    final thumbWidth = (displayWidth * 2).round().clamp(320, 1600);
    final thumbUrl = previewUrl == null || previewUrl.isEmpty
        ? null
        : mediaThumb(previewUrl, width: thumbWidth, crop: false);
    // 按实际显示像素解码，避免把 1600px 的缩略图按原尺寸放进内存缓存。
    final decodeWidth =
        (displayWidth * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(160, 1600);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (thumbUrl == null)
          Container(
            color: colors.soft,
            alignment: Alignment.center,
            child: Icon(AppIcons.video, color: colors.muted, size: 26),
          )
        else
          CachedNetworkImage(
            imageUrl: thumbUrl,
            fit: BoxFit.cover,
            memCacheWidth: decodeWidth,
            fadeInDuration: const Duration(milliseconds: 150),
            placeholder: (_, __) => Container(color: colors.soft),
            errorWidget: (_, __, ___) => Container(
              color: colors.soft,
              alignment: Alignment.center,
              child: Icon(AppIcons.image, color: colors.muted, size: 24),
            ),
          ),
        if (isVideo)
          Center(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                shape: BoxShape.circle,
              ),
              child: const Icon(AppIcons.play, color: Colors.white, size: 26),
            ),
          ),
      ],
    );
  }
}
