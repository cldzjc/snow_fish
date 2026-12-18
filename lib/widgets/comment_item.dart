import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/comment_model.dart';
import '../services/comment_service.dart';
import '../services/moderation_service.dart';
import '../services/my_profile_store.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/time_utils.dart';
import 'app/app_avatar.dart';
import 'app/app_dialog.dart';
import 'app/app_field.dart';
import 'app/app_icons.dart';
import 'app/app_sheet.dart';
import '../utils/error_text.dart';

/// 单条评论。回复以一层缩进展示。
class CommentItem extends StatefulWidget {
  const CommentItem({
    super.key,
    required this.comment,
    this.isReply = false,
    this.onReplyPressed,
    this.onDeleted,
    this.onChanged,
    this.onAuthorTap,
    this.onReportPressed,
    this.highlighted = false,
    this.highlightReplyId,
  });

  final CommentModel comment;
  final bool isReply;
  final VoidCallback? onReplyPressed;
  final ValueChanged<CommentModel>? onDeleted;
  final VoidCallback? onChanged;
  final ValueChanged<String>? onAuthorTap;
  final VoidCallback? onReportPressed;

  /// 从消息中心点进来时，被定位的那条会短暂高亮，避免用户找不到。
  final bool highlighted;

  /// 目标是这条评论下的某条回复时，把它透传给子级做高亮。
  final String? highlightReplyId;

  @override
  State<CommentItem> createState() => _CommentItemState();
}

class _CommentItemState extends State<CommentItem> {
  final CommentService _commentService = CommentService();

  late bool _liked = widget.comment.userLiked;
  late int _likeCount = widget.comment.likeCount;
  bool _busy = false;

  bool get _isOwn =>
      widget.comment.userId == Supabase.instance.client.auth.currentUser?.id;

  Future<void> _toggleLike() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _liked = !_liked;
      _likeCount = _liked
          ? _likeCount + 1
          : (_likeCount > 0 ? _likeCount - 1 : 0);
    });
    try {
      final result = await _commentService.toggleCommentLike(
        commentId: widget.comment.id,
      );
      if (!mounted) return;
      setState(() {
        _liked = result;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liked = !_liked;
        _likeCount = _liked
            ? _likeCount + 1
            : (_likeCount > 0 ? _likeCount - 1 : 0);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '点赞失败'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openMenu() async {
    await showAppSheet<void>(
      context,
      title: '评论操作',
      builder: (sheetContext) => Column(
        children: [
          if (_isOwn)
            _MenuRow(
              label: '编辑',
              onTap: () {
                Navigator.pop(sheetContext);
                _edit();
              },
            ),
          if (_isOwn)
            _MenuRow(
              label: '删除',
              danger: true,
              onTap: () {
                Navigator.pop(sheetContext);
                _delete();
              },
            ),
          _MenuRow(
            label: '举报',
            onTap: () {
              Navigator.pop(sheetContext);
              widget.onReportPressed?.call();
            },
          ),
          if (MyProfileStore.isAdmin && !_isOwn) ...[
            _MenuRow(
              label: '管理员：删除评论',
              danger: true,
              onTap: () {
                Navigator.pop(sheetContext);
                _adminDelete();
              },
            ),
            _MenuRow(
              label: '管理员：封禁作者',
              danger: true,
              onTap: () {
                Navigator.pop(sheetContext);
                _adminSuspendAuthor();
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _adminDelete() async {
    final noteController = TextEditingController();
    final confirmed = await showAppConfirm(
      context,
      title: '删除这条评论？',
      message: '删除后不可恢复，回复和点赞会一并移除，并会通知作者。',
      confirmLabel: '删除并通知',
      destructive: true,
      child: AppTextField(
        controller: noteController,
        label: '处理依据',
        hint: '会通知作者，例如：含违规内容',
        maxLength: 200,
      ),
    );
    final note = noteController.text.trim();
    noteController.dispose();
    if (confirmed != true || !mounted) return;
    try {
      await _commentService.adminDeleteComment(
        commentId: widget.comment.id,
        note: note.isEmpty ? null : note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('评论已删除并通知作者')));
      widget.onDeleted?.call(widget.comment);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '删除失败'))),
      );
    }
  }

  Future<void> _adminSuspendAuthor() async {
    final authorName = widget.comment.authorNickname?.trim() ?? '';
    final name = authorName.isEmpty ? '这位雪友' : authorName;
    final noteController = TextEditingController();
    final confirmed = await showAppConfirm(
      context,
      title: '封禁 $name？',
      message: '封禁后 TA 的全部内容和评论会立即隐藏，并会通知本人。',
      confirmLabel: '封禁作者',
      destructive: true,
      child: AppTextField(
        controller: noteController,
        label: '处理依据',
        hint: '会通知被处理的人',
        maxLength: 200,
      ),
    );
    final note = noteController.text.trim();
    noteController.dispose();
    if (confirmed != true || !mounted) return;
    try {
      await ModerationService().suspendUser(
        userId: widget.comment.userId,
        reason: note.isEmpty ? '违反社区规范' : note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已封禁 $name，内容已隐藏')));
      widget.onChanged?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '封禁失败'))),
      );
    }
  }

  Future<void> _edit() async {
    final controller = TextEditingController(text: widget.comment.content);
    final result = await showAppSheet<String>(
      context,
      title: '编辑评论',
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: controller,
            minLines: 3,
            maxLines: 6,
            autofocus: true,
            style: AppText.body.copyWith(color: sheetContext.colors.ink),
            decoration: const InputDecoration(hintText: '写下你的想法…'),
          ),
          const SizedBox(height: AppSpace.xl),
          FilledButton(
            onPressed: () =>
                Navigator.pop(sheetContext, controller.text.trim()),
            child: const Text('保存修改'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.isEmpty) return;
    try {
      await _commentService.updateComment(
        commentId: widget.comment.id,
        content: result,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('评论已更新')));
      widget.onChanged?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '编辑失败'))),
      );
    }
  }

  Future<void> _delete() async {
    final confirmed = await showAppConfirm(
      context,
      title: '删除评论',
      message: '删除后不可恢复，确定继续吗？',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    try {
      await _commentService.deleteComment(commentId: widget.comment.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('评论已删除')));
      widget.onDeleted?.call(widget.comment);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '删除失败'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: EdgeInsets.fromLTRB(
        widget.isReply ? AppSpace.xxl + AppSpace.lg : AppSpace.lg,
        AppSpace.lg,
        AppSpace.sm,
        AppSpace.md,
      ),
      decoration: BoxDecoration(
        // 不能用 color + decoration 同时给（Container 会断言失败），统一放装饰里。
        color: widget.highlighted ? colors.soft : Colors.transparent,
        border: Border(
          bottom: BorderSide(
            color: widget.isReply ? Colors.transparent : colors.line,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                button: true,
                label: '查看评论作者',
                child: GestureDetector(
                  onTap: () => widget.onAuthorTap?.call(widget.comment.userId),
                  child: AppAvatar(
                    url: widget.comment.authorAvatar,
                    size: AppSize.avatarSmall,
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            onTap: () =>
                                widget.onAuthorTap?.call(widget.comment.userId),
                            child: Text(
                              widget.comment.authorNickname
                                          ?.trim()
                                          .isNotEmpty ==
                                      true
                                  ? widget.comment.authorNickname!
                                  : '雪友',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.bodySmall.copyWith(
                                color: colors.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(
                          TimeUtils.formatRelativeTime(
                            widget.comment.createdAt,
                          ),
                          style: AppText.caption.copyWith(color: colors.muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      widget.comment.content,
                      style: AppText.body.copyWith(color: colors.ink),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Row(
                      children: [
                        _SmallAction(
                          icon: _liked ? AppIcons.heartFilled : AppIcons.heart,
                          semanticsLabel: _liked ? '取消点赞' : '点赞',
                          count: _likeCount > 0 ? '$_likeCount' : null,
                          active: _liked,
                          onTap: _toggleLike,
                        ),
                        const SizedBox(width: AppSpace.md),
                        _SmallAction(
                          icon: AppIcons.comment,
                          semanticsLabel: '回复',
                          onTap: widget.onReplyPressed ?? () {},
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Semantics(
                button: true,
                label: '评论操作菜单',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: _openMenu,
                  child: SizedBox(
                    width: AppSize.tap,
                    height: AppSize.tap,
                    child: Icon(AppIcons.more, size: 18, color: colors.muted),
                  ),
                ),
              ),
            ],
          ),
          if (widget.comment.replies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                left: AppSize.avatarSmall + AppSpace.sm,
                top: AppSpace.sm,
              ),
              child: Column(
                children: [
                  for (final reply in widget.comment.replies)
                    CommentItem(
                      key: ValueKey(reply.id),
                      comment: reply,
                      isReply: true,
                      highlighted: reply.id == widget.highlightReplyId,
                      onReplyPressed: widget.onReplyPressed,
                      onDeleted: widget.onDeleted,
                      onChanged: widget.onChanged,
                      onAuthorTap: widget.onAuthorTap,
                      onReportPressed: widget.onReportPressed,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SmallAction extends StatelessWidget {
  const _SmallAction({
    required this.icon,
    required this.semanticsLabel,
    required this.onTap,
    this.count,
    this.active = false,
  });

  final IconData icon;
  final String semanticsLabel;
  final String? count;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = active ? colors.danger : colors.muted;
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: AppSpace.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              if (count != null) ...[
                const SizedBox(width: 3),
                Text(count!, style: AppText.caption.copyWith(color: color)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 52,
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.line)),
        ),
        child: Text(
          label,
          style: AppText.body.copyWith(
            color: danger ? colors.danger : colors.ink,
          ),
        ),
      ),
    );
  }
}
