import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// iOS 风格确认框：标题 + 说明居中，底部一条分隔线把两个操作分开。
///
/// 全站统一走这里，避免各处自己写 AlertDialog 导致字号、按钮样式不一致。
Future<bool?> showAppConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String cancelLabel = '取消',
  String confirmLabel = '确定',
  bool destructive = false,
  Widget? child,
}) {
  return _showAppDialogBase<bool>(
    context,
    title: title,
    message: message,
    content: child,
    footer: Builder(
      builder: (dialogContext) {
        final colors = dialogContext.colors;
        return IntrinsicHeight(
          child: Row(
            children: [
              Expanded(
                child: _DialogAction(
                  label: cancelLabel,
                  onTap: () => Navigator.of(dialogContext).pop(false),
                ),
              ),
              Container(width: 0.5, color: colors.line),
              Expanded(
                child: _DialogAction(
                  label: confirmLabel,
                  emphasised: true,
                  danger: destructive,
                  onTap: () => Navigator.of(dialogContext).pop(true),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// iOS 风格信息框：标题 + 任意内容 + 一个「知道了」按钮。
///
/// [child] 只在需要放置富内容（列表、输入框等）时传；纯文字用 [message] 即可。
Future<void> showAppInfo(
  BuildContext context, {
  required String title,
  String? message,
  Widget? child,
  String dismissLabel = '知道了',
}) {
  return _showAppDialogBase<void>(
    context,
    title: title,
    message: message,
    content: child,
    footer: Builder(
      builder: (dialogContext) => IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              child: _DialogAction(
                label: dismissLabel,
                emphasised: true,
                onTap: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<T?> _showAppDialogBase<T>(
  BuildContext context, {
  required String title,
  required Widget footer,
  String? message,
  Widget? content,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (dialogContext) {
      final colors = dialogContext.colors;
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.xxl,
          vertical: AppSpace.xxl,
        ),
        backgroundColor: colors.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.xl,
                  AppSpace.xl,
                  AppSpace.lg,
                ),
                child: Column(
                  children: [
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: AppText.title.copyWith(
                        color: colors.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (message != null && message.trim().isNotEmpty) ...[
                      const SizedBox(height: AppSpace.sm),
                      Text(
                        message.trim(),
                        textAlign: TextAlign.center,
                        style: AppText.bodySmall.copyWith(
                          color: colors.muted,
                          height: 1.5,
                        ),
                      ),
                    ],
                    if (content != null) ...[
                      const SizedBox(height: AppSpace.md),
                      content,
                    ],
                  ],
                ),
              ),
              Divider(height: 0.5, thickness: 0.5, color: colors.line),
              footer,
            ],
          ),
        ),
      );
    },
  );
}
class _DialogAction extends StatelessWidget {
  const _DialogAction({
    required this.label,
    required this.onTap,
    this.emphasised = false,
    this.danger = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool emphasised;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = danger
        ? colors.danger
        : (emphasised ? colors.ink : colors.muted);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            child: Text(
              label,
              style: AppText.body.copyWith(
                color: color,
                fontWeight: emphasised ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
