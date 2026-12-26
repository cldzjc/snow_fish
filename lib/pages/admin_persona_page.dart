import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../media_service.dart';
import '../models/circle.dart';
import '../models/persona.dart';
import '../services/circle_repository.dart';
import '../services/persona_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/geo_format.dart';
import '../widgets/app/activity_form_sheets.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_field.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_sheet.dart';
import 'activity_list_widget.dart' show activityRefreshTick;
import 'posts_list_widget.dart' show feedRefreshTick;
import 'publish_post_page.dart';

/// 管理员「内容运营」：管理水军人设，并以它们的身份发布内容。
///
/// 前台展示的是普通的 `user_profiles` 资料，和真实雪友没有区别；
/// `personas` 表只给管理员看（内部标记、联系手机号、启用状态）。
class AdminPersonaPage extends StatefulWidget {
  const AdminPersonaPage({super.key});

  @override
  State<AdminPersonaPage> createState() => _AdminPersonaPageState();
}

class _AdminPersonaPageState extends State<AdminPersonaPage> {
  final PersonaService _service = PersonaService();
  bool _loading = true;
  String? _error;
  List<Persona> _personas = <Persona>[];
  List<PersonaActivityRequest> _requests = <PersonaActivityRequest>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _error = null;
      if (_personas.isEmpty) _loading = true;
    });
    try {
      final results = await Future.wait<dynamic>([
        _service.fetchPersonas(),
        _service.fetchPendingRequests(),
      ]);
      if (!mounted) return;
      setState(() {
        _personas = results[0] as List<Persona>;
        _requests = results[1] as List<PersonaActivityRequest>;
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
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openEdit([Persona? persona]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminPersonaEditPage(persona: persona),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _deletePersona(Persona persona) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除水军账号'),
        content: Text(
          '会同时删除「${persona.nickname}」发布的所有帖子、图片，并删除这个账号，不可恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _service.deletePersona(persona.userId);
      _toast('已删除「${persona.nickname}」');
      await _load();
    } catch (e) {
      _toast('删除失败：${_cleanError(e)}');
    }
  }

  Future<void> _openPublish(Persona persona) async {
    final choice = await showAppSheet<String>(
      context,
      title: '用「${persona.nickname}」发布到',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ActionTile(
            icon: AppIcons.mountain,
            label: 'sk社区帖子',
            onTap: () => Navigator.of(sheetContext).pop('sk'),
          ),
          _ActionTile(
            icon: AppIcons.group,
            label: '圈子帖子',
            subtitle: '发到任意区县圈 / 雪场圈',
            onTap: () => Navigator.of(sheetContext).pop('circle'),
          ),
          _ActionTile(
            icon: AppIcons.calendar,
            label: '约约约活动',
            subtitle: '约滑 / 约拍 / 约饭 / 约啥',
            onTap: () => Navigator.of(sheetContext).pop('activity'),
          ),
          const SizedBox(height: AppSpace.md),
        ],
      ),
    );
    if (choice == null || !mounted) return;

    Circle? circle;
    String? activityType;
    if (choice == 'circle') {
      circle = await _pickCircle();
      if (circle == null) return;
    } else if (choice == 'activity') {
      activityType = await _pickActivityType();
      if (activityType == null) return;
    }
    if (!mounted) return;

    final published = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PublishPostPage(
          persona: persona,
          circle: circle,
          initialEntityType: activityType,
        ),
      ),
    );
    if (published == true && mounted) {
      feedRefreshTick.value++;
      activityRefreshTick.value++;
      _toast('已以「${persona.nickname}」发布');
    }
  }

  Future<Circle?> _pickCircle() async {
    final all = <Circle>[
      ...CircleRepository.instance.districts,
      for (final district in CircleRepository.instance.districts)
        ...CircleRepository.instance.resortsOf(district.id),
    ];
    final picked = await showOptionSearchSheet(
      context,
      title: '选择圈子',
      hint: '输入地区或雪场，例如 崇礼 / 富龙',
      options: <String>[for (final circle in all) circle.id],
      subtitleOf: (id) {
        final circle = CircleRepository.instance.byId(id);
        if (circle == null) return '';
        return circle.isResortCircle
            ? '${circle.name}雪场圈'
            : '${circle.name}区县圈';
      },
    );
    if (picked == null || picked.isEmpty) return null;
    return CircleRepository.instance.byId(picked);
  }

  Future<String?> _pickActivityType() async {
    const mapping = <String, String>{
      '约滑': 'activity_ski',
      '约拍': 'activity_photo',
      '约饭': 'activity_food',
      '约啥': 'activity_other',
    };
    final picked = await showAppSheet<String>(
      context,
      title: '选择活动类型',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in mapping.entries)
            _ActionTile(
              icon: activityIcon(entry.value),
              label: entry.key,
              onTap: () => Navigator.of(sheetContext).pop(entry.value),
            ),
          const SizedBox(height: AppSpace.md),
        ],
      ),
    );
    return picked;
  }

  Future<void> _respond(PersonaActivityRequest request, bool accept) async {
    try {
      await _service.respondRequest(request.requestId, accept);
      _toast(accept ? '已同意，对方现在可以看到联系方式' : '已婉拒');
      await _load();
    } catch (e) {
      _toast('操作失败：${_cleanError(e)}');
    }
  }

  static String _cleanError(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('内容运营'),
        actions: [
          IconButton(
            tooltip: '新建水军',
            icon: const Icon(AppIcons.plus),
            onPressed: _loading ? null : () => _openEdit(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.md,
            AppSpace.lg,
            AppSpace.huge,
          ),
          children: [
            Text(
              '用虚拟雪友账号发布内容。头像、背景、简介由你设置；选中账号后可以以它的身份在 sk社区、圈子、约约约发帖，前台和正常用户没有区别。',
              style: AppText.bodySmall.copyWith(color: colors.muted, height: 1.6),
            ),
            const SizedBox(height: AppSpace.lg),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpace.huge),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
                child: Column(
                  children: [
                    Text(
                      '加载失败：${_cleanError(_error!)}',
                      style: AppText.bodySmall.copyWith(color: colors.danger),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpace.md),
                    OutlinedButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              )
            else ...[
              if (_personas.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
                  child: Column(
                    children: [
                      Text(
                        '还没有水军账号',
                        style: AppText.title.copyWith(color: colors.ink),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      Text(
                        '点右上角加号新建一个，填好头像、昵称、简介后就能以 TA 的身份发帖。',
                        textAlign: TextAlign.center,
                        style: AppText.bodySmall.copyWith(color: colors.muted),
                      ),
                    ],
                  ),
                )
              else
                for (final persona in _personas)
                  _PersonaCard(
                    persona: persona,
                    onPublish: () => _openPublish(persona),
                    onEdit: () => _openEdit(persona),
                    onDelete: () => _deletePersona(persona),
                  ),
              if (_requests.isNotEmpty) ...[
                const SizedBox(height: AppSpace.xl),
                Text(
                  '约约约待处理报名',
                  style: AppText.title.copyWith(color: colors.ink),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  '同意后对方可在活动详情里看到水军资料里填的手机号；没人处理时对方会一直停在「待同意」。',
                  style: AppText.caption.copyWith(color: colors.muted),
                ),
                const SizedBox(height: AppSpace.md),
                for (final request in _requests)
                  _RequestCard(
                    request: request,
                    onAccept: () => _respond(request, true),
                    onDecline: () => _respond(request, false),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _PersonaCard extends StatelessWidget {
  const _PersonaCard({
    required this.persona,
    required this.onPublish,
    required this.onEdit,
    required this.onDelete,
  });

  final Persona persona;
  final VoidCallback onPublish;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final region = [persona.residentRegion, persona.residentResort]
        .where((value) => value != null && value.trim().isNotEmpty)
        .map((value) => value!.trim())
        .join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppAvatar(url: persona.avatarUrl, size: AppSize.avatar),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            persona.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title.copyWith(color: colors.ink),
                          ),
                        ),
                        if (!persona.isActive) ...[
                          const SizedBox(width: AppSpace.sm),
                          Text(
                            '已停用',
                            style: AppText.caption.copyWith(
                              color: colors.danger,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (persona.bio?.trim().isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(
                        persona.bio!.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.bodySmall.copyWith(color: colors.muted),
                      ),
                    ],
                    if (region.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        region,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption.copyWith(color: colors.muted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: '以 TA 发帖',
                  dense: true,
                  onPressed: persona.isActive ? onPublish : null,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              AppButton(
                label: '编辑',
                variant: AppButtonVariant.outline,
                dense: true,
                onPressed: onEdit,
              ),
              IconButton(
                tooltip: '删除',
                icon: Icon(AppIcons.trash, color: colors.danger, size: 20),
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.onAccept,
    required this.onDecline,
  });

  final PersonaActivityRequest request;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppAvatar(url: request.applicantAvatar, size: AppSize.avatarSmall),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '${request.applicantNickname} 想参加「${request.entityTitle}」',
                  style: AppText.body.copyWith(color: colors.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: '同意',
                  dense: true,
                  onPressed: onAccept,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: AppButton(
                  label: '婉拒',
                  variant: AppButtonVariant.outline,
                  dense: true,
                  onPressed: onDecline,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.xl,
          vertical: AppSpace.lg,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.ink),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: AppText.body.copyWith(color: colors.ink)),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                ],
              ),
            ),
            Icon(AppIcons.chevron, size: 18, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

/// 新建 / 编辑水军资料。
class AdminPersonaEditPage extends StatefulWidget {
  const AdminPersonaEditPage({super.key, this.persona});

  final Persona? persona;

  @override
  State<AdminPersonaEditPage> createState() => _AdminPersonaEditPageState();
}

class _AdminPersonaEditPageState extends State<AdminPersonaEditPage> {
  late final TextEditingController _nickname;
  late final TextEditingController _bio;
  late final TextEditingController _phone;

  String _region = '';
  String _resort = '';
  bool _active = true;
  String? _avatarUrl;
  String? _backgroundUrl;
  PlatformFile? _avatarFile;
  PlatformFile? _backgroundFile;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.persona;
    _nickname = TextEditingController(text: p?.nickname ?? '');
    _bio = TextEditingController(text: p?.bio ?? '');
    _phone = TextEditingController(text: p?.contactPhone ?? '');
    _region = p?.residentRegion ?? '';
    _resort = p?.residentResort ?? '';
    _active = p?.isActive ?? true;
    _avatarUrl = p?.avatarUrl;
    _backgroundUrl = p?.backgroundUrl;
  }

  @override
  void dispose() {
    _nickname.dispose();
    _bio.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<PlatformFile?> _pickImage() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return null;
    return result.files.first;
  }

  Future<void> _pickRegion() async {
    final picked = await showDistrictSheet(
      context,
      selected: _region.isEmpty ? null : _region,
    );
    if (picked == null || picked.isEmpty) return;
    setState(() => _region = picked);
  }

  Future<void> _pickResort() async {
    final picked = await showResortSheet(
      context,
      options: resortOptionsFor(''),
      selected: _resort,
      allowNone: true,
    );
    if (picked == null) return;
    setState(() => _resort = picked);
  }

  Future<void> _save() async {
    final nickname = _nickname.text.trim();
    if (nickname.isEmpty) {
      _toast('请填写昵称');
      return;
    }
    final phone = _phone.text.trim();
    if (phone.isNotEmpty && !RegExp(r'^1[3-9]\d{9}$').hasMatch(phone)) {
      _toast('手机号格式不对，应为 11 位手机号');
      return;
    }
    setState(() => _saving = true);
    try {
      final media = MediaService();
      var avatarUrl = _avatarUrl;
      var backgroundUrl = _backgroundUrl;
      final oldAvatar = avatarUrl;
      final oldBackground = backgroundUrl;
      if (_avatarFile != null) {
        final uploaded = await media.uploadStandaloneImage(
          file: _avatarFile!,
          ownerType: 'avatar',
          maxWidth: 640,
        );
        avatarUrl = uploaded['url']?.toString();
      }
      if (_backgroundFile != null) {
        final uploaded = await media.uploadStandaloneImage(
          file: _backgroundFile!,
          ownerType: 'cover',
          maxWidth: 1440,
        );
        backgroundUrl = uploaded['url']?.toString();
      }

      final service = PersonaService();
      final bio = _bio.text.trim();
      final region = _region.trim();
      final resort = _resort.trim();
      if (widget.persona == null) {
        await service.createPersona(
          nickname: nickname,
          bio: bio.isEmpty ? null : bio,
          avatarUrl: avatarUrl,
          backgroundUrl: backgroundUrl,
          residentRegion: region.isEmpty ? null : region,
          residentResort: resort.isEmpty ? null : resort,
          contactPhone: phone,
        );
      } else {
        await service.updatePersona(
          userId: widget.persona!.userId,
          nickname: nickname,
          bio: bio.isEmpty ? null : bio,
          avatarUrl: avatarUrl,
          backgroundUrl: backgroundUrl,
          residentRegion: region.isEmpty ? null : region,
          residentResort: resort.isEmpty ? null : resort,
          contactPhone: phone,
          isActive: _active,
        );
      }
      if (_avatarFile != null &&
          oldAvatar != null &&
          oldAvatar.isNotEmpty &&
          oldAvatar != avatarUrl) {
        await media.deleteOssUrl(oldAvatar);
      }
      if (_backgroundFile != null &&
          oldBackground != null &&
          oldBackground.isNotEmpty &&
          oldBackground != backgroundUrl) {
        await media.deleteOssUrl(oldBackground);
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      _toast('保存失败：${e.toString().replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final editing = widget.persona != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? '编辑水军' : '新建水军')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.xxxl,
        ),
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () async {
                  final file = await _pickImage();
                  if (file != null) setState(() => _avatarFile = file);
                },
                child: _avatarFile?.bytes != null
                    ? ClipOval(
                        child: Image.memory(
                          _avatarFile!.bytes!,
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                        ),
                      )
                    : AppAvatar(url: _avatarUrl, size: 64),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  '头像（点击更换）\n可在真实用户主页、帖子卡片显示',
                  style: AppText.bodySmall.copyWith(
                    color: colors.muted,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          GestureDetector(
            onTap: () async {
              final file = await _pickImage();
              if (file != null) setState(() => _backgroundFile = file);
            },
            child: Container(
              height: 130,
              width: double.infinity,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colors.soft,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: colors.line),
              ),
              child: _backgroundFile?.bytes != null
                  ? Image.memory(_backgroundFile!.bytes!, fit: BoxFit.cover)
                  : (_backgroundUrl?.trim().isNotEmpty == true
                        ? CachedNetworkImage(
                            imageUrl: _backgroundUrl!,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => Center(
                              child: Text(
                                '点击上传背景图',
                                style: AppText.bodySmall.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              '点击上传背景图（可选）',
                              style: AppText.bodySmall.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          )),
            ),
          ),
          const SizedBox(height: AppSpace.xl),
          AppTextField(
            controller: _nickname,
            label: '昵称',
            hint: '例如：崇礼单板阿澈',
            maxLength: 40,
          ),
          const SizedBox(height: AppSpace.lg),
          AppTextField(
            controller: _bio,
            label: '简介',
            hint: '写一点人味儿：雪龄、板型、常去的雪场…',
            maxLength: 200,
            minLines: 2,
            maxLines: 5,
          ),
          const SizedBox(height: AppSpace.lg),
          AppPickerField(
            label: '常驻地区（区县）',
            value: _region.isEmpty ? '' : regionLeaf(_region),
            hint: '选择区县',
            onTap: _pickRegion,
          ),
          const SizedBox(height: AppSpace.lg),
          AppPickerField(
            label: '常驻雪场（可选）',
            value: _resort,
            hint: '选择雪场',
            onTap: _pickResort,
          ),
          const SizedBox(height: AppSpace.lg),
          AppTextField(
            controller: _phone,
            label: '联系手机号（约约约用，可选）',
            hint: '发起约约约后，报名通过的人会看到这个号码',
            keyboardType: TextInputType.phone,
            maxLength: 11,
          ),
          if (editing) ...[
            const SizedBox(height: AppSpace.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '启用（关闭后不能以 TA 发布）',
                style: AppText.body.copyWith(color: colors.ink),
              ),
              value: _active,
              onChanged: (value) => setState(() => _active = value),
            ),
          ],
          const SizedBox(height: AppSpace.xl),
          AppButton(
            label: '保存',
            expand: true,
            loading: _saving,
            onPressed: _saving ? null : _save,
          ),
        ],
      ),
    );
  }
}
