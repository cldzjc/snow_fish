import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/notification_group.dart';

/// 消息中心的数据访问。
///
/// 列表走聚合 RPC：一次往返拿到「谁、做了什么、目标标题/封面、评论摘要、是否还能打开」，
/// 不再逐条查作者和帖子（那是消息页卡顿的老原因）。
class NotificationService {
  NotificationService._();

  static final SupabaseClient _client = Supabase.instance.client;

  /// 分页读取。聚合在数据库侧完成，[offset] 是「组」的偏移而不是原始行。
  static Future<List<NotificationGroup>> fetchPage({
    NotificationCategory category = NotificationCategory.all,
    int limit = 20,
    int offset = 0,
  }) async {
    final result = await _client.rpc(
      'notification_page',
      params: {
        'p_category': category.filter,
        'p_limit': limit,
        'p_offset': offset,
      },
    );
    if (result is! List) return const <NotificationGroup>[];
    return result
        .map(
          (row) =>
              NotificationGroup.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .where((item) => item.groupKey.isNotEmpty)
        .toList(growable: false);
  }

  /// 把一组消息（聚合消息对应多条原始通知）标为已读。
  static Future<void> markRead(Iterable<String> ids) async {
    final list = ids.where((id) => id.isNotEmpty).toList(growable: false);
    if (list.isEmpty) return;
    await _client.rpc('mark_notifications_read', params: {'p_ids': list});
  }

  /// 全部已读；给分类时只清这一类。
  static Future<int> markAllRead({
    NotificationCategory category = NotificationCategory.all,
  }) async {
    final result = await _client.rpc(
      'mark_all_notifications_read',
      params: {'p_category': category.filter},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  /// 各分类未读数，一次调用拿全。
  ///
  /// 失败时返回全 0：角标不准比角标报错好。
  static Future<Map<NotificationCategory, int>> unreadSummary() async {
    try {
      final result = await _client.rpc('notification_unread_summary');
      final map = result is Map ? Map<String, dynamic>.from(result) : const {};
      int read(NotificationCategory category) =>
          (map[category.value] as num?)?.toInt() ?? 0;
      return <NotificationCategory, int>{
        for (final category in NotificationCategory.values)
          category: read(category),
      };
    } catch (error) {
      debugPrint('读取未读汇总失败: $error');
      return <NotificationCategory, int>{
        for (final category in NotificationCategory.values) category: 0,
      };
    }
  }

  /// 活动申请通知里的操作按钮需要知道申请是否还待处理。
  static Future<Set<String>> pendingRequestIds(Iterable<String> ids) async {
    final list = ids.where((id) => id.isNotEmpty).toList(growable: false);
    if (list.isEmpty) return <String>{};
    try {
      final rows = await _client
          .from('activity_requests')
          .select('id')
          .inFilter('id', list)
          .eq('status', 'pending');
      return (rows as List)
          .map((row) => row['id'].toString())
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }
}
