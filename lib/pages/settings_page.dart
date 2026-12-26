import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app_version.dart';
import '../services/banner_dismiss_store.dart';
import '../services/contact_service.dart';
import '../services/my_profile_store.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app/activity_form_sheets.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_icons.dart';
import 'admin_banner_page.dart';
import 'admin_center_page.dart';
import 'admin_persona_page.dart';
import 'admin_pin_page.dart';
import 'admin_stats_page.dart';
import 'legal_page.dart';

/// 个人主页右上角齿轮进入的设置。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// 反馈与申诉用的邮箱，改这里就能全站生效。
  static const String contactEmail = '2563636443@qq.com';

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String? _phone;
  bool _loadingPhone = true;

  @override
  void initState() {
    super.initState();
    _loadPhone();
  }

  Future<void> _loadPhone() async {    final phone = await ContactService().loadMine();
    if (!mounted) return;
    setState(() {
      _phone = phone;
      _loadingPhone = false;
    });
  }

  Future<void> _editPhone() async {
    final saved = await showPhoneSheet(
      context,
      initial: _phone,
      title: _phone == null ? '填写手机号' : '修改手机号',
    );
    if (saved == null || !mounted) return;
    setState(() => _phone = saved);
  }

  Future<void> _clearPhone() async {
    final confirmed = await showAppConfirm(
      context,
      title: '清除手机号？',
      message: '清除后，发起活动时会要求你重新填写。',
      confirmLabel: '清除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await ContactService().clearMine();
    if (!mounted) return;
    setState(() => _phone = null);
  }

  Future<void> _signOut() async {
    final confirmed = await showAppConfirm(
      context,
      title: '退出登录？',
      confirmLabel: '退出',
      destructive: true,
    );
    if (confirmed != true) return;
    await Supabase.instance.client.auth.signOut();
    // 公告的「已关闭」状态是跟人走的，换账号不该继承。
    await BannerDismissStore.clear();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _openLegal(LegalDocument document) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => LegalPage(document: document)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final signedIn = Supabase.instance.client.auth.currentSession != null;
    // 管理员身份来自 user_profiles.role，从 MyProfileStore 里读，
    // 避免每次打开设置页都多打一个请求。
    final admin =
        signedIn && (MyProfileStore.value?['role'] as String?) == 'admin';

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpace.huge),
        children: [
          _sectionLabel('账号'),
          if (signedIn) ...[
            _Row(
              label: '手机号',
              value: _loadingPhone
                  ? ''
                  : (_phone == null ? '未填写' : ContactService.mask(_phone!)),
              onTap: _editPhone,
            ),
            if (_phone != null)
              _Row(label: '清除手机号', danger: true, onTap: _clearPhone),
            _note('手机号只在约活动时提供给对方，个人主页不会展示。'),
          ] else
            _note('登录后可以管理手机号等账号信息。'),

          _sectionLabel('关于'),
          _Row(
            label: '版本',
            value: 'v$appVersion',
          ),
          _Row(label: '用户协议', onTap: () => _openLegal(LegalDocument.terms)),
          _Row(label: '隐私政策', onTap: () => _openLegal(LegalDocument.privacy)),

          // 管理入口：只有 role = admin 才出现。
          // 真正的权限在数据库 RLS 和 RPC 里，这里只是不给普通用户看到一个点不动的菜单。
          if (admin) ...[
            _sectionLabel('管理'),
            _Row(
              label: '数据看板',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminStatsPage()),
              ),
            ),
            _Row(
              label: '内容治理中心',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminCenterPage()),
              ),
            ),
            _Row(
              label: '公告横幅',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminBannerPage()),
              ),
            ),
            _Row(
              label: '板块置顶',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminPinPage()),
              ),
            ),
            _Row(
              label: '内容运营（水军）',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminPersonaPage()),
              ),
            ),
          ],

          _sectionLabel('支持'),
          _Row(
            label: '联系我',
            onTap: () => _showContact(context),
          ),

          if (signedIn) ...[
            const SizedBox(height: AppSpace.xl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
              child: TextButton(
                onPressed: _signOut,
                child: Text(
                  '退出登录',
                  style: AppText.body.copyWith(color: colors.danger),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showContact(BuildContext context) {
    final colors = context.colors;
    showAppInfo(
      context,
      title: '联系我',
      child: SelectableText(
        SettingsPage.contactEmail,
        style: AppText.body.copyWith(color: colors.ink),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xxl,
        AppSpace.xl,
        AppSpace.sm,
      ),
      child: Text(
        text,
        style: AppText.caption.copyWith(
          color: colors.muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _note(String text) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xs,
        AppSpace.xl,
        AppSpace.sm,
      ),
      child: Text(
        text,
        style: AppText.caption.copyWith(color: colors.muted, height: 1.6),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    this.value,
    this.onTap,
    this.danger = false,
  });

  final String label;
  final String? value;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasValue = value != null && value!.isNotEmpty;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.line)),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: AppText.body.copyWith(
                color: danger ? colors.danger : colors.ink,
              ),
            ),
            const Spacer(),
            if (hasValue)
              Text(
                value!,
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
            if (onTap != null) ...[
              const SizedBox(width: AppSpace.xs),
              Icon(AppIcons.chevron, size: 18, color: colors.muted),
            ],
          ],
        ),
      ),
    );
  }
}
