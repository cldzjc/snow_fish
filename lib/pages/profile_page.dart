import 'dart:ui' show ImageFilter;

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
import '../utils/media_url.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_sheet.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/region_tag.dart';
import '../widgets/post_card_list.dart';
import 'admin_center_page.dart';
import 'edit_profile_page.dart';
import 'image_gallery_page.dart';
import 'login_page.dart';
import 'my_content_page.dart';
import 'my_posts_page.dart';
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
    final confirmed = await showAppConfirm(
      context,
      title: '拉黑这位雪友？',
      message: '拉黑后，你将不再看到对方的内容。',
      confirmLabel: '拉黑',
      destructive: true,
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
    final colors = context.colors;
    // 有封面图时让内容铺到状态栏后面，返回/设置按钮用半透明圆形底衬保证可读。
    final hasCover =
        (_profile?.backgroundUrl?.trim().isNotEmpty ?? false) && !_loading;

    return Scaffold(
      extendBodyBehindAppBar: hasCover,
      appBar: AppBar(
        backgroundColor: hasCover ? Colors.transparent : colors.paper,
        leading: _CircleAppBarButton(
          icon: AppIcons.back,
          label: '返回',
          translucent: hasCover,
          onTap: () => Navigator.of(context).maybePop(),
        ),
        title: Text(_isOwn ? '' : ''),
        actions: [
          if (_isOwn)
            _CircleAppBarButton(
              icon: AppIcons.settingsGear,
              label: '设置',
              translucent: hasCover,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
            ),
          if (!_isOwn)
            _CircleAppBarButton(
              icon: AppIcons.more,
              label: '更多操作',
              translucent: hasCover,
              onTap: _openOtherMenu,
            ),
          const SizedBox(width: AppSpace.md),
        ],
      ),
      body: _buildBody(),
    );
  }

  /// 别人主页右上角的更多菜单：目前只有拉黑。
  Future<void> _openOtherMenu() async {
    await showAppSheet<void>(
      context,
      title: '更多操作',
      builder: (sheetContext) => Column(
        children: [
          _SheetTile(
            icon: AppIcons.block,
            label: '拉黑',
            onTap: () {
              Navigator.of(sheetContext).pop();
              _blockUser();
            },
          ),
        ],
      ),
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
          if (_isOwn) _buildOwnHeader() else _buildOtherHeader(),
          if (_isOwn) _buildEntries(),
          // 别人的主页直接展示内容，不加分组标题，省掉一行多余的层级。
          if (!_isOwn) _buildPosts(),
          const SizedBox(height: AppSpace.xxxl),
        ],
      ),
    );
  }

  /// 自己的主页：封面上下渐隐 + 模糊，头像压在封面上，下面是一组 iOS 式列表。
  Widget _buildOwnHeader() {
    final colors = context.colors;
    final profile = _profile;
    final name = (profile?.nickname?.trim().isNotEmpty ?? false)
        ? profile!.nickname!.trim()
        : '匿名用户';
    final bio = profile?.bio?.trim() ?? '';
    final cover = profile?.backgroundUrl?.trim() ?? '';
    final topInset = MediaQuery.paddingOf(context).top;
    const coverHeight = 196.0;
    const avatarSize = 76.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: coverHeight + topInset,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: cover.isEmpty ? null : () => _openFullImage(cover),
                  child: _EdgeBlurredCover(url: cover),
                ),
              ),
              Positioned(
                left: AppSpace.xl,
                bottom: -avatarSize / 2,
                child: _RingAvatar(url: profile?.avatarUrl, size: avatarSize),
              ),
              Positioned(
                right: AppSpace.xl,
                bottom: AppSpace.md,
                child: AppButton(
                  label: '编辑资料',
                  variant: AppButtonVariant.outline,
                  dense: true,
                  onPressed: _editProfile,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            avatarSize / 2 + AppSpace.sm,
            AppSpace.xl,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: AppText.display.copyWith(color: colors.ink)),
              if (bio.isNotEmpty) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  bio,
                  style: AppText.body.copyWith(color: colors.ink),
                ),
              ],
              const SizedBox(height: AppSpace.sm),
              RegionTag(
                region: profile?.residentRegion,
                resort: profile?.residentResort,
                plain: true,
                compact: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 别人的主页：参考 X / Threads，封面克制、信息紧凑，内容直接铺开。
  Widget _buildOtherHeader() {
    final colors = context.colors;
    final profile = _profile;
    final name = (profile?.nickname?.trim().isNotEmpty ?? false)
        ? profile!.nickname!.trim()
        : '匿名用户';
    final bio = profile?.bio?.trim() ?? '';
    final cover = profile?.backgroundUrl?.trim() ?? '';
    final topInset = MediaQuery.paddingOf(context).top;
    const coverHeight = 132.0;
    const avatarSize = 64.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: coverHeight + topInset,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: cover.isEmpty ? null : () => _openFullImage(cover),
                  child: _EdgeBlurredCover(url: cover, blurEdges: false),
                ),
              ),
              Positioned(
                left: AppSpace.xl,
                bottom: -avatarSize / 2,
                child: _RingAvatar(url: profile?.avatarUrl, size: avatarSize),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            avatarSize / 2 + AppSpace.sm,
            AppSpace.xl,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: AppText.title.copyWith(color: colors.ink)),
              const SizedBox(height: 2),
              RegionTag(
                region: profile?.residentRegion,
                resort: profile?.residentResort,
                plain: true,
                compact: true,
              ),
              if (bio.isNotEmpty) ...[
                const SizedBox(height: AppSpace.md),
                Text(bio, style: AppText.body.copyWith(color: colors.ink)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 自己的主页入口：iOS 式分组列表，圆角卡片 + 内缩，一行一件事。
  Widget _buildEntries() {
    final colors = context.colors;
    final entries = <_Entry>[
      _Entry(
        '我的帖子',
        AppIcons.edit,
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MyPostsPage()),
        ),
      ),
      _Entry('我的评论', AppIcons.comment, () => _open(MyContentKind.comments)),
      _Entry('我的收藏', AppIcons.bookmark, () => _open(MyContentKind.favorites)),
      _Entry('我的活动', AppIcons.calendar, () => _open(MyContentKind.activities)),
      if (_profile?.role == 'admin')
        _Entry(
          '内容治理中心',
          AppIcons.shield,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AdminCenterPage()),
          ),
        ),
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xl,
        AppSpace.xl,
        0,
      ),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 48,
                color: colors.line,
              ),
            InkWell(
              onTap: entries[i].onTap,
              child: SizedBox(
                height: 52,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                  child: Row(
                    children: [
                      Icon(
                        entries[i].icon,
                        size: 19,
                        color: colors.muted,
                      ),
                      const SizedBox(width: AppSpace.md),
                      Expanded(
                        child: Text(
                          entries[i].label,
                          style: AppText.body.copyWith(color: colors.ink),
                        ),
                      ),
                      Icon(AppIcons.chevron, size: 18, color: colors.muted),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 别人主页的内容列表：不加分组标题，靠一条细分隔线和信息区分开。
  Widget _buildPosts() {
    final colors = context.colors;
    if (_posts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xxxl),
        child: Center(
          child: Text(
            '还没有发布内容',
            style: AppText.bodySmall.copyWith(color: colors.muted),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.lg),
        Divider(height: 0.5, thickness: 0.5, color: colors.line),
        PostCardList(posts: _posts, shrinkWrap: true, showAuthor: false),
      ],
    );
  }
}

/// 上下渐隐的封面：中间清晰、上下模糊，边缘融进页面底色。
///
/// 小红书那类主页的观感来源：图片不是硬邦邦一块，而是有过渡地「化开」。
/// 实现用同一张图叠两层——模糊层打底、清晰层用渐变蒙版只露中间。
class _EdgeBlurredCover extends StatelessWidget {
  const _EdgeBlurredCover({required this.url, this.blurEdges = true});

  final String url;
  final bool blurEdges;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final raw = url.trim();
    if (raw.isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.soft, colors.paper],
          ),
        ),
      );
    }

    Widget image({double sigma = 0}) {
      final image = CachedNetworkImage(
        imageUrl: mediaThumb(raw, width: 1080, crop: false),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        placeholder: (_, __) => ColoredBox(color: colors.soft),
        errorWidget: (_, __, ___) => ColoredBox(color: colors.soft),
      );
      if (sigma <= 0) return image;
      return ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        // 模糊会吃掉边缘像素，稍微放大避免露出白边。
        child: Transform.scale(scale: 1.12, child: image),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (blurEdges) ...[
          image(sigma: 22),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0, 0.10, 0.30, 0.66, 0.86],
            ).createShader(rect),
            child: image(),
          ),
        ] else
          image(),
        // 底部渐隐到底色，让封面自然过渡到内容区。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.transparent,
                colors.paper.withValues(alpha: 0.85),
                colors.paper,
              ],
              stops: const [0, 0.55, 0.85, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// 带白环的头像，压在封面与内容区之间。
class _RingAvatar extends StatelessWidget {
  const _RingAvatar({required this.url, required this.size});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final raw = url?.trim() ?? '';
    return Semantics(
      button: raw.isNotEmpty,
      label: '查看头像大图',
      child: GestureDetector(
        onTap: raw.isEmpty
            ? null
            : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ImageGalleryPage(imageUrls: [raw]),
                ),
              ),
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: colors.paper,
            shape: BoxShape.circle,
          ),
          child: AppAvatar(url: url, size: size),
        ),
      ),
    );
  }
}

/// AppBar 上的圆形按钮，封面透明时用半透明底衬保证图标永远看得清。
class _CircleAppBarButton extends StatelessWidget {
  const _CircleAppBarButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.translucent = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool translucent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: InkResponse(
          radius: 24,
          onTap: onTap,
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: translucent
                  ? colors.paper.withValues(alpha: 0.82)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: colors.ink),
          ),
        ),
      ),
    );
  }
}

/// 底部面板里的一行操作。
class _SheetTile extends StatelessWidget {
  const _SheetTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = colors.ink;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: AppSpace.md),
            Text(label, style: AppText.body.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}

class _Entry {
  const _Entry(this.label, this.icon, this.onTap);

  final String label;
  final IconData icon;
  final VoidCallback onTap;
}
