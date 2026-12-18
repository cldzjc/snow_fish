import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 管理员发布的顶部公告横幅。
///
/// 数据量极小（同一时间只有一条生效），所以不做缓存层，
/// 直接读一次就够；读失败时静默返回 null，横幅出错不能影响首页。
class SiteBanner {
  const SiteBanner({
    required this.id,
    required this.content,
    required this.startsAt,
    this.expiresAt,
    this.sections = allSections,
  });

  /// 三个大板块。公告发布时勾选，只会出现在选中的板块里。
  static const List<String> allSections = <String>['sk', 'circle', 'activity'];

  final String id;
  final String content;
  final DateTime startsAt;
  final DateTime? expiresAt;
  final List<String> sections;

  bool covers(String section) => sections.contains(section);

  factory SiteBanner.fromJson(Map<String, dynamic> json) {
    final rawSections = json['sections'];
    final parsed = rawSections is List
        ? rawSections.map((value) => value.toString()).toList(growable: false)
        : const <String>[];
    return SiteBanner(
      id: json['id']?.toString() ?? '',
      content: (json['content'] as String?)?.trim() ?? '',
      startsAt:
          DateTime.tryParse(json['starts_at']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      expiresAt: DateTime.tryParse(
        json['expires_at']?.toString() ?? '',
      )?.toLocal(),
      sections: parsed.isEmpty ? allSections : parsed,
    );
  }
}

class SiteBannerService {
  SiteBannerService._();

  static final SupabaseClient _client = Supabase.instance.client;

  /// 最近一次成功读到的生效公告，让横幅被滚出屏幕再回来时不闪。
  static SiteBanner? _cached;
  static DateTime? _cachedAt;
  static const Duration _cacheTtl = Duration(minutes: 10);

  /// 同步读取上一次的公告（可能为空），用于横幅组件重新挂载时的首帧。
  static SiteBanner? cachedActive({String? section}) {
    final banner = _cached;
    final at = _cachedAt;
    if (banner == null || at == null) return null;
    if (DateTime.now().difference(at) > _cacheTtl) return null;
    if (section != null && !banner.covers(section)) return null;
    return banner;
  }

  /// 让所有已挂载的公告横幅重新拉一次。
  ///
  /// 用在首页切换板块时：公告是低频运营内容，不轮询，但刚发布完切过去
  /// 应该立刻能看到，而不是停留在上次挂载时读到的旧值（可能为空）。
  static final ValueNotifier<int> refreshTick = ValueNotifier<int>(0);

  static void requestRefresh() {
    refreshTick.value++;
  }

  /// 当前正在展示的公告；没有时返回 null。
  ///
  /// RLS 已经把「未生效 / 已撤回 / 已过期」的行挡住了，
  /// 这里再按时间兜一次，避免客户端时钟和服务器有偏差时显示过期内容。
  static Future<SiteBanner?> fetchActive({String? section}) async {
    try {
      final rows = await _client
          .from('site_banners')
          .select('id, content, starts_at, expires_at, sections')
          .eq('is_active', true)
          .lte('starts_at', DateTime.now().toUtc().toIso8601String())
          .order('starts_at', ascending: false)
          .limit(1);
      final list = List<Map<String, dynamic>>.from(rows as List);
      if (list.isEmpty) {
        _cached = null;
        _cachedAt = null;
        return null;
      }
      final banner = SiteBanner.fromJson(list.first);
      if (banner.content.isEmpty) {
        _cached = null;
        _cachedAt = null;
        return null;
      }
      final expires = banner.expiresAt;
      if (expires != null && expires.isBefore(DateTime.now())) {
        _cached = null;
        _cachedAt = null;
        return null;
      }
      _cached = banner;
      _cachedAt = DateTime.now();
      if (section != null && !banner.covers(section)) return null;
      return banner;
    } catch (error) {
      debugPrint('读取公告失败: $error');
      return cachedActive(section: section);
    }
  }

  /// 管理端：发布新公告（旧的自动失效）。
  static Future<void> publish({
    required String content,
    required DateTime startsAt,
    DateTime? expiresAt,
    List<String>? sections,
  }) async {
    await _client.rpc(
      'admin_publish_banner',
      params: {
        'p_content': content,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_expires_at': expiresAt?.toUtc().toIso8601String(),
        'p_sections': sections ?? SiteBanner.allSections,
      },
    );
  }

  /// 管理端：立刻撤回。
  static Future<void> retract(String id) async {
    await _client.rpc('admin_retract_banner', params: {'p_id': id});
  }

  /// 管理端：全部公告（含已撤回 / 未开始 / 已过期）。
  static Future<List<Map<String, dynamic>>> listAll() async {
    final result = await _client.rpc('admin_list_banners', params: {'p_limit': 30});
    if (result is! List) return <Map<String, dynamic>>[];
    return result
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }
}
