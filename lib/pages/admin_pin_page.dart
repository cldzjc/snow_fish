import 'package:flutter/material.dart';

import '../services/board_pin_service.dart';
import '../services/circle_repository.dart';
import '../services/entity_service.dart';
import '../services/post_cache.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../utils/media_url.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import 'admin_pin_editor_page.dart';
import 'post_detail_page.dart';

/// 板块置顶管理（仅管理员）。
///
/// 只做「置顶」这一层：帖子本身还是普通帖子，取消置顶后原样留在信息流里。
/// 所以这里所有操作都是改 pinned_* / pin_section，从不删帖子。
class AdminPinPage extends StatefulWidget {
  const AdminPinPage({super.key, this.initialSection = BoardSection.sk});

  final String initialSection;

  @override
  State<AdminPinPage> createState() => _AdminPinPageState();
}

class _AdminPinPageState extends State<AdminPinPage> {
  late String _section = widget.initialSection;
  List<Map<String, dynamic>> _all = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final rows = await BoardPinService.listAll();
      if (!mounted) return;
      setState(() {
        _all = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _current {
    final items = _all
        .where((row) => row['pin_section']?.toString() == _section)
        .toList();
    items.sort(
      (a, b) => ((a['pin_order'] as num?)?.toInt() ?? 0).compareTo(
        (b['pin_order'] as num?)?.toInt() ?? 0,
      ),
    );
    return items;
  }

  /// 出现过的板块（含只有历史置顶的圈子），用于切换。
  List<String> get _sections {
    final set = <String>{BoardSection.sk, BoardSection.activity};
    for (final row in _all) {
      final section = row['pin_section']?.toString() ?? '';
      if (section.isNotEmpty) set.add(section);
    }
    final list = set.toList();
    list.sort((a, b) {
      int rank(String s) {
        if (s == BoardSection.sk) return 0;
        if (s == BoardSection.activity) return 1;
        return 2;
      }

      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
    return list;
  }

  String _sectionLabel(String section) => BoardSection.label(
    section,
    circleName: CircleRepository.instance
        .byId(BoardSection.circleIdOf(section))
        ?.label,
  );

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AdminPinEditorPage(section: _section)),
    );
    if (created == true) {
      await _load();
      if (mounted) _toast('已发布并置顶');
    }
  }

  Future<void> _edit(Map<String, dynamic> row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final entity = await EntityService().fetchEntity(row['id'].toString());
      if (!mounted) return;
      if (entity == null) {
        _toast('这条内容已经不在了');
        await _load();
        return;
      }
      final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => AdminPinEditorPage(
            section: _section,
            existing: entity,
          ),
        ),
      );
      if (saved == true) {
        PostCache.invalidate(entity.id);
        await _load();
      }
    } catch (e) {
      if (mounted) _toast(friendlyError(e, fallback: '打开失败'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpin(Map<String, dynamic> row) async {
    final confirmed = await showAppConfirm(
      context,
      title: '取消置顶？',
      message: '帖子会回到普通信息流，不会被删除。',
      confirmLabel: '取消置顶',
    );
    if (confirmed != true || !mounted) return;
    try {
      await BoardPinService.setPinned(
        entityId: row['id'].toString(),
        pinned: false,
      );
      await _load();
      if (mounted) _toast('已取消置顶，帖子还在');
    } catch (e) {
      if (mounted) _toast(friendlyError(e, fallback: '操作失败'));
    }
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final confirmed = await showAppConfirm(
      context,
      title: '删除这条置顶帖？',
      message: '会连同帖子、图片和评论一起删掉，不可恢复。如果只是想下架，用「取消置顶」。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await EntityService().deleteEntity(row['id'].toString());
      PostCache.invalidate(row['id'].toString());
      await _load();
      if (mounted) _toast('已删除');
    } catch (e) {
      if (mounted) _toast(friendlyError(e, fallback: '删除失败'));
    }
  }

  Future<void> _move(Map<String, dynamic> row, int delta) async {
    final items = _current;
    final index = items.indexWhere((item) => item['id'] == row['id']);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= items.length) return;
    final other = items[target];
    try {
      // 两条互换顺序值：置顶条数有上限（5），两次调用足够便宜。
      await BoardPinService.setPinned(
        entityId: row['id'].toString(),
        pinned: true,
        section: _section,
        order: (other['pin_order'] as num?)?.toInt() ?? 0,
      );
      await BoardPinService.setPinned(
        entityId: other['id'].toString(),
        pinned: true,
        section: _section,
        order: (row['pin_order'] as num?)?.toInt() ?? 0,
      );
      await _load();
    } catch (e) {
      if (mounted) _toast(friendlyError(e, fallback: '调整顺序失败'));
    }
  }

  Future<void> _pickSection() async {
    final sections = _sections;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final section in sections)
              ListTile(
                title: Text(_sectionLabel(section)),
                trailing: section == _section
                    ? const Icon(AppIcons.check, size: 18)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(section),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _section = picked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('板块置顶'),
        actions: [
          TextButton(
            onPressed: _loading ? null : _load,
            child: Text(
              '刷新',
              style: AppText.caption.copyWith(color: colors.muted),
            ),
          ),
        ],
      ),
      body: _loading
          ? const AppLoadingSkeleton(rows: 2)
          : _error != null
          ? AppStateView.error(onRetry: _load)
          : _buildBody(colors),
    );
  }

  Widget _buildBody(AppColors colors) {
    final items = _current;
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpace.huge),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.xl,
            AppSpace.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: _pickSection,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                  child: Row(
                    children: [
                      Text(
                        _sectionLabel(_section),
                        style: AppText.pageTitle.copyWith(color: colors.ink),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 22,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                '${items.length}/5 · 只在「${_sectionLabel(_section)}」顶部展示，按顺序左右滑动',
                style: AppText.caption.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Text(
              '这个板块还没有置顶内容',
              textAlign: TextAlign.center,
              style: AppText.bodySmall.copyWith(color: colors.muted),
            ),
          )
        else
          for (var i = 0; i < items.length; i++)
            _buildRow(items[i], i, items.length),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.xl,
            AppSpace.xl,
            0,
          ),
          child: AppButton(
            label: '发布新的置顶帖',
            expand: true,
            onPressed: items.length >= 5 ? null : _create,
          ),
        ),
        if (items.length >= 5)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.sm,
              AppSpace.xl,
              0,
            ),
            child: Text(
              '每个板块最多 5 条，先撤掉一条再发布。',
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(color: colors.muted),
            ),
          ),
      ],
    );
  }

  Widget _buildRow(Map<String, dynamic> row, int index, int total) {
    final colors = context.colors;
    final title = row['title']?.toString().trim() ?? '';
    final cover = row['cover_url']?.toString().trim() ?? '';
    final author = row['author_name']?.toString().trim() ?? '雪友';
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.line)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.md,
        AppSpace.xl,
        AppSpace.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              width: 96,
              height: 54,
              child: cover.isEmpty
                  ? ColoredBox(
                      color: colors.soft,
                      child: Icon(
                        AppIcons.mountain,
                        size: 18,
                        color: colors.muted,
                      ),
                    )
                  : Image.network(
                      mediaThumb(cover, width: 240, height: 135),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          ColoredBox(color: colors.soft),
                    ),
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? '（无标题）' : title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body.copyWith(color: colors.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  '第 ${index + 1} 位 · $author',
                  style: AppText.caption.copyWith(color: colors.muted),
                ),
                Wrap(
                  spacing: AppSpace.md,
                  children: [
                    _action('查看', () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                PostDetailPage(postId: row['id'].toString()),
                          ),
                        )),
                    if (index > 0)
                      _action('上移', () => _move(row, -1)),
                    if (index < total - 1)
                      _action('下移', () => _move(row, 1)),
                    _action('编辑', () => _edit(row)),
                    _action('取消置顶', () => _unpin(row)),
                    _action('删除', () => _delete(row), danger: true),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(String label, VoidCallback onTap, {bool danger = false}) {
    final colors = context.colors;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        label,
        style: AppText.caption.copyWith(
          color: danger ? colors.danger : colors.muted,
        ),
      ),
    );
  }
}
