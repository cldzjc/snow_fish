import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../models/media_model.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/media_url.dart';
import 'app_icons.dart';

/// 当前正在自动播放的视频（全局只允许一个）。
///
/// 帖子卡片是列表项，来回滚动会同时存在多个实例；用一个全局标记保证
/// 同一时刻只有一条视频在播，和 X 的行为一致。
final ValueNotifier<String?> activeFeedVideo = ValueNotifier<String?>(null);

/// 是否应该自动播放：只有当这条内容本身就是一条视频时。
///
/// 多图混排的卡片不自动播，避免一屏里同时初始化好几个播放器。
bool shouldAutoplay(List<MediaModel> media) =>
    media.length == 1 && media.first.mediaType == 'video';

/// 静音自动播放的视频预览，点击进入全屏播放页。
class AutoplayVideoPreview extends StatefulWidget {
  const AutoplayVideoPreview({
    super.key,
    required this.media,
    required this.onOpen,
    required this.fit,
  });

  final MediaModel media;
  final VoidCallback onOpen;
  final BoxFit fit;

  @override
  State<AutoplayVideoPreview> createState() => _AutoplayVideoPreviewState();
}

class _AutoplayVideoPreviewState extends State<AutoplayVideoPreview> {
  VideoPlayerController? _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    activeFeedVideo.addListener(_onActiveChanged);
    _init();
  }

  Future<void> _init() async {
    // 同一时刻只保留一路播放器：已经有别的视频在播时先只显示封面，
    // 等它让出位置再初始化，避免一屏里同时拉起好几个 video 元素。
    if (activeFeedVideo.value != null) return;
    activeFeedVideo.value = widget.media.url;

    final controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.media.url),
    );
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setVolume(0);
      await controller.setLooping(true);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _ready = true);
      if (activeFeedVideo.value == widget.media.url) {
        await controller.play();
      }
    } catch (_) {
      // 解码失败时保持封面图，用户点开可以看到详细的错误提示。
      if (mounted) setState(() => _ready = false);
    }
  }

  void _onActiveChanged() {
    final controller = _controller;
    if (controller == null) {
      if (activeFeedVideo.value == null) _init();
      return;
    }
    if (!_ready) return;
    final isActive = activeFeedVideo.value == widget.media.url;
    if (isActive && !controller.value.isPlaying) {
      controller.play();
    } else if (!isActive && controller.value.isPlaying) {
      controller.pause();
    }
  }

  @override
  void dispose() {
    activeFeedVideo.removeListener(_onActiveChanged);
    if (activeFeedVideo.value == widget.media.url) {
      activeFeedVideo.value = null;
    }
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final playing = _ready && (controller?.value.isPlaying ?? false);

    return GestureDetector(
      onTap: () {
        // 进入全屏前先暂停，避免两路同时出声。
        activeFeedVideo.value = null;
        widget.onOpen();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 封面用 OSS 截帧，播放器就绪后覆盖在上面，切换不会闪黑。
          CachedNetworkImage(
            imageUrl: videoPoster(widget.media.url),
            fit: widget.fit,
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
          if (!playing)
            Center(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  AppIcons.play,
                  color: Colors.white,
                  size: 26,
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
                                  media: item,
                                  fit: BoxFit.cover,
                                  onOpen: () => onOpenVideo(item),
                                )
                              : _Preview(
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

class _Preview extends StatelessWidget {
  const _Preview({required this.item, required this.displayWidth});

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
    final thumbUrl = previewUrl == null || previewUrl.isEmpty
        ? null
        : mediaThumb(
            previewUrl,
            width: (displayWidth * 2).round().clamp(320, 1600),
            crop: false,
          );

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
