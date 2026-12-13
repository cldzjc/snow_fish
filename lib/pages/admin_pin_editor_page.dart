import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../media_service.dart';
import '../models/base_entity.dart';
import '../models/media_model.dart';
import '../services/board_pin_service.dart';
import '../services/circle_repository.dart';
import '../services/entity_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../utils/media_url.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_field.dart';
import '../widgets/app/app_icons.dart';

/// 发布 / 编辑一条板块置顶帖。
///
/// 它写进的是同一张 entities 表、同一套 media 上传、同一个详情页，
/// 只是额外打了 `pin_section` 标记，所以这里不需要另建一套内容存储。
class AdminPinEditorPage extends StatefulWidget {
  const AdminPinEditorPage({
    super.key,
    required this.section,
    this.existing,
    this.existingEntities = const <BaseEntity>[],
  });

  /// 归属板块，见 [BoardSection]。
  final String section;

  /// 编辑时传入原帖；新建时为 null。
  final BaseEntity? existing;

  final List<BaseEntity> existingEntities;

  @override
  State<AdminPinEditorPage> createState() => _AdminPinEditorPageState();
}

class _AdminPinEditorPageState extends State<AdminPinEditorPage> {
  final EntityService _entityService = EntityService();
  final MediaService _mediaService = MediaService();

  final TextEditingController _title = TextEditingController();
  final TextEditingController _content = TextEditingController();

  /// 已选的封面本地文件；新建或换图时才有。
  Uint8List? _pickedCoverBytes;

  /// 现有封面（编辑时来自数据库）。
  MediaModel? _existingCover;

  bool _saving = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final post = widget.existing;
    if (post != null) {
      _title.text = post.title == '动态' ? '' : post.title;
      _content.text = post.content ?? '';
      for (final media in post.media) {
        if (media.mediaType == 'image') {
          _existingCover = media;
          break;
        }
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  String? get _titleError =>
      _title.text.trim().isEmpty ? '请填写标题' : null;

  String? get _contentError =>
      _content.text.trim().isEmpty ? '请填写正文' : null;

  bool get _hasCover => _pickedCoverBytes != null || _existingCover != null;

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickCover() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty || !mounted) return;
    final picked = result.files.first;
    final bytes = await _readBytes(picked);
    if (bytes == null || !mounted) return;
    setState(() => _pickedCoverBytes = bytes);
  }

  /// Web 下拿不到 path，只能靠 withData 带的 bytes；移动端回退读文件。
  static Future<Uint8List?> _readBytes(PlatformFile file) async {
    if (file.bytes != null) return file.bytes;
    final path = file.path;
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    setState(() => _submitted = true);
    if (_titleError != null) {
      _toast(_titleError!);
      return;
    }
    if (_contentError != null) {
      _toast(_contentError!);
      return;
    }
    if (!_hasCover) {
      _toast('置顶帖必须有封面图');
      return;
    }

    setState(() => _saving = true);
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _saving = false);
      _toast('登录状态失效，请重新登录');
      return;
    }

    BaseEntity? saved;
    try {
      final section = widget.section;
      final circleId = BoardSection.isCircle(section)
          ? BoardSection.circleIdOf(section)
          : null;

      final existing = widget.existing;
      if (existing == null) {
        saved = await _entityService.createEntity(
          entityType: 'post',
          title: _title.text.trim(),
          content: _content.text.trim(),
          circleId: circleId,
          // 管理员发的内容不需要再过一遍 AI 审核：
          // 置顶帖本身就是运营决策，卡在「待审」对管理员毫无意义。
          moderationStatus: 'visible',
        );
      } else {
        saved = await _entityService.updateEntity(
          entityId: existing.id,
          title: _title.text.trim(),
          content: _content.text.trim(),
        );
      }

      // 换封面：先删旧的，再传新的，避免一条置顶帖带两张图。
      final pickedBytes = _pickedCoverBytes;
      if (pickedBytes != null) {
        final oldCover = _existingCover;
        if (oldCover != null) {
          try {
            await _mediaService.deleteMedia(oldCover.id);
          } catch (error) {
            // 旧文件删不掉不影响新封面上传，OSS 上留个孤儿文件而已。
            debugPrint('删除旧封面失败: $error');
          }
        }
        await _mediaService.uploadMediaFile(
          file: PlatformFile(
            name: 'pin-${saved.id}.jpg',
            size: pickedBytes.length,
            bytes: pickedBytes,
          ),
          userId: userId,
          entityId: saved.id,
          maxWidth: 1600,
          quality: 86,
        );
      }

      await BoardPinService.setPinned(
        entityId: saved.id,
        pinned: true,
        section: section,
        // 新置顶排在最后，管理员可以再手动上移。
        order: existing == null ? 99 : (existing.extraData['pin_order'] as int? ?? 0),
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      // 帖子已经建好但置顶失败时，别把帖子一起删掉——
      // 它是一条合法内容，管理员可以稍后重试置顶。
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(friendlyError(e, fallback: '保存失败'));
      debugPrint('保存置顶帖失败: $e (entity=${saved?.id})');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final boardLabel = BoardSection.label(
      widget.section,
      circleName: CircleRepository.instance
          .byId(BoardSection.circleIdOf(widget.section))
          ?.label,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? '发布置顶帖' : '编辑置顶帖'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          AppSpace.lg,
          AppSpace.xl,
          AppSpace.huge,
        ),
        children: [
          Text(
            '展示在「$boardLabel」顶部',
            style: AppText.caption.copyWith(color: colors.muted),
          ),
          const SizedBox(height: AppSpace.lg),
          _buildCoverPicker(colors),
          if (_submitted && !_hasCover) ...[
            const SizedBox(height: 6),
            Text(
              '置顶帖必须有封面图',
              style: AppText.caption.copyWith(color: colors.danger),
            ),
          ],
          const SizedBox(height: AppSpace.lg),
          AppTextField(
            controller: _title,
            label: '标题',
            hint: '例如：skneo 社区公约',
            maxLength: 40,
            errorText: _submitted ? _titleError : null,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpace.md),
          AppTextField(
            controller: _content,
            label: '正文',
            hint: '写清楚规则、时间或说明',
            minLines: 6,
            maxLines: 16,
            errorText: _submitted ? _contentError : null,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpace.xxl),
          AppButton(
            label: '保存并置顶',
            expand: true,
            loading: _saving,
            onPressed: _saving ? null : _save,
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            '保存后会立刻出现在对应板块顶部；取消置顶不会删除这条帖子。',
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildCoverPicker(AppColors colors) {
    final pickedBytes = _pickedCoverBytes;
    final existingUrl = _existingCover?.url;
    final hasImage = pickedBytes != null || (existingUrl?.isNotEmpty ?? false);
    return GestureDetector(
      onTap: _pickCover,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (pickedBytes != null)
                Image.memory(pickedBytes, fit: BoxFit.cover)
              else if (hasImage)
                Image.network(
                  mediaThumb(existingUrl, width: 900, height: 506, crop: false),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      ColoredBox(color: colors.soft),
                )
              else
                ColoredBox(
                  color: colors.soft,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.image, size: 26, color: colors.muted),
                        const SizedBox(height: AppSpace.sm),
                        Text(
                          '上传封面图（16:9 效果最好）',
                          style: AppText.caption.copyWith(color: colors.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                right: AppSpace.sm,
                bottom: AppSpace.sm,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    hasImage ? '更换封面' : '选择图片',
                    style: AppText.caption.copyWith(color: Colors.white),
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
