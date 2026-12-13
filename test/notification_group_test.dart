import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/notification_group.dart';

NotificationGroup _group(Map<String, dynamic> overrides) {
  return NotificationGroup.fromJson(<String, dynamic>{
    'group_key': 'like:e1:-',
    'ids': <String>['n1'],
    'type': 'like',
    'created_at': '2026-12-13T07:00:00Z',
    'unread': true,
    'actor_count': 1,
    'target_alive': true,
    'actors': <Map<String, dynamic>>[
      <String, dynamic>{'id': 'u1', 'nickname': '阿伟', 'avatar_url': null},
    ],
    ...overrides,
  });
}

void main() {
  group('消息分类', () {
    test('全部不过滤，其它分类传对应值', () {
      expect(NotificationCategory.all.filter, isNull);
      expect(NotificationCategory.interaction.filter, 'interaction');
      expect(NotificationCategory.official.filter, 'official');
      expect(NotificationCategory.system.filter, 'system');
    });

    test('四个分类的展示名固定为 全部/互动/官方/系统', () {
      expect(
        NotificationCategory.values.map((c) => c.label).toList(),
        <String>['全部', '互动', '官方', '系统'],
      );
    });
  });

  group('消息聚合解析', () {
    test('解析 RPC 字段', () {
      final group = _group(<String, dynamic>{
        'entity_id': 'e1',
        'comment_id': 'c1',
        'entity_title': '崇礼夜场',
        'comment_preview': '一起滑吗',
      });

      expect(group.type, 'like');
      expect(group.isLike, isTrue);
      expect(group.unread, isTrue);
      expect(group.targetAlive, isTrue);
      expect(group.latestActorName, '阿伟');
      expect(group.entityTitle, '崇礼夜场');
      expect(group.commentPreview, '一起滑吗');
      expect(group.ids, <String>['n1']);
    });

    test('多人点赞视为聚合，单人不聚合', () {
      expect(_group(<String, dynamic>{'actor_count': 1}).aggregated, isFalse);
      expect(
        _group(<String, dynamic>{
          'actor_count': 18,
          'actors': <Map<String, dynamic>>[
            <String, dynamic>{'id': 'u1', 'nickname': '阿伟'},
            <String, dynamic>{'id': 'u2', 'nickname': '小林'},
          ],
        }).aggregated,
        isTrue,
      );
    });

    test('评论类消息即使 actor_count 大于 1 也不聚合', () {
      // 评论带着具体内容，合并成一条就读不懂了。
      final comment = _group(<String, dynamic>{
        'type': 'comment',
        'actor_count': 3,
      });
      expect(comment.aggregated, isFalse);
    });

    test('空字符串字段归一成 null，避免界面出现空白行', () {
      final group = _group(<String, dynamic>{
        'entity_title': '   ',
        'comment_preview': '',
        'entity_id': '',
      });
      expect(group.entityTitle, isNull);
      expect(group.commentPreview, isNull);
      expect(group.entityId, isNull);
    });

    test('缺少昵称时兜底成「雪友」', () {
      final group = _group(<String, dynamic>{
        'actors': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'u1', 'nickname': ''},
        ],
      });
      expect(group.latestActorName, '雪友');
    });

    test('目标已删除时 target_alive 为 false', () {
      final group = _group(<String, dynamic>{'target_alive': false});
      expect(group.targetAlive, isFalse);
    });
  });
}
