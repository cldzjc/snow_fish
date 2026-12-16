import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../media_service.dart';

class ModerationService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw StateError('请先登录');
    try {
      await _client.rpc(
        'submit_report',
        params: {
          'p_target_type': targetType,
          'p_target_id': targetId,
          'p_reason': reason,
          'p_details': details,
        },
      );
    } on PostgrestException catch (error) {
      throw StateError(error.message);
    }
  }

  Future<void> blockUser(String userId) async {
    final currentUser = _client.auth.currentUser?.id;
    if (currentUser == null) throw StateError('请先登录');
    if (currentUser == userId) throw StateError('不能拉黑自己');
    await _client.from('user_blocks').upsert({
      'blocker_id': currentUser,
      'blocked_id': userId,
    });
  }

  Future<List<Map<String, dynamic>>> loadOpenReports() async {
    final rows = await _client
        .from('reports')
        .select(
          'id, reporter_id, target_type, target_id, reason, details, created_at',
        )
        .inFilter('status', ['open', 'reviewing'])
        .order('created_at', ascending: false);
    final result = <Map<String, dynamic>>[];
    for (final row in List<Map<String, dynamic>>.from(rows)) {
      final enriched = Map<String, dynamic>.from(row);
      if (row['target_type'] == 'entity') {
        enriched['target'] = await _client
            .from('entities')
            .select(
              'id, title, content, user_id, moderation_status, pinned_at, media(*)',
            )
            .eq('id', row['target_id'])
            .maybeSingle();
      } else if (row['target_type'] == 'comment') {
        enriched['target'] = await _client
            .from('comments')
            .select('id, content, user_id, entity_id, moderation_status')
            .eq('id', row['target_id'])
            .maybeSingle();
      } else {
        enriched['target'] = await _client
            .from('user_profiles')
            .select('id, nickname, avatar_url, account_status')
            .eq('id', row['target_id'])
            .maybeSingle();
      }
      final target = enriched['target'] as Map<String, dynamic>?;
      final authorId = target?['user_id'] as String?;
      if (authorId != null && authorId.isNotEmpty) {
        final author = await _client
            .from('user_profiles')
            .select('nickname')
            .eq('id', authorId)
            .maybeSingle();
        enriched['author_nickname'] = (author?['nickname'] as String?)?.trim();
      }
      result.add(enriched);
    }
    return result;
  }

  /// 「有错」：封禁用户并隐藏其全部内容（申诉通过后可恢复）。
  Future<int> suspendUser({
    required String userId,
    required String reason,
  }) async {
    if (_client.auth.currentUser == null) throw StateError('请先登录');
    final result = await _client.rpc(
      'admin_suspend_user',
      params: {'p_user_id': userId, 'p_reason': reason},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  /// 「申诉通过」：解封并把因封号隐藏的内容恢复。
  Future<int> restoreUser({
    required String userId,
    required String note,
  }) async {
    if (_client.auth.currentUser == null) throw StateError('请先登录');
    final result = await _client.rpc(
      'admin_restore_user',
      params: {'p_user_id': userId, 'p_note': note},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  /// 已封禁用户，供解封入口使用。
  Future<List<Map<String, dynamic>>> loadSuspendedUsers() async {
    final rows = await _client
        .from('user_profiles')
        .select('id, nickname, avatar_url, account_status_reason, updated_at')
        .eq('account_status', 'suspended')
        .order('updated_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// 待审内容（含视频的帖子会自动进入）。
  Future<List<Map<String, dynamic>>> loadPendingEntities() async {
    try {
      final rows = await _client.rpc(
        'admin_pending_entities',
        params: {'p_limit': 50},
      );
      if (rows is! List) return <Map<String, dynamic>>[];
      return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
    } catch (error) {
      // 迁移没跑时不要让整个管理中心打不开。
      debugPrint('加载待审内容失败: $error');
      return <Map<String, dynamic>>[];
    }
  }

  /// 触发服务端自动审核，返回最终状态（visible / pending）。
  ///
  /// 失败时返回 null：内容会停在 pending，由人工兜底，不会被误放行。
  Future<String?> requestAutoReview(String entityId) async {
    try {
      final response = await _client.functions.invoke(
        'moderate-content',
        body: {'entity_id': entityId},
      );
      final data = response.data;
      if (data is Map) return data['status'] as String?;
      return null;
    } catch (error) {
      debugPrint('自动审核调用失败: $error');
      return null;
    }
  }

  /// 纯文字审核（评论 / 回复）。
  ///
  /// 返回：
  ///   true  —— 通过
  ///   false —— 不过（调用方应该拒绝提交）
  ///   null  —— 审核接口本身不可用（调用方自行决定，默认放行）
  Future<bool?> moderateText(String text) async {
    try {
      final response = await _client.functions.invoke(
        'moderate-content',
        body: {'text': text},
      );
      final data = response.data;
      if (data is! Map) return null;
      // 接口报错时函数仍会返回 verdict=review，用 error 字段区分。
      if (data['error'] != null) return null;
      return data['verdict'] == 'pass';
    } catch (error) {
      debugPrint('文字审核调用失败: $error');
      return null;
    }
  }

  /// 审核一张图片（头像 / 背景图）。
  ///
  /// 返回值含义同 [moderateText]。
  Future<bool?> moderateImage(String url) async {
    try {
      final response = await _client.functions.invoke(
        'moderate-content',
        body: {'image_url': url},
      );
      final data = response.data;
      if (data is! Map) return null;
      if (data['error'] != null) return null;
      return data['verdict'] == 'pass';
    } catch (error) {
      debugPrint('图片审核调用失败: $error');
      return null;
    }
  }

  /// 编辑已发布内容后先把它置回 pending，等复核通过再公开。
  Future<void> markEntityPending(String entityId) async {
    try {
      await _client.rpc('mark_entity_pending', params: {'p_entity_id': entityId});
    } catch (error) {
      debugPrint('置为待审失败: $error');
    }
  }

  /// 通过 / 不通过待审内容，并通知作者。
  Future<void> setEntityStatus({
    required String entityId,
    required bool approve,
    String? note,
  }) async {
    await _client.rpc(
      'admin_set_entity_status',
      params: {
        'p_entity_id': entityId,
        'p_status': approve ? 'visible' : 'hidden',
        'p_note': note,
      },
    );
  }

  /// 不通过：直接删除内容（连带 OSS 对象），不再走隐藏状态。
  Future<void> rejectEntity({
    required String entityId,
    String? note,
  }) async {
    if (_client.auth.currentUser == null) throw StateError('请先登录');
    await MediaService().deleteMediaByEntity(entityId);
    await _client.rpc(
      'admin_reject_entity',
      params: {'p_entity_id': entityId, 'p_note': note},
    );
  }

  Future<void> resolveReport({
    required String reportId,
    required String status,
    required String note,
    String? targetType,
    String? targetId,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw StateError('请先登录');
    final decision = status == 'resolved' ? 'remove' : 'dismiss';
    if (decision == 'remove' && targetType == 'entity' && targetId != null) {
      await MediaService().deleteMediaByEntity(targetId);
    }
    await _client.rpc(
      'moderate_report',
      params: {'p_report_id': reportId, 'p_decision': decision, 'p_note': note},
    );
  }

  Future<void> restoreContent({
    required String targetType,
    required String targetId,
    required String note,
  }) async {
    if (_client.auth.currentUser == null) throw StateError('请先登录');
    await _client.rpc(
      'restore_moderated_content',
      params: {
        'p_target_type': targetType,
        'p_target_id': targetId,
        'p_note': note,
      },
    );
  }

  Future<void> setEntityPinned({
    required String entityId,
    required bool pinned,
    DateTime? until,
  }) async {
    if (_client.auth.currentUser == null) throw StateError('请先登录');
    await _client.rpc(
      'set_entity_pinned',
      params: {
        'p_entity_id': entityId,
        'p_pinned': pinned,
        'p_until': until?.toUtc().toIso8601String(),
      },
    );
  }
}
