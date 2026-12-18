import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 公告横幅的本地关闭状态。
///
/// 只记「用户叉掉过哪条公告」的 id，不记公告内容：
/// 公告改文案后 id 不变，用户不会因为一次叉掉就永远看不到；
/// 新公告换了 id，之前叉掉旧的也不影响它照常弹出。
class BannerDismissStore {
  BannerDismissStore._();

  static const String _key = 'banner_dismissed_ids';

  /// 只保留最近若干条，避免 localStorage 无上限增长。
  static const int _keep = 20;

  static Set<String>? _cache;

  /// 每次叉掉都 +1。
  ///
  /// 首页三个板块是 IndexedStack 同时存活的，各自持有一份横幅。
  /// 没有这个信号的话，在一个板块叉掉后切到另一个板块，横幅又会冒出来。
  static final ValueNotifier<int> dismissedTick = ValueNotifier<int>(0);

  static Future<Set<String>> _read() async {
    final cached = _cache;
    if (cached != null) return cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = prefs.getStringList(_key) ?? const <String>[];
      final value = ids.where((id) => id.isNotEmpty).toSet();
      _cache = value;
      return value;
    } catch (_) {
      // 存储不可用（隐私模式等）时退化成「本次会话内记住」。
      return _cache = <String>{};
    }
  }

  static Future<bool> isDismissed(String bannerId) async {
    if (bannerId.isEmpty) return false;
    final ids = await _read();
    return ids.contains(bannerId);
  }

  /// 同步判断，只给「缓存首帧」用：内存里还没读出来时一律当没关闭，
  /// 随后的 refresh 会把真实状态修正回来。
  static bool isDismissedSync(String bannerId) {
    if (bannerId.isEmpty) return false;
    return (_cache ?? const <String>{}).contains(bannerId);
  }

  static Future<void> dismiss(String bannerId) async {
    if (bannerId.isEmpty) return;
    final ids = await _read();
    ids.add(bannerId);
    final trimmed = ids.length > _keep
        ? ids.skip(ids.length - _keep).toSet()
        : ids;
    _cache = trimmed;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, trimmed.toList());
    } catch (_) {
      // 写失败只影响下次是否重新出现，不影响当前交互。
    }
    dismissedTick.value++;
  }

  /// 退出登录时清掉，避免换账号后沿用上一个人的关闭状态。
  static Future<void> clear() async {
    _cache = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
    dismissedTick.value++;
  }
}
