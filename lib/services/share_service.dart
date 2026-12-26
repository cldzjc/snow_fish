import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../models/base_entity.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app/app_icons.dart';

/// 帖子分享：统一生成「标题 + 分享链接」两行文本。
///
/// 链接直接用 entity id，永久有效：
///   https://skneo.club/p/<entity_id>
class ShareService {
  const ShareService._();

  /// 站点根地址（分享链接用，不带结尾斜杠）。
  static const String siteOrigin = 'https://skneo.club';

  /// 短链长度：取 entity id 前 8 位十六进制。
  ///
  /// 8 位是 32 bit，当前体量下重复概率可以忽略；改短会明显提高撞车概率。
  static const int shortIdLength = 8;

  /// entity id → 短码（uuid 去掉横线后取前 8 位）。
  static String shortId(String entityId) {
    final compact = entityId.replaceAll('-', '');
    if (compact.length <= shortIdLength) return compact;
    return compact.substring(0, shortIdLength);
  }

  /// 帖子永久链接：https://skneo.club/<短码>
  ///
  /// 必须带 https:// —— 微信、QQ 等只把带协议的地址识别成可点击链接。
  static String postUrl(String entityId) => '$siteOrigin/${shortId(entityId)}';

  /// 分享文案：标题一行，链接一行。
  static String postText(BaseEntity entity) {
    final title = entity.title.trim();
    final url = postUrl(entity.id);
    return title.isEmpty ? url : '$title\n$url';
  }

  /// 分享入口。
  ///
  /// Web 上先弹我们自己的「标题 + 链接」面板：iOS 系统分享面板的预览只显示
  /// 标题（subject），看不到链接，让人以为短链丢了；这里把链接明明白白摆出来，
  /// 可一键复制，也可以再调起系统分享面板。原生端仍直接调起系统分享。
  ///
  /// 微信内置浏览器既不支持 Web Share API，剪贴板权限也常被限制，
  /// 所以面板里放的是可长按选中的文本。
  static Future<void> shareEntity(
    BuildContext context,
    BaseEntity entity, {
    Rect? origin,
  }) async {
    final text = postText(entity);
    if (kIsWeb) {
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _ShareCopySheet(
          text: text,
          onSystemShare: () => _systemShare(text, entity.title, origin),
        ),
      );
      return;
    }
    if (await _systemShare(text, entity.title, origin)) return;
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ShareCopySheet(text: text),
    );
  }

  static Future<bool> _systemShare(
    String text,
    String title,
    Rect? origin,
  ) async {
    try {
      final result = await SharePlus.instance.share(
        ShareParams(text: text, subject: title, sharePositionOrigin: origin),
      );
      return result.status != ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }
}

class _ShareCopySheet extends StatefulWidget {
  const _ShareCopySheet({required this.text, this.onSystemShare});

  final String text;
  final Future<bool> Function()? onSystemShare;

  @override
  State<_ShareCopySheet> createState() => _ShareCopySheetState();
}

class _ShareCopySheetState extends State<_ShareCopySheet> {
  bool _copied = false;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.text));
      if (mounted) setState(() => _copied = true);
    } catch (_) {
      // 复制失败时依赖长按选中文字。
    }
  }

  Future<void> _systemShare() async {
    final ok = await widget.onSystemShare?.call() ?? false;
    if (!mounted || ok) return;
    await _copy();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('当前浏览器不支持系统分享，已为你复制文案')));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.xl,
            AppSpace.xxl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '分享到微信 / 雪友',
                style: AppText.title.copyWith(color: colors.ink),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                '下面第一行是标题，第二行是帖子短链，复制后粘贴到群聊即可。',
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
              const SizedBox(height: AppSpace.lg),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpace.md),
                decoration: BoxDecoration(
                  color: colors.soft,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: SelectableText(
                  widget.text,
                  style: AppText.body.copyWith(color: colors.ink),
                ),
              ),
              const SizedBox(height: AppSpace.lg),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _copy,
                      child: Text(_copied ? '已复制' : '复制文案'),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: widget.onSystemShare != null
                        ? OutlinedButton(
                            onPressed: _systemShare,
                            child: const Text('系统分享'),
                          )
                        : OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('关闭'),
                          ),
                  ),
                ],
              ),
              if (widget.onSystemShare != null) ...[
                const SizedBox(height: AppSpace.sm),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                ),
              ],
              const SizedBox(height: AppSpace.md),
              Row(
                children: [
                  Icon(AppIcons.info, size: 14, color: colors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '按钮没反应时，长按上面的文字也可以选中复制。',
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
