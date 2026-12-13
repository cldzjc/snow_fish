import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 板块 key：决定一条置顶帖出现在哪个板块的顶部大图区。
///
/// 显式存字符串而不是从 entity_type / circle_id 推导，
/// 因为「约滑置顶」和「约拍置顶」同属约约约，而圈子是按 id 分的。
class BoardSection {
  const BoardSection._();

  /// sk社区（circle_id 为空的帖子）。
  static const String sk = 'sk';

  /// 约约约（所有 activity_* 类型）。
  static const String activity = 'activity';

  static String circle(String circleId) => 'circle:$circleId';

  static bool isCircle(String section) => section.startsWith('circle:');

  static String circleIdOf(String section) =>
      isCircle(section) ? section.substring(7) : '';

  /// 给管理员看的板块名。
  static String label(String section, {String? circleName}) {
    if (section == sk) return 'sk社区';
    if (section == activity) return '约约约';
    if (isCircle(section)) return circleName ?? '圈子';
    return section;
  }
}

/// 一条置顶帖在大图区需要的字段。
class BoardPin {
  const BoardPin({
    required this.id,
    required this.title,
    required this.pinOrder,
    this.coverUrl,
  });

  final String id;
  final String title;
  final int pinOrder;

  /// 封面图；为空时界面画占位图，不允许出现白块。
  final String? coverUrl;

  factory BoardPin.fromJson(Map<String, dynamic> json) {
    final cover = (json['cover_url'] as String?)?.trim() ?? '';
    return BoardPin(
      id: json['id']?.toString() ?? '',
      title: (json['title'] as String?)?.trim() ?? '',
      pinOrder: (json['pin_order'] as num?)?.toInt() ?? 0,
      coverUrl: cover.isEmpty ? null : cover,
    );
  }
}

class BoardPinService {
  BoardPinService._();

  static final SupabaseClient _client = Supabase.instance.client;

  /// 某个板块当前生效的置顶帖（按 pin_order 升序）。
  ///
  /// 走 RPC 一次拿全（帖子 + 封面），失败时返回空列表：
  /// 大图区是锦上添花，读不到就当没有，不能让首页报错。
  static Future<List<BoardPin>> fetchForSection(String section) async {
    if (section.isEmpty) return const <BoardPin>[];
    try {
      final result = await _client.rpc(
        'board_pins',
        params: {'p_section': section},
      );
      if (result is! List) return const <BoardPin>[];
      return result
          .map((row) => BoardPin.fromJson(Map<String, dynamic>.from(row as Map)))
          .where((pin) => pin.id.isNotEmpty)
          .toList(growable: false);
    } catch (error) {
      debugPrint('读取板块置顶失败($section): $error');
      return const <BoardPin>[];
    }
  }

  /// 管理端：全部置顶（含已过期），带作者昵称与封面。
  static Future<List<Map<String, dynamic>>> listAll() async {
    final result = await _client.rpc('admin_board_pins');
    if (result is! List) return <Map<String, dynamic>>[];
    return result
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  /// 置顶 / 取消置顶。
  ///
  /// 取消置顶只是把 pinned_* 和 pin_section 清空，帖子本身原样保留，
  /// 不会因为「不置顶了」把内容删掉。
  static Future<void> setPinned({
    required String entityId,
    required bool pinned,
    String? section,
    int order = 0,
    DateTime? until,
  }) async {
    await _client.rpc(
      'set_entity_pinned',
      params: {
        'p_entity_id': entityId,
        'p_pinned': pinned,
        'p_until': until?.toUtc().toIso8601String(),
        'p_section': section,
        'p_order': order,
      },
    );
  }
}
