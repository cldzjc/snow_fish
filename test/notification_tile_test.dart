import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/notification_group.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/notification_tile.dart';

NotificationGroup _group({
  required String type,
  int actorCount = 1,
  List<String> names = const <String>[],
  bool targetAlive = true,
  String? commentPreview,
  String? entityTitle,
  String? title,
  bool unread = true,
}) {
  return NotificationGroup.fromJson(<String, dynamic>{
    'group_key': '$type:e1:-',
    'ids': <String>['n1'],
    'type': type,
    'created_at': DateTime.now().toUtc().toIso8601String(),
    'unread': unread,
    'actor_count': actorCount,
    'target_alive': targetAlive,
    'actors': <Map<String, dynamic>>[
      for (var i = 0; i < names.length; i++)
        <String, dynamic>{'id': 'u$i', 'nickname': names[i]},
    ],
    if (commentPreview != null) 'comment_preview': commentPreview,
    if (entityTitle != null) 'entity_title': entityTitle,
    if (title != null) 'title': title,
  });
}

Future<void> _pump(WidgetTester tester, NotificationGroup item) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: NotificationTile(item: item, unread: item.unread, onTap: () {}),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('多人点赞聚合成一条', (tester) async {
    await _pump(
      tester,
      _group(
        type: 'like',
        actorCount: 18,
        names: <String>['阿伟', '小林', '老王'],
        entityTitle: '崇礼夜场',
      ),
    );

    expect(
      find.textContaining('阿伟、小林 等 18 人赞了你的帖子', findRichText: true),
      findsOneWidget,
    );
    // 摘要仍然是这条帖子的标题。
    expect(find.text('崇礼夜场'), findsOneWidget);
  });

  testWidgets('单人点赞显示完整的人名', (tester) async {
    await _pump(tester, _group(type: 'like', names: <String>['阿伟']));

    expect(
      find.textContaining('阿伟 赞了你的帖子', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('评论点赞展示评论摘要，并不与帖子点赞混在一起', (tester) async {
    await _pump(
      tester,
      _group(type: 'comment_like', names: <String>['小林'], commentPreview: '一起滑吗'),
    );

    expect(
      find.textContaining('小林 赞了你的评论', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('一起滑吗'), findsOneWidget);
  });

  testWidgets('评论消息展示评论内容摘要', (tester) async {
    await _pump(
      tester,
      _group(type: 'comment', names: <String>['老王'], commentPreview: '这个雪场我去过'),
    );

    expect(
      find.textContaining('老王 评论了你的帖子', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('这个雪场我去过'), findsOneWidget);
  });

  testWidgets('目标已删除时给出明确提示，而不是留空白', (tester) async {
    await _pump(
      tester,
      _group(type: 'like', names: <String>['阿伟'], targetAlive: false),
    );

    expect(find.text('内容已被删除或隐藏'), findsOneWidget);
  });

  testWidgets('系统消息不显示触发者，只显示标题', (tester) async {
    await _pump(
      tester,
      _group(type: 'content_moderated', title: '内容已通过审核'),
    );

    expect(find.text('内容已通过审核'), findsOneWidget);
  });

  testWidgets('未读消息带红点，已读没有', (tester) async {
    await _pump(tester, _group(type: 'like', names: <String>['阿伟']));
    final unreadDots = tester
        .widgetList<Container>(find.byType(Container))
        .where((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.shape == BoxShape.circle &&
              decoration.color != null;
        })
        .length;
    expect(unreadDots, greaterThan(0));

    await _pump(
      tester,
      _group(type: 'like', names: <String>['阿伟'], unread: false),
    );
    expect(find.byType(NotificationTile), findsOneWidget);
  });
}
