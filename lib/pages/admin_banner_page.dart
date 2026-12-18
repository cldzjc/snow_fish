import 'package:flutter/material.dart';

import '../services/site_banner_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../widgets/app/activity_form_sheets.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_field.dart';
import '../widgets/app/app_state_views.dart';

/// 公告横幅管理（仅管理员）。
///
/// 设计上刻意简单：正文一段纯文本 + 起止时间。
/// 公告的定位是「临时提醒」，长期内容应该发成置顶帖，所以不给富文本，
/// 免得这里长成第二套内容系统。
class AdminBannerPage extends StatefulWidget {
  const AdminBannerPage({super.key});

  @override
  State<AdminBannerPage> createState() => _AdminBannerPageState();
}

class _AdminBannerPageState extends State<AdminBannerPage> {
  final TextEditingController _content = TextEditingController();
  final Set<String> _sections = <String>{'sk', 'circle', 'activity'};
  DateTime? _startsAt;
  DateTime? _expiresAt;
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await SiteBannerService.listAll();
      if (!mounted) return;
      setState(() {
        _items = items;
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

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _publish() async {
    final content = _content.text.trim();
    if (content.isEmpty) {
      _toast('先写点公告内容');
      return;
    }
    final sections = SiteBanner.allSections
        .where(_sections.contains)
        .toList(growable: false);
    if (sections.isEmpty) {
      _toast('至少选一个展示板块');
      return;
    }
    setState(() => _saving = true);
    try {
      await SiteBannerService.publish(
        content: content,
        startsAt: _startsAt ?? DateTime.now(),
        expiresAt: _expiresAt,
        sections: sections,
      );
      if (!mounted) return;
      _content.clear();
      setState(() {
        _startsAt = null;
        _expiresAt = null;
        _saving = false;
      });
      await _load();
      if (!mounted) return;
      _toast('公告已发布，旧公告自动下线');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(friendlyError(e, fallback: '发布失败'));
    }
  }

  Future<void> _retract(Map<String, dynamic> item) async {
    final confirmed = await showAppConfirm(
      context,
      title: '撤回这条公告？',
      message: '撤回后所有用户立刻看不到，历史记录会保留。',
      confirmLabel: '撤回',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await SiteBannerService.retract(item['id'].toString());
      await _load();
      if (!mounted) return;
      _toast('已撤回');
    } catch (e) {
      if (!mounted) return;
      _toast(friendlyError(e, fallback: '撤回失败'));
    }
  }

  Future<void> _pickStart() async {
    final picked = await showDateTimeSheet(
      context,
      initial: _startsAt,
      title: '开始展示时间',
    );
    if (picked == null || !mounted) return;
    setState(() => _startsAt = picked);
  }

  Future<void> _pickExpiry() async {
    final picked = await showDateTimeSheet(
      context,
      initial: _expiresAt,
      title: '结束时间（含这一分钟）',
    );
    if (picked == null || !mounted) return;
    setState(() => _expiresAt = picked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(title: const Text('公告横幅')),
      body: _loading
          ? const AppLoadingSkeleton(rows: 2)
          : _error != null
          ? AppStateView.error(onRetry: _load)
          : ListView(
              padding: const EdgeInsets.only(bottom: AppSpace.huge),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    AppSpace.lg,
                    AppSpace.xl,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '新公告',
                        style: AppText.title.copyWith(color: colors.ink),
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        '同一时间只展示一条。发布新的会自动下线旧的那条。',
                        style: AppText.caption.copyWith(color: colors.muted),
                      ),
                      const SizedBox(height: AppSpace.lg),
                      AppTextField(
                        controller: _content,
                        label: '公告内容',
                        hint: '例如：本周六崇礼夜场开放，注意保暖',
                        minLines: 2,
                        maxLines: 4,
                        maxLength: 200,
                      ),
                      const SizedBox(height: AppSpace.md),
                      Text(
                        '展示板块',
                        style: AppText.caption.copyWith(color: colors.muted),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      Wrap(
                        spacing: AppSpace.sm,
                        runSpacing: AppSpace.sm,
                        children: [
                          for (final entry in _sectionLabels.entries)
                            _SectionToggle(
                              label: entry.value,
                              selected: _sections.contains(entry.key),
                              onTap: () => setState(() {
                                if (_sections.contains(entry.key)) {
                                  _sections.remove(entry.key);
                                } else {
                                  _sections.add(entry.key);
                                }
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.md),
                      AppPickerField(
                        label: '开始展示',
                        value: _startsAt == null ? '' : _pretty(_startsAt!),
                        hint: '立即开始',
                        onTap: _pickStart,
                      ),
                      const SizedBox(height: AppSpace.md),
                      AppPickerField(
                        label: '结束时间',
                        value: _expiresAt == null ? '' : _pretty(_expiresAt!),
                        hint: '不设则一直展示',
                        onTap: _pickExpiry,
                      ),
                      if (_expiresAt != null) ...[
                        const SizedBox(height: AppSpace.sm),
                        TextButton(
                          onPressed: () => setState(() => _expiresAt = null),
                          child: Text(
                            '清除结束时间',
                            style: AppText.caption.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpace.lg),
                      AppButton(
                        label: '发布公告',
                        expand: true,
                        loading: _saving,
                        onPressed: _saving ? null : _publish,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.xxl),
                Divider(color: colors.line, height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    AppSpace.lg,
                    AppSpace.xl,
                    AppSpace.sm,
                  ),
                  child: Text(
                    '历史记录',
                    style: AppText.title.copyWith(color: colors.ink),
                  ),
                ),
                if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpace.xxl,
                    ),
                    child: Text(
                      '还没有发布过公告',
                      textAlign: TextAlign.center,
                      style: AppText.bodySmall.copyWith(color: colors.muted),
                    ),
                  )
                else
                  for (final item in _items) _buildRow(item),
              ],
            ),
    );
  }

  Widget _buildRow(Map<String, dynamic> item) {
    final colors = context.colors;
    final status = item['status']?.toString() ?? '';
    final live = status == 'live';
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item['content']?.toString() ?? '',
                  style: AppText.body.copyWith(
                    color: live ? colors.ink : colors.muted,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  _statusText(status, item),
                  style: AppText.caption.copyWith(
                    color: live ? colors.ink : colors.muted,
                  ),
                ),
              ],
            ),
          ),
          if (live || status == 'scheduled')
            TextButton(
              onPressed: () => _retract(item),
              child: Text(
                '撤回',
                style: AppText.caption.copyWith(color: colors.danger),
              ),
            ),
        ],
      ),
    );
  }

  String _statusText(String status, Map<String, dynamic> item) {
    final start = _parse(item['starts_at']);
    final end = _parse(item['expires_at']);
    final window = StringBuffer();
    if (start != null) window.write('${_pretty(start)} 起');
    if (end != null) window.write('，${_pretty(end)} 止');
    final windowText = window.isEmpty ? '未设时间' : window.toString();
    final sections = _sectionsText(item['sections']);
    final stateText = switch (status) {
      'live' => '正在展示',
      'scheduled' => '等待开始',
      'expired' => '已过期',
      _ => '已撤回',
    };
    return '$stateText · $sections · $windowText';
  }

  static const Map<String, String> _sectionLabels = <String, String>{
    'sk': 'sk社区',
    'circle': '?圈',
    'activity': '约约约',
  };

  String _sectionsText(Object? raw) {
    if (raw is! List) return '全部板块';
    final labels = raw
        .map((value) => _sectionLabels[value.toString()] ?? value.toString())
        .toList(growable: false);
    return labels.isEmpty ? '全部板块' : labels.join('、');
  }

  DateTime? _parse(Object? raw) =>
      DateTime.tryParse(raw?.toString() ?? '')?.toLocal();

  String _pretty(DateTime value) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }
}

/// 公告展示板块的选中按钮（可多选，样式和 AppSegmented 的单选胶囊一致）。
class _SectionToggle extends StatelessWidget {
  const _SectionToggle({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.ink : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: selected ? colors.ink : colors.line),
            ),
            child: Text(
              label,
              style: AppText.bodySmall.copyWith(
                color: selected ? colors.paper : colors.muted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
