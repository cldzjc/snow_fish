import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/base_entity.dart';
import '../models/user_profile.dart';
import '../services/entity_service.dart';
import '../services/moderation_service.dart';
import '../services/my_profile_store.dart';
import '../services/profile_cache.dart';
import '../services/profile_sync_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../utils/media_url.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_sheet.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/post_card_list.dart';
import 'edit_profile_page.dart';
import 'image_gallery_page.dart';
import 'login_page.dart';
import 'my_content_page.dart';
import 'settings_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.userId});

  final String? userId;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage>
    with SingleTickerProviderStateMixin {
  final SupabaseClient _client = Supabase.instance.client;
  final EntityService _entityService = EntityService();
  final ModerationService _moderationService = ModerationService();

  UserProfile? _profile;
  List<BaseEntity> _posts = <BaseEntity>[];
  bool _loading = true;
  String? _error;

  /// 主页内的分栏：自己看得到帖子/活动/评论/收藏，别人只看得到帖子。
  late final List<String> _tabLabels = _isOwn
      ? const ['帖子', '活动', '评论', '收藏']
      : const ['帖子'];
  late final TabController _tabController = TabController(
    length: _tabLabels.length,
    vsync: this,
  );

  String? get _targetUserId => widget.userId ?? _client.auth.currentUser?.id;

  bool get _isOwn =>
      widget.userId == null || widget.userId == _client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    MyProfileStore.changedTick.addListener(_onProfileChanged);
    // 上次进来时拿到的资料先顶上，避免每次进主页都闪一下骨架屏。
    final cached = _targetUserId == null
        ? null
        : ProfileCache.get(_targetUserId!);
    if (cached != null) {
      _profile = UserProfile.fromJson(Map<String, dynamic>.from(cached));
      _loading = false;
    }
    _load(showSkeleton: _profile == null);
  }

  @override
  void dispose() {
    MyProfileStore.changedTick.removeListener(_onProfileChanged);
    _tabController.dispose();
    super.dispose();
  }

  /// 自己的资料在别处被改过（例如首页切换了常驻地点），这里补齐。
  void _onProfileChanged() {
    if (!mounted || !_isOwn) return;
    _load(showSkeleton: false);
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _profile = null;
      _posts = <BaseEntity>[];
      _load();
    }
  }

  Future<void> _load({bool showSkeleton = true}) async {
    final userId = _targetUserId;
    if (userId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    // 下拉刷新时不把已有内容换成骨架屏：那是「像把缓存清了重载」的观感来源。
    // 只有首次进入（或换了用户）才显示骨架。
    if (showSkeleton) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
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
      // 顺手写进共享缓存，别的页面也能立刻用上这份资料。
      if (profileRow != null) {
        ProfileCache.prime({
          userId: Map<String, dynamic>.from(profileRow),
        });
      }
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
    if (updated == true) await _load(showSkeleton: false);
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


  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: colors.paper,
        centerTitle: true,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(AppIcons.back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(_isOwn ? '我的主页' : '个人主页'),
        actions: [
          if (_isOwn)
            IconButton(
              tooltip: '设置',
              icon: const Icon(AppIcons.settingsGear),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
            ),
          if (!_isOwn)
            IconButton(
              tooltip: '更多操作',
              icon: const Icon(AppIcons.more),
              onPressed: _openOtherMenu,
            ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: _buildBody(),
    );
  }

  /// 别人主页右上角的更多菜单：举报具体内容 / 拉黑。
  Future<void> _openOtherMenu() async {
    await showAppSheet<void>(
      context,
      title: '更多操作',
      builder: (sheetContext) => Column(
        children: [
          _SheetTile(
            icon: AppIcons.flag,
            label: '举报内容',
            onTap: () {
              Navigator.of(sheetContext).pop();
              _reportHint();
            },
          ),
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

    // 头图随内容滚走，分栏吸顶，每个栏内容各自滚动——和 Figma 稿一致。
    return NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        SliverToBoxAdapter(child: _buildHeader()),
        SliverPersistentHeader(
          pinned: true,
          delegate: _ProfileTabBarDelegate(
            height: 46,
            child: _ProfileTabBar(
              labels: _tabLabels,
              controller: _tabController,
            ),
          ),
        ),
      ],
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildPostsTab(),
          if (_isOwn) ...[
            const MyContentPage(
              kind: MyContentKind.activities,
              embedded: true,
            ),
            const MyContentPage(kind: MyContentKind.comments, embedded: true),
            const MyContentPage(kind: MyContentKind.favorites, embedded: true),
          ],
        ],
      ),
    );
  }

  /// 头部：加高的封面（底部渐进模糊 + 渐黑）、右下角头像、大号昵称、签名、地点。
  ///
  /// 封面高度用 [AppSize.profileCover]，下沿正好落在昵称上方，
  /// 中间清晰、靠下越来越模糊并压暗，边缘再化进页面底色。
  Widget _buildHeader() {
    final colors = context.colors;
    final profile = _profile;
    final name = (profile?.nickname?.trim().isNotEmpty ?? false)
        ? profile!.nickname!.trim()
        : '雪友';
    final bio = profile?.bio?.trim() ?? '';
    final cover = profile?.backgroundUrl?.trim() ?? '';
    const coverHeight = AppSize.profileCover;
    const avatarSize = 74.0;
    const overlap = 30.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.sm,
            AppSpace.lg,
            0,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                onTap: cover.isEmpty ? null : () => _openFullImage(cover),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: coverHeight,
                    width: double.infinity,
                    child: _ProfileCover(url: cover),
                  ),
                ),
              ),
              Positioned(
                right: AppSpace.md,
                bottom: -overlap,
                child: _RingAvatar(url: profile?.avatarUrl, size: avatarSize),
              ),
            ],
          ),
        ),
        const SizedBox(height: overlap + AppSpace.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: AppText.display.copyWith(
                  color: colors.ink,
                  fontSize: 28,
                ),
              ),
              if (bio.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  bio,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodySmall.copyWith(
                    color: colors.ink,
                    height: 1.55,
                  ),
                ),
              ],
              if (_regionText.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(AppIcons.place, size: 14, color: colors.muted),
                    const SizedBox(width: 4),
                    Text(
                      _regionText,
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpace.lg),
              if (_isOwn) _SoftButton(label: '编辑资料', onTap: _editProfile),
              if (_isOwn) const SizedBox(height: AppSpace.lg),
            ],
          ),
        ),
      ],
    );
  }

  String get _regionText {
    final region = _profile?.residentRegion?.trim() ?? '';
    final resort = _profile?.residentResort?.trim() ?? '';
    final parts = <String>[
      if (region.isNotEmpty) region.split('·').last.trim(),
      if (resort.isNotEmpty) resort,
    ];
    return parts.join('·');
  }

  void _reportHint() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('请在该雪友的内容里举报具体帖子')));
  }

  /// 「帖子」栏：直接是完整的帖子卡片（含作者行）。
  Widget _buildPostsTab() {
    return RefreshIndicator(
      onRefresh: () => _load(showSkeleton: false),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 100),
        children: [
          if (_posts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xxxl),
              child: Center(
                child: Text(
                  '还没有发布内容',
                  style: AppText.bodySmall.copyWith(
                    color: context.colors.muted,
                  ),
                ),
              ),
            )
          else
            // 自己在主页也要看到完整的卡片（头像 + 昵称 + 地点），
            // 「帖子」栏和首页信息流保持同一套呈现。
            PostCardList(posts: _posts, shrinkWrap: true),
        ],
      ),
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


/// 加高的主页封面：中间清晰，往下越来越模糊，底部压暗再化进页面底色。
///
/// 做法是同一张图叠两层——整张模糊层打底，清晰层用竖向渐变蒙版只露上半段；
/// 最后压一层「透明 → 黑 → 页面底色」的渐变，得到渐进模糊 + 底部渐黑的效果。
class _ProfileCover extends StatelessWidget {
  const _ProfileCover({required this.url});

  final String url;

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
            colors: [colors.soft, colors.line],
          ),
        ),
      );
    }

    Widget layer({double sigma = 0}) {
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
        // 模糊会吃掉边缘像素，放大一点避免露白边。
        child: Transform.scale(scale: 1.15, child: image),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        layer(sigma: 18),
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0, 0.42, 0.88],
          ).createShader(rect),
          child: layer(),
        ),
        // 底部渐黑，最后一小段化进页面底色，不会留一条生硬的边。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.transparent,
                Colors.black.withValues(alpha: 0.22),
                Colors.black.withValues(alpha: 0.34),
                colors.paper.withValues(alpha: 0.92),
                colors.paper,
              ],
              stops: const [0, 0.38, 0.62, 0.80, 0.94, 1],
            ),
          ),
        ),
      ],
    );
  }
}
/// 个人主页的分栏：四等分居中，选中项下方一条下划线。
///
/// 参考用户给的稿子：四个分栏铺满整宽、文字各自居中，
/// 选中项下方一条约 30 宽的下划线。
class _ProfileTabBar extends StatelessWidget {
  const _ProfileTabBar({required this.labels, required this.controller});

  final List<String> labels;
  final TabController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return Container(
          color: colors.paper,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 45,
                child: Row(
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      Expanded(
                        child: _TabLabel(
                          label: labels[i],
                          selected: controller.index == i,
                          onTap: () => controller.animateTo(i),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 0.5, thickness: 0.5, color: colors.line),
            ],
          ),
        );
      },
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({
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
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: AppText.bodySmall.copyWith(
                color: selected ? colors.ink : colors.muted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 7),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              height: 2.5,
              width: selected ? 30 : 0,
              decoration: BoxDecoration(
                color: colors.ink,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 把分栏固定到顶部所需的 delegate。
class _ProfileTabBarDelegate extends SliverPersistentHeaderDelegate {
  _ProfileTabBarDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox(height: height, child: child);
  }

  @override
  bool shouldRebuild(_ProfileTabBarDelegate oldDelegate) =>
      oldDelegate.child != child || oldDelegate.height != height;
}

/// 浅灰底的主按钮（Figma 里的「编辑资料」）。
class _SoftButton extends StatelessWidget {
  const _SoftButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.soft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: AppText.bodySmall.copyWith(
              color: colors.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
