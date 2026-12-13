import 'package:flutter/material.dart';

import '../../models/notification_group.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/media_url.dart';
import '../../utils/time_utils.dart';
import 'app_avatar.dart';
import 'app_icons.dart';

/// 一条消息。版式参考 Threads 的消息列表：
/// 左头像（官方/系统用图标）、中间「谁 + 做了什么 + 摘要」、右时间与未读点。
class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.item,
    required this.unread,
    required this.onTap,
    this.onOpenActor,
    this.actions,
  });

  final NotificationGroup item;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback? onOpenActor;

  /// 活动申请 / 风控告警这类需要就地操作的消息。
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final badge = notificationBadgeFor(item.type);
    final preview = _preview();

    return Semantics(
      button: true,
      label: unread ? '未读消息' : '已读消息',
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            // 未读用极淡的底色，比整行加粗更克制。
            color: unread ? colors.soft.withValues(alpha: 0.55) : null,
            border: Border(bottom: BorderSide(color: colors.line)),
          ),
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.md,
            AppSpace.lg,
            AppSpace.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: onOpenActor,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: _buildAvatar(colors, badge),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      headlineSpan(item, colors),
                      style: AppText.bodySmall.copyWith(
                        color: colors.ink,
                        height: 1.45,
                      ),
                    ),
                    if (preview != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: colors.muted),
                      ),
                    ],
                    if (!item.targetAlive) ...[
                      const SizedBox(height: 3),
                      Text(
                        '内容已被删除或隐藏',
                        style: AppText.caption.copyWith(color: colors.danger),
                      ),
                    ],
                    if (actions != null) ...[
                      const SizedBox(height: AppSpace.xs),
                      actions!,
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    TimeUtils.formatRelativeTime(item.createdAt),
                    style: AppText.caption.copyWith(color: colors.muted),
                  ),
                  if (unread) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: colors.danger,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvatar(AppColors colors, NotificationBadge badge) {
    if (badge.icon == null) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          AppAvatar(url: avatarThumb(item.latestActorAvatar, 40), size: 40),
          if (item.isComment || item.isReply)
            Positioned(
              right: -2,
              bottom: -2,
              child: _MiniBadge(icon: AppIcons.comment, colors: colors),
            ),
          if (item.isCommentLike)
            Positioned(
              right: -2,
              bottom: -2,
              child: _MiniBadge(icon: AppIcons.heartFilled, colors: colors),
            ),
        ],
      );
    }
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: badge.official ? colors.ink : colors.soft,
        shape: BoxShape.circle,
      ),
      child: badge.official
          ? Text(
              'sk',
              style: AppText.caption.copyWith(
                color: colors.paper,
                fontWeight: FontWeight.w700,
              ),
            )
          : Icon(badge.icon, size: 18, color: colors.muted),
    );
  }

  String? _preview() {
    if (item.commentPreview != null) return item.commentPreview;
    if (item.entityTitle != null) return item.entityTitle;
    final body = item.body;
    if (body != null && body != notificationActionText(item)) return body;
    return null;
  }
}

/// 「谁 + 做了什么」那一行。
///
/// 聚合时是「A、B 等 18 人赞了你的帖子」，不聚合时是「A 赞了你的帖子」。
/// 官方/系统消息没有触发者，只显示标题。
TextSpan headlineSpan(NotificationGroup item, AppColors colors) {
  final strong = TextStyle(fontWeight: FontWeight.w600, color: colors.ink);
  final normal = TextStyle(color: colors.ink);
  final action = notificationActionText(item);
  final showsActor = notificationBadgeFor(item.type).icon == null;

  if (!showsActor) {
    return TextSpan(children: <TextSpan>[TextSpan(text: action, style: normal)]);
  }

  if (item.aggregated) {
    final names = item.actors.map((actor) => actor.nickname).toList();
    final head = names.isEmpty
        ? '有人'
        : names.length >= 2
        ? '${names[0]}、${names[1]}'
        : names.first;
    final rest = item.actorCount - (names.length > 2 ? 2 : names.length);
    final suffix = rest > 0 ? ' 等 ${item.actorCount} 人' : '';
    return TextSpan(
      children: <TextSpan>[
        TextSpan(text: head, style: strong),
        TextSpan(text: suffix, style: normal),
        TextSpan(text: action, style: normal),
      ],
    );
  }

  final name = item.latestActorName;
  return TextSpan(
    children: <TextSpan>[
      if (name != null) ...[
        TextSpan(text: name, style: strong),
        const TextSpan(text: ' '),
      ],
      TextSpan(text: action, style: normal),
    ],
  );
}

String notificationActionText(NotificationGroup item) {
  return switch (item.type) {
    'like' => '赞了你的帖子',
    'comment_like' => '赞了你的评论',
    'comment' => '评论了你的帖子',
    'reply' => '回复了你的评论',
    'activity_request' => '想参加你的活动',
    'activity_accepted' => '同意了你的报名',
    'content_moderated' => item.title ?? '内容审核结果',
    'report_resolved' => item.title ?? '举报处理结果',
    _ => item.title ?? item.body ?? '有新消息',
  };
}

class NotificationBadge {
  const NotificationBadge({this.icon, this.official = false});

  /// 为 null 表示用触发者头像。
  final IconData? icon;

  /// 官方消息用品牌色块。
  final bool official;
}

NotificationBadge notificationBadgeFor(String type) {
  if (type.startsWith('official_')) {
    return const NotificationBadge(official: true);
  }
  return switch (type) {
    'like' ||
    'comment_like' ||
    'comment' ||
    'reply' ||
    'activity_request' ||
    'activity_accepted' => const NotificationBadge(),
    'risk_alert' => const NotificationBadge(icon: AppIcons.alert),
    'content_moderated' => const NotificationBadge(icon: AppIcons.shield),
    'report_resolved' => const NotificationBadge(icon: AppIcons.flag),
    _ => const NotificationBadge(icon: AppIcons.info),
  };
}

/// 头像右下角的小图标，用来区分「评论 / 点赞」这类动作用。
class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.colors});

  final IconData icon;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 17,
      height: 17,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.paper,
        shape: BoxShape.circle,
        border: Border.all(color: colors.line),
      ),
      child: Icon(icon, size: 10, color: colors.muted),
    );
  }
}
