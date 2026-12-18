import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/base_entity.dart';
import '../models/comment_model.dart';
import '../services/contact_service.dart';
import '../services/entity_service.dart';
import '../services/comment_service.dart';
import '../services/moderation_service.dart';
import '../services/board_pin_service.dart';
import '../services/my_profile_store.dart';
import '../services/post_cache.dart';
import '../services/profile_cache.dart';
import '../services/share_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app/activity_form_sheets.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_dialog.dart';
import '../widgets/app/app_field.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_sheet.dart';
import '../widgets/app/media_strip.dart';
import '../widgets/app/region_tag.dart';
import '../widgets/app/status_chip.dart';
import '../widgets/comment_input_sheet.dart';
import '../widgets/comment_item.dart';
import '../widgets/post_action_bar.dart';
import '../utils/geo_format.dart';
import '../utils/time_utils.dart';
import 'image_gallery_page.dart';
import 'login_page.dart';
import 'profile_page.dart';
import 'publish_post_page.dart';
import 'video_player_page.dart';
import '../utils/error_text.dart';

class PostDetailPage extends StatefulWidget {
  const PostDetailPage({super.key, required this.postId, this.highlightCommentId});

  final String postId;

  /// 从消息中心点进来时带上：跳到详情页后自动滚到这条评论并高亮。
  ///
  /// 评论可能挂在某个父评论下面（回复），所以按 id 找不到时会退化成
  /// 「只进详情页不定位」，不让用户卡在一个跳转失败的提示上。
  final String? highlightCommentId;

  @override
  State<PostDetailPage> createState() => _PostDetailPageState();
}

class _PostDetailPageState extends State<PostDetailPage> {
  static const List<String> _reportReasons = <String>[
    '广告引流',
    '色情或暴力',
    '辱骂骚扰',
    '虚假内容',
    '其他',
  ];

  final EntityService _entityService = EntityService();
  final CommentService _commentService = CommentService();
  final ModerationService _moderationService = ModerationService();

  BaseEntity? _post;
  List<CommentModel> _comments = <CommentModel>[];
  Map<String, dynamic>? _authorProfile;

  bool _loadingPost = true;
  bool _loadingComments = true;
  bool _commentsError = false;

  bool _joined = false;
  bool _activityBusy = false;
  int _participantCount = 0;
  List<Map<String, dynamic>> _members = <Map<String, dynamic>>[];

  /// 当前用户对这个活动的申请记录（id + status）。
  Map<String, dynamic>? _myRequest;

  bool _deleting = false;

  /// 定位评论用的锚点：每条评论一个 GlobalKey，滚动到它需要真实 context。
  final Map<String, GlobalKey> _commentKeys = <String, GlobalKey>{};
  final ScrollController _scroll = ScrollController();
  bool _scrolledToComment = false;

  bool get _isOwn =>
      _post != null &&
      _post!.userId == Supabase.instance.client.auth.currentUser?.id;

  bool get _isActivity => _post?.entityType.startsWith('activity_') ?? false;

  @override
  void initState() {
    super.initState();
    // 列表里已经取过数据，先用缓存渲染，避免每次点开都闪一屏骨架。
    final cached = PostCache.get(widget.postId);
    if (cached != null) {
      _post = cached;
      _authorProfile = ProfileCache.get(cached.userId);
      _loadingPost = false;
    }
    _loadPost();
    _loadComments();
  }

  Future<void> _loadPost() async {
    try {
      final post = await _entityService.fetchEntity(widget.postId);
      if (!mounted) return;
      if (post == null) {
        setState(() => _loadingPost = false);
        return;
      }
      final profile = await _getAuthorProfile(post.userId);
      if (!mounted) return;
      setState(() {
        _post = post;
        _authorProfile = profile;
        _loadingPost = false;
      });
      PostCache.put(post);
      if (post.entityType.startsWith('activity_')) {
        await _loadActivityState();
      }
    } catch (e) {
      debugPrint('加载内容失败: $e');
      if (mounted) setState(() => _loadingPost = false);
    }
  }

  Future<Map<String, dynamic>> _getAuthorProfile(String userId) async {
    final cached = ProfileCache.get(userId);
    if (cached != null) return cached;
    try {
      final row = await Supabase.instance.client
          .from('user_profiles')
          .select()
          .eq('id', userId)
          .maybeSingle();
      return row ?? <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _loadActivityState() async {
    try {
      final rows = await Supabase.instance.client
          .from('activity_participants')
          .select('user_id, status')
          .eq('entity_id', widget.postId);
      final uid = Supabase.instance.client.auth.currentUser?.id ?? '';
      var joined = false;
      var count = 0;
      for (final row in rows as List) {
        if (row['status'] != 'joined') continue;
        count++;
        if (row['user_id'] == uid) joined = true;
      }
      final request = await _entityService.myActivityRequest(widget.postId);
      final members = await _loadMembers();
      if (!mounted) return;
      setState(() {
        _participantCount = count;
        _joined = joined;
        _myRequest = request;
        _members = members;
      });
    } catch (e) {
      debugPrint('加载报名状态失败: $e');
    }
  }

  /// 活动成员（含手机号可见性由数据库判定）。
  ///
  /// 发起者能看到所有已同意参与者的号码，参与者只能看到发起者的号码，
  /// 未加入时服务端直接返回空列表。
  Future<List<Map<String, dynamic>>> _loadMembers() async {
    if (Supabase.instance.client.auth.currentUser == null) {
      return <Map<String, dynamic>>[];
    }
    try {
      final rows = await Supabase.instance.client.rpc(
        'activity_member_contacts',
        params: {'p_entity_id': widget.postId},
      );
      if (rows is! List) return <Map<String, dynamic>>[];
      return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
    } catch (e) {
      debugPrint('加载活动成员失败: $e');
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _loadComments() async {
    setState(() {
      _loadingComments = true;
      _commentsError = false;
    });
    try {
      final comments = await _commentService.getCommentTree(
        entityId: widget.postId,
      );
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loadingComments = false;
      });
      _scheduleScrollToComment();
    } catch (e) {
      debugPrint('加载评论失败: $e');
      if (!mounted) return;
      setState(() {
        _loadingComments = false;
        _commentsError = true;
      });
    }
  }

  /// 评论渲染完再滚，否则目标还没布局、ensureVisible 拿不到位置。
  void _scheduleScrollToComment() {
    final target = widget.highlightCommentId;
    if (target == null || target.isEmpty || _scrolledToComment) return;
    _scrolledToComment = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = _commentKeys[target];
      final context = key?.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.15,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  int get _commentTotal {
    var total = 0;
    for (final comment in _comments) {
      total += 1 + comment.replies.length;
    }
    return total;
  }

  Future<void> _writeComment({CommentModel? replyTo}) async {
    if (Supabase.instance.client.auth.currentSession == null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (!mounted || Supabase.instance.client.auth.currentSession == null) {
        return;
      }
    }
    if (!mounted) return;
    final created = await showCommentInputSheet(
      context,
      entityId: widget.postId,
      replyTo: replyTo,
    );
    if (created == null) return;
    await _loadComments();
  }

  /// 右上角「更多」：分享 / 举报 / 编辑 / 删除都收在这里，避免一排图标误触。
  ///
  /// 管理员（角色 admin）额外多一组就地处置：删除并通知作者 / 封禁作者 / 置顶，
  /// 不用再回治理中心翻。入口只对管理员显示，权限仍由数据库 RPC 校验。
  Future<void> _openActions() async {
    final post = _post;
    if (post == null) return;
    final isAdmin = MyProfileStore.isAdmin;
    await showAppSheet<void>(
      context,
      title: '帖子操作',
      builder: (sheetContext) => Column(
        children: [
          _DetailAction(
            icon: AppIcons.flag,
            label: '举报',
            onTap: () {
              Navigator.of(sheetContext).pop();
              _report(targetType: 'entity', targetId: widget.postId);
            },
          ),
          if (_isOwn) ...[
            _DetailAction(
              icon: AppIcons.edit,
              label: '编辑',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _editPost();
              },
            ),
            _DetailAction(
              icon: AppIcons.trash,
              label: '删除',
              danger: true,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _deletePost();
              },
            ),
          ],
          if (isAdmin && !_isOwn) ...[
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '管理员操作',
                  style: AppText.caption.copyWith(color: context.colors.muted),
                ),
              ),
            ),
            _DetailAction(
              icon: AppIcons.trash,
              label: '删除并通知作者',
              danger: true,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _adminDeletePost();
              },
            ),
            _DetailAction(
              icon: AppIcons.block,
              label: '封禁作者',
              danger: true,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _adminSuspendAuthor();
              },
            ),
            _DetailAction(
              icon: post.isPinned
                  ? AppIcons.bookmarkFilled
                  : AppIcons.bookmark,
              label: post.isPinned ? '取消置顶' : '置顶到本板块',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _adminTogglePin();
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _adminDeletePost() async {
    final post = _post;
    if (post == null) return;
    final noteController = TextEditingController();
    final confirmed = await showAppConfirm(
      context,
      title: '删除这条帖子？',
      message: '删除后不可恢复，评论与媒体会一并移除，并会通知作者。',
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
      await _moderationService.rejectEntity(
        entityId: post.id,
        note: note.isEmpty ? null : note,
      );
      PostCache.invalidate(post.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已删除并通知作者')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '删除失败'))),
      );
    }
  }

  Future<void> _adminSuspendAuthor() async {
    final post = _post;
    if (post == null) return;
    final authorName = (_authorProfile?['nickname'] as String?)?.trim() ?? '';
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
      await _moderationService.suspendUser(
        userId: post.userId,
        reason: note.isEmpty ? '违反社区规范' : note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已封禁 $name，内容已隐藏')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '封禁失败'))),
      );
    }
  }

  Future<void> _adminTogglePin() async {
    final post = _post;
    if (post == null) return;
    final pinned = post.isPinned;
    final confirmed = await showAppConfirm(
      context,
      title: pinned ? '取消置顶？' : '置顶这条帖子？',
      message: pinned
          ? '取消后帖子会回到信息流，不会被删除。'
          : '置顶后会出现在所属板块顶部的大图区。',
      confirmLabel: pinned ? '取消置顶' : '置顶',
    );
    if (confirmed != true || !mounted) return;
    try {
      await BoardPinService.setPinned(entityId: post.id, pinned: !pinned);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(pinned ? '已取消置顶' : '已置顶到本板块')),
      );
      await _loadPost();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '置顶失败'))),
      );
    }
  }

  Future<void> _editPost() async {
    final post = _post;
    if (post == null) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PublishPostPage(initialPost: post)),
    );
    if (saved == true && mounted) {
      setState(() => _loadingPost = true);
      await _loadPost();
    }
  }

  Future<void> _deletePost() async {
    if (_deleting) return;
    final confirmed = await showAppConfirm(
      context,
      title: '删除这条内容？',
      message: '删除后不可恢复，评论与媒体会一并移除。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    setState(() => _deleting = true);
    try {
      await _entityService.deleteEntity(widget.postId);
      PostCache.invalidate(widget.postId);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已删除')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '删除失败'))),
      );
    }
  }

  Future<void> _report({
    required String targetType,
    required String targetId,
  }) async {
    if (Supabase.instance.client.auth.currentSession == null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (!mounted || Supabase.instance.client.auth.currentSession == null) {
        return;
      }
    }
    if (!mounted) return;

    final detailsController = TextEditingController();
    String reason = _reportReasons.first;
    final submitted = await showAppSheet<bool>(
      context,
      title: targetType == 'entity' ? '举报内容' : '举报评论',
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setLocalState) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(
              label: '举报原因',
              requiredMark: true,
              child: AppDropdown<String>(
                options: [
                  for (final item in _reportReasons)
                    AppOption<String>(item, item),
                ],
                value: reason,
                onChanged: (value) =>
                    setLocalState(() => reason = value ?? _reportReasons.first),
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            AppField(
              label: '补充说明',
              note: '可选',
              child: AppTextField(
                controller: detailsController,
                hint: '描述具体问题，帮助管理员判断',
                minLines: 3,
                maxLines: 5,
              ),
            ),
            const SizedBox(height: AppSpace.xl),
            AppButton(
              label: '提交举报',
              expand: true,
              onPressed: () => Navigator.pop(sheetContext, true),
            ),
          ],
        ),
      ),
    );
    final details = detailsController.text.trim();
    detailsController.dispose();
    if (submitted != true || !mounted) return;

    try {
      await _moderationService.report(
        targetType: targetType,
        targetId: targetId,
        reason: reason,
        details: details.isEmpty ? null : details,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('举报已提交')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('举报失败：${_reportMessage(e)}')));
    }
  }

  String _reportMessage(Object error) {
    final text = error.toString();
    if (text.contains('不能举报自己的内容')) return '不能举报自己的内容';
    if (text.contains('举报目标不存在')) return '该内容已不存在';
    if (text.contains('操作过于频繁')) return '提交过于频繁，请稍后再试';
    if (text.contains('23505')) return '你已经提交过类似举报';
    return '请稍后再试';
  }

  /// 申请参与：先补手机号 -> 二次确认 -> 提交申请。
  Future<void> _requestJoin() async {
    if (_activityBusy) return;
    if (Supabase.instance.client.auth.currentSession == null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      return;
    }

    var phone = await ContactService().loadMine();
    if (!mounted) return;
    if (phone == null) {
      phone = await showPhoneSheet(
        context,
        title: '填写手机号',
        hint: '参与活动需要手机号，对方同意后你们可以互相联系。',
      );
      if (phone == null) return;
    }

    if (!mounted) return;
    final confirmed = await showAppConfirm(
      context,
      title: '申请参与这个活动？',
      message:
          '你的手机号 ${ContactService.mask(phone!)} 会提供给发起者，方便你们碰头。'
          '对方同意后你也能看到对方的号码。',
      cancelLabel: '再想想',
      confirmLabel: '申请',
    );
    if (confirmed != true) return;

    setState(() => _activityBusy = true);
    try {
      await _entityService.requestJoinActivity(widget.postId);
      await _loadActivityState();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已发送参与申请，等对方确认')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_joinMessage(e))));
    } finally {
      if (mounted) setState(() => _activityBusy = false);
    }
  }

  Future<void> _cancelJoin() async {
    if (_activityBusy) return;
    setState(() => _activityBusy = true);
    try {
      await _entityService.cancelActivityRequest(widget.postId);
      await _loadActivityState();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已取消，人数已释放')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_joinMessage(e))));
    } finally {
      if (mounted) setState(() => _activityBusy = false);
    }
  }

  /// 查看对方手机号：申请人需被同意，发起者随时可看。
  Future<void> _showContact() async {
    final requestId = _myRequest?['id']?.toString();
    if (requestId == null || requestId.isEmpty) return;
    try {
      final phone = await _entityService.activityContact(requestId);
      if (!mounted) return;
      await showAppInfo(
        context,
        title: '联系电话',
        child: SelectableText(
          phone,
          style: AppText.pageTitle.copyWith(color: context.colors.ink),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: '暂时拿不到手机号'))),
      );
    }
  }

  String _joinMessage(Object error) {
    final text = error.toString();
    if (text.contains('人数已满')) return '活动人数已满';
    if (text.contains('活动已开始')) return '活动已开始';
    if (text.contains('手机号')) return '请先填写手机号';
    if (text.contains('自己')) return '这是你自己发起的活动';
    if (text.contains('不在招募状态')) return '活动当前不在招募中';
    if (text.contains('请先登录')) return '请先登录后报名';
    return '请稍后再试';
  }

  void _openProfile(String userId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isActivity ? '活动详情' : '帖子详情'),
        actions: [
          Semantics(
            button: true,
            label: '更多操作',
            child: IconButton(
              tooltip: '更多操作',
              onPressed: _deleting ? null : _openActions,
              icon: const Icon(AppIcons.more),
            ),
          ),
        ],
      ),
      body: _buildBody(),
      bottomNavigationBar: _post == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  AppSpace.sm,
                  AppSpace.lg,
                  AppSpace.md,
                ),
                child: _CommentEntryBar(onTap: _writeComment),
              ),
            ),
    );
  }

  Widget _buildBody() {
    if (_loadingPost) {
      return const Center(child: CircularProgressIndicator());
    }
    final post = _post;
    if (post == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('内容不存在或已被删除'),
            const SizedBox(height: AppSpace.lg),
            AppButton(
              label: '返回',
              variant: AppButtonVariant.outline,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      );
    }

    final colors = context.colors;
    final nickname = (_authorProfile?['nickname'] as String?)?.trim();
    final avatarUrl = _authorProfile?['avatar_url'] as String?;

    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.md,
        AppSpace.xl,
        AppSpace.xl,
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              label: '查看作者主页',
              child: GestureDetector(
                onTap: () => _openProfile(post.userId),
                child: AppAvatar(url: avatarUrl, size: AppSize.avatar),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _openProfile(post.userId),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            (nickname == null || nickname.isEmpty)
                                ? '雪友'
                                : nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title.copyWith(color: colors.ink),
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(
                          TimeUtils.formatRelativeTime(post.createdAt),
                          style: AppText.meta.copyWith(color: colors.muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.xs),
                    RegionTag(
                      region: _authorProfile?['resident_region'] as String?,
                      resort: _authorProfile?['resident_resort'] as String?,
                      plain: true,
                      compact: true,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xxl),
        if (post.isPendingReview) ...[
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.soft,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.line),
                ),
                child: Text(
                  '审核中',
                  style: AppText.caption.copyWith(
                    color: colors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '通过审核后其他人才能看到',
                  style: AppText.caption.copyWith(color: colors.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
        ],
        Text(post.title, style: AppText.display.copyWith(color: colors.ink)),
        if ((post.content ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.md),
          Text(
            post.content!.trim(),
            style: AppText.body.copyWith(color: colors.ink),
          ),
        ],
        if (post.media.isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          MediaStrip(
            media: post.media,
            height: 300,
            itemWidthFactor: 0.96,
            onOpenImage: (urls, index) => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ImageGalleryPage(imageUrls: urls, initialIndex: index),
              ),
            ),
            onOpenVideo: (media) => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VideoPlayerPage(url: media.url),
              ),
            ),
          ),
        ],
        if (_isActivity) ...[
          const SizedBox(height: AppSpace.xl),
          _buildActivityCard(post),
        ],
        const SizedBox(height: AppSpace.md),
        PostActionBar(
          postId: widget.postId,
          onShare: () {
            final post = _post;
            if (post == null) return;
            ShareService.shareEntity(context, post);
          },
        ),
        const SizedBox(height: AppSpace.sm),
        Divider(color: colors.line, height: 1),
        const SizedBox(height: AppSpace.lg),
        Text(
          '评论 ($_commentTotal)',
          style: AppText.title.copyWith(color: colors.ink),
        ),
        const SizedBox(height: AppSpace.sm),
        if (_loadingComments)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_commentsError)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
            child: Column(
              children: [
                Text(
                  '评论加载失败',
                  style: AppText.bodySmall.copyWith(color: colors.muted),
                ),
                const SizedBox(height: AppSpace.md),
                AppButton(
                  label: '重试',
                  variant: AppButtonVariant.outline,
                  dense: true,
                  onPressed: _loadComments,
                ),
              ],
            ),
          )
        else if (_comments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Center(
              child: Text(
                '还没有评论',
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
            ),
          )
        else
          for (final comment in _comments) _keyedComment(comment),
      ],
    );
  }

  /// 给每条顶层评论挂一个稳定的 GlobalKey，供消息中心跳转时定位。
  ///
  /// 回复渲染在父评论内部，所以目标若是回复，锚点用父评论——
  /// 滚动到父评论时回复就在正下方；高亮由 CommentItem 往下透传。
  Widget _keyedComment(CommentModel comment) {
    final target = widget.highlightCommentId;
    final isTarget = target != null &&
        (comment.id == target ||
            comment.replies.any((reply) => reply.id == target));
    final key = _commentKeys.putIfAbsent(comment.id, () => GlobalKey());
    return KeyedSubtree(
      key: key,
      child: CommentItem(
        comment: comment,
        highlighted: isTarget && comment.id == target,
        highlightReplyId: target,
        onReplyPressed: () => _writeComment(replyTo: comment),
        onDeleted: (_) => _loadComments(),
        onChanged: _loadComments,
        onAuthorTap: _openProfile,
        onReportPressed: () =>
            _report(targetType: 'comment', targetId: comment.id),
      ),
    );
  }

  Widget _buildActivityCard(BaseEntity post) {
    final colors = context.colors;
    final extra = post.extraData;
    final region = extra['region_id']?.toString().trim() ?? '';
    final resort = extra['resort_id']?.toString().trim() ?? '';
    final place = shortRegionLabel(region: region, resort: resort);
    final startRaw = extra['start_at']?.toString() ?? '';
    final maxRaw = extra['max_participants']?.toString() ?? '';
    final status = extra['activity_status']?.toString() ?? 'recruiting';

    final startAt = DateTime.tryParse(startRaw);
    final maxParticipants = int.tryParse(maxRaw);
    final now = DateTime.now();

    final ended = status == 'ended' || status == 'cancelled';
    final started = startAt != null && startAt.isBefore(now);
    final isFull =
        status == 'full' ||
        (maxParticipants != null && _participantCount >= maxParticipants);

    final requestStatus = _myRequest?['status']?.toString() ?? '';
    final pending = requestStatus == 'pending';
    final accepted = requestStatus == 'accepted';
    final declined = requestStatus == 'declined';

    late final String actionLabel;
    late final bool canAct;
    late final VoidCallback onAction;
    if (_isOwn) {
      actionLabel = '我发起的活动';
      canAct = false;
      onAction = () {};
    } else if (accepted) {
      actionLabel = '取消参加';
      canAct = !ended && !started;
      onAction = _cancelJoin;
    } else if (pending) {
      actionLabel = '已申请，等对方确认';
      canAct = false;
      onAction = () {};
    } else if (ended || started) {
      actionLabel = started ? '活动已开始' : '活动已结束';
      canAct = false;
      onAction = () {};
    } else if (isFull) {
      actionLabel = '已满员';
      canAct = false;
      onAction = () {};
    } else {
      actionLabel = declined ? '再申请一次' : '申请参与';
      canAct = true;
      onAction = _requestJoin;
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: colors.line),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ActivityStatusChip(status: status),
              const Spacer(),
              if (place.isNotEmpty)
                Flexible(
                  child: Text(
                    place,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.meta.copyWith(color: colors.muted),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          _InfoRow(
            label: '开始时间',
            value: startRaw.isEmpty ? '未设置' : _prettyDate(startRaw),
          ),
          const SizedBox(height: AppSpace.md),
          _InfoRow(
            label: '参与人数',
            value: maxParticipants == null
                ? '$_participantCount 人'
                : '$_participantCount / $maxParticipants 人',
          ),
          if (pending) ...[
            const SizedBox(height: AppSpace.md),
            _InfoRow(label: '我的申请', value: '已发送，等对方处理'),
          ],
          if (declined) ...[
            const SizedBox(height: AppSpace.md),
            _InfoRow(label: '我的申请', value: '对方婉拒了，可以再申请一次'),
          ],
          if (_members.isNotEmpty) ...[
            const SizedBox(height: AppSpace.lg),
            Divider(height: 1, color: colors.line),
            const SizedBox(height: AppSpace.md),
            _buildMemberList(),
          ],
          const SizedBox(height: AppSpace.xl),
          AppButton(
            label: actionLabel,
            expand: true,
            icon: accepted ? AppIcons.close : AppIcons.group,
            loading: _activityBusy,
            variant: canAct ? AppButtonVariant.solid : AppButtonVariant.outline,
            onPressed: canAct ? onAction : null,
          ),
          if (pending && !_isOwn) ...[
            const SizedBox(height: AppSpace.sm),
            Center(
              child: TextButton(
                onPressed: _activityBusy ? null : _cancelJoin,
                child: const Text('撤回申请'),
              ),
            ),
          ],
          if (accepted) ...[
            const SizedBox(height: AppSpace.sm),
            AppButton(
              label: '查看对方手机号',
              expand: true,
              variant: AppButtonVariant.outline,
              icon: AppIcons.person,
              onPressed: _showContact,
            ),
          ],
        ],
      ),
    );
  }

  /// 成员头像 + 昵称 + 可见的手机号。点头像进主页。
  Widget _buildMemberList() {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('参与者', style: AppText.meta.copyWith(color: colors.muted)),
        const SizedBox(height: AppSpace.sm),
        for (final member in _members)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.sm),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ProfilePage(userId: member['user_id'] as String),
                ),
              ),
              child: Row(
                children: [
                  AppAvatar(
                    url: member['avatar_url'] as String?,
                    size: 32,
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Flexible(
                    child: Text(
                      (member['nickname'] as String?)?.trim().isNotEmpty == true
                          ? member['nickname'] as String
                          : '雪友',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodySmall.copyWith(color: colors.ink),
                    ),
                  ),
                  if (member['is_organiser'] == true) ...[
                    const SizedBox(width: AppSpace.xs),
                    Text(
                      '发起者',
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                  ],
                  const Spacer(),
                  if ((member['phone'] as String?)?.isNotEmpty == true)
                    SelectableText(
                      member['phone'] as String,
                      style: AppText.caption.copyWith(color: colors.muted),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _prettyDate(String raw) {    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: AppText.bodySmall.copyWith(color: colors.muted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: AppText.bodySmall.copyWith(color: colors.ink),
          ),
        ),
      ],
    );
  }
}

class _CommentEntryBar extends StatelessWidget {
  const _CommentEntryBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: '写评论',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          decoration: BoxDecoration(
            color: colors.soft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            children: [
              Icon(AppIcons.comment, size: 18, color: colors.muted),
              const SizedBox(width: AppSpace.sm),
              Text('写评论…', style: AppText.body.copyWith(color: colors.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailAction extends StatelessWidget {
  const _DetailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = danger ? colors.danger : colors.ink;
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
