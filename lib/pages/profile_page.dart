import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/base_entity.dart';
import '../models/user_profile.dart';
import '../services/entity_service.dart';
import '../services/moderation_service.dart';
import '../services/my_profile_store.dart';
import '../services/profile_sync_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/geo_format.dart';
import '../utils/media_url.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/region_tag.dart';
import '../widgets/post_card_list.dart';
import 'admin_center_page.dart';
import 'edit_profile_page.dart';
import 'image_gallery_page.dart';
import 'login_page.dart';
import 'my_content_page.dart';
import 'my_posts_page.dart';
import 'notifications_page.dart';
import 'settings_page.dart';
import '../utils/error_text.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.userId});

  final String? userId;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final SupabaseClient _client = Supabase.instance.client;
  final EntityService _entityService = EntityService();
  final ModerationService _moderationService = ModerationService();

  UserProfile? _profile;
  List<BaseEntity> _posts = <BaseEntity>[];
  bool _loading = true;
  String? _error;

  String? get _targetUserId => widget.userId ?? _client.auth.currentUser?.id;

  bool get _isOwn =>
      widget.userId == null || widget.userId == _client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    MyProfileStore.changedTick.addListener(_onProfileChanged);
    _load();
  }

  @override
  void dispose() {
    MyProfileStore.changedTick.removeListener(_onProfileChanged);
    super.dispose();
  }

  /// 自己的资料在别处被改过（例如首页切换了常驻地点），这里补齐。
  void _onProfileChanged() {
    if (!mounted || !_isOwn) return;
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) _load();
  }

  Future<void> _load() async {
    final userId = _targetUserId;
    if (userId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_isOwn) {
        await ProfileSyncService().ensureCurrentProfile();
      }
      final profileFuture = _client
          .from('user_profiles')
          .select()
          .eq('id', userId)
          .maybeSingle();
      final postsFuture = _entityService.fetchUserEntities(
        userId: userId,
        type: 'post',
      );
      final results = await Future.wait<dynamic>([profileFuture, postsFuture]);
      final profileRow = results[0] as Map<String, dynamic>?;
      final posts = results[1] as List<BaseEntity>;
      if (!mounted) return;
      setState(() {
        _profile = profileRow == null
            ? UserProfile(id: userId, updatedAt: DateTime.now())
            : UserProfile.fromJson(Map<String, dynamic>.from(profileRow));
        _posts = posts;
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

  /// 点头像 / 背景看大图：展示原图，而不是主页里用的缩略图。
  void _openFullImage(String url) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageGalleryPage(imageUrls: [url], initialIndex: 0),
      ),
    );
  }

  Future<void> _editProfile() async {
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const EditProfilePage()),
    );
    if (updated == true) await _load();
  }

  Future<void> _blockUser() async {
    final userId = _targetUserId;
    if (userId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('拉黑这位雪友？'),
        content: const Text('拉黑后，你将不再看到对方的内容。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('拉黑'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _moderationService.blockUser(userId);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已拉黑该用户')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '操作失败'))),
      );
    }
  }

  void _open(MyContentKind kind) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MyContentPage(kind: kind)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isOwn ? '我的' : '雪友主页'),
        actions: [
          if (_client.auth.currentUser != null && _isOwn)
            IconButton(
              tooltip: '设置',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
              icon: const Icon(AppIcons.settingsGear),
            ),
          if (_client.auth.currentUser != null && _isOwn)
            IconButton(
              tooltip: '通知',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NotificationsPage()),
              ),
              icon: const Icon(AppIcons.bell),
            ),
          if (!_isOwn)
            IconButton(
              tooltip: '拉黑',
              onPressed: _blockUser,
              icon: const Icon(AppIcons.block),
            ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const AppLoadingSkeleton(rows: 2);
    if (_error != null) return AppStateView.error(onRetry: _load);
    if (_targetUserId == null) {
      return AppStateView.login(
        onLogin: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LoginPage()),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 92),
        children: [
          _buildHeader(),
          if (_isOwn) _buildEntries(),
          // 自己的主页不再重复列一遍动态，去「我的帖子」看就够了。
          if (!_isOwn) _buildPostSection(),
          const SizedBox(height: AppSpace.xxxl),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final colors = context.colors;
    final profile = _profile;
    final name = (profile?.nickname?.trim().isNotEmpty ?? false)
        ? profile!.nickname!.trim()
        : '匿名用户';
    final bio = (profile?.bio?.trim().isNotEmpty ?? false)
        ? profile!.bio!.trim()
        : '这个人还没有签名';
    final cover = profile?.backgroundUrl?.trim() ?? '';
    final regionLabel = shortRegionLabel(
      region: profile?.residentRegion,
      resort: profile?.residentResort,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 150,
          child: cover.isEmpty
              ? Container(color: colors.soft)
              : GestureDetector(
                  onTap: () => _openFullImage(cover),
                  child: CachedNetworkImage(
                    imageUrl: mediaThumb(cover, width: 1080, crop: false),
                    fit: BoxFit.cover,
                    width: double.infinity,
                    placeholder: (_, __) => Container(color: colors.soft),
                    errorWidget: (_, __, ___) => Container(color: colors.soft),
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Transform.translate(
                offset: const Offset(0, -26),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    GestureDetector(
                      onTap: () {
                        final avatar = profile?.avatarUrl?.trim() ?? '';
                        if (avatar.isNotEmpty) _openFullImage(avatar);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: colors.paper,
                          shape: BoxShape.circle,
                        ),
                        child: AppAvatar(url: profile?.avatarUrl, size: 56),
                      ),
                    ),
                    const Spacer(),
                    if (_isOwn)
                      AppButton(
                        label: '编辑资料',
                        variant: AppButtonVariant.outline,
                        dense: true,
                        onPressed: _editProfile,
                      )
                    else
                      AppButton(
                        label: '举报',
                        variant: AppButtonVariant.outline,
                        dense: true,
                        icon: AppIcons.flag,
                        onPressed: () =>
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('请在该雪友的帖子内举报具体内容')),
                            ),
                      ),
                  ],
                ),
              ),
              Text(name, style: AppText.display.copyWith(color: colors.ink)),
              const SizedBox(height: AppSpace.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      bio,
                      style: AppText.body.copyWith(color: colors.ink),
                    ),
                  ),
                  if (regionLabel.isNotEmpty) ...[
                    const SizedBox(width: AppSpace.md),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 132),
                        child: RegionTag(
                          region: profile?.residentRegion,
                          resort: profile?.residentResort,
                          compact: true,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpace.lg),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEntries() {    final colors = context.colors;
    final entries = <_Entry>[
      _Entry(
        '我的帖子',
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MyPostsPage()),
        ),
      ),
      _Entry('我的评论', () => _open(MyContentKind.comments)),
      _Entry('我的收藏', () => _open(MyContentKind.favorites)),
      _Entry('我的活动', () => _open(MyContentKind.activities)),
      _Entry(
        '设置',
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SettingsPage()),
        ),
      ),
      if (_profile?.role == 'admin')
        _Entry(
          '内容治理中心',
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AdminCenterPage()),
          ),
        ),
    ];

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.line),
          bottom: BorderSide(color: colors.line),
        ),
      ),
      child: Column(
        children: [
          for (final entry in entries)
            InkWell(
              onTap: entry.onTap,
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: entry == entries.last
                          ? Colors.transparent
                          : colors.line,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.label,
                        style: AppText.body.copyWith(color: colors.ink),
                      ),
                    ),
                    Icon(AppIcons.chevron, size: 18, color: colors.muted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPostSection() {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.xxl,
            AppSpace.xl,
            0,
          ),
          child: Text(
            _isOwn ? '我发布的动态' : 'TA 发布的动态',
            style: AppText.title.copyWith(color: colors.ink),
          ),
        ),
        const SizedBox(height: AppSpace.md),
        if (_posts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Center(
              child: Text(
                '还没有发布动态',
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
            ),
          )
        else
          PostCardList(posts: _posts, shrinkWrap: true, showAuthor: false),
      ],
    );
  }
}

class _Entry {
  const _Entry(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;
}
