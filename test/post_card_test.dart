import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/base_entity.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/utils/time_utils.dart';
import 'package:snow_fish/widgets/app/app_avatar.dart';
import 'package:snow_fish/widgets/post_card.dart';

BaseEntity _post({Map<String, dynamic> extraData = const {}}) {
  return BaseEntity(
    id: 'p1',
    userId: 'u1',
    entityType: 'post',
    title: '第一次去崇礼滑雪',
    content: '需要准备什么？',
    createdAt: DateTime.now(),
    extraData: extraData,
  );
}

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('帖子卡片的发布地点跟在作者名后面展示区县·雪场', (tester) async {
    await tester.pumpWidget(
      _wrap(
        PostCard(
          post: _post(
            extraData: {'region_id': '河北·张家口·崇礼区', 'resort_id': '富龙滑雪场'},
          ),
          authorName: '爱滑雪的小老鼠',
        ),
      ),
    );

    // 地点和名字、时间在同一个 Text.rich 里，需要 findRichText 才能匹配到。
    expect(find.textContaining('崇礼区·富龙', findRichText: true), findsOneWidget);
  });

  testWidgets('老帖子没有发布地点时回退到作者常驻地区', (tester) async {
    await tester.pumpWidget(
      _wrap(
        PostCard(
          post: _post(),
          authorName: 'zch',
          region: '北京·北京市·延庆区',
          resort: '云顶滑雪场',
        ),
      ),
    );

    expect(find.textContaining('延庆区·云顶', findRichText: true), findsOneWidget);
  });

  testWidgets('不显示作者时不再展示发布地点', (tester) async {
    await tester.pumpWidget(
      _wrap(
        PostCard(
          post: _post(
            extraData: {'region_id': '河北·张家口·崇礼区', 'resort_id': '富龙滑雪场'},
          ),
          showAuthor: false,
        ),
      ),
    );

    expect(find.textContaining('崇礼区·富龙', findRichText: true), findsNothing);
  });

  testWidgets('标题与正文都会展示，不做简化行', (tester) async {
    await tester.pumpWidget(_wrap(PostCard(post: _post(), authorName: 'zch')));

    expect(find.text('第一次去崇礼滑雪'), findsOneWidget);
    expect(find.text('需要准备什么？'), findsOneWidget);
  });

  testWidgets('点头像和昵称进作者主页，点头部其它位置进帖子详情', (tester) async {
    var profile = 0;
    var detail = 0;
    final post = _post();
    await tester.pumpWidget(
      _wrap(
        PostCard(
          post: post,
          authorName: 'zch',
          region: '河北·张家口·崇礼区',
          resort: '富龙滑雪场',
          onOpenProfile: () => profile++,
          onOpenDetail: () => detail++,
        ),
      ),
    );

    await tester.tap(find.byType(AppAvatar));
    await tester.tap(find.text('zch'));
    expect(profile, 2);
    expect(detail, 0);

    // 昵称右边的时间、地点以前也会跳主页，现在归帖子详情。
    await tester.tap(find.text(TimeUtils.formatRelativeTime(post.createdAt)));
    expect(detail, 1);
    expect(profile, 2);

    await tester.tap(find.textContaining('崇礼区·富龙'));
    expect(detail, 2);
    expect(profile, 2);

    await tester.tap(find.text('需要准备什么？'));
    expect(detail, 3);
    expect(profile, 2);
  });

  testWidgets('待审核的帖子只打一个「审核中」标记', (tester) async {
    await tester.pumpWidget(
      _wrap(
        PostCard(
          post: _post().copyWith(moderationStatus: 'pending'),
          authorName: 'zch',
        ),
      ),
    );

    expect(find.text('审核中'), findsOneWidget);
  });

  testWidgets('正常帖子不显示审核中', (tester) async {
    await tester.pumpWidget(_wrap(PostCard(post: _post(), authorName: 'zch')));

    expect(find.text('审核中'), findsNothing);
  });

  test('BaseEntity 解析 moderation_status，缺省按 visible 处理', () {
    const base = {
      'id': 'p1',
      'user_id': 'u1',
      'entity_type': 'post',
      'title': 't',
    };
    expect(BaseEntity.fromJson(base).moderationStatus, 'visible');
    expect(
      BaseEntity.fromJson({...base, 'moderation_status': 'pending'})
          .isPendingReview,
      isTrue,
    );
  });

  test('BaseEntity 解析 pin_section，用于管理员置顶/取消置顶菜单', () {
    const base = {
      'id': 'p1',
      'user_id': 'u1',
      'entity_type': 'post',
      'title': 't',
    };
    expect(BaseEntity.fromJson(base).isPinned, isFalse);
    final pinned = BaseEntity.fromJson({...base, 'pin_section': 'sk'});
    expect(pinned.isPinned, isTrue);
    expect(pinned.pinSection, 'sk');
  });
}
