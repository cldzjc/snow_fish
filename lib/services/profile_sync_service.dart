import 'package:supabase_flutter/supabase_flutter.dart';

class ProfileSyncService {
  final SupabaseClient _client = Supabase.instance.client;

  /// 同一个用户的资料补齐合并成一次。
  ///
  /// 登录态变化时，首页 Tab 会因为 auth 变化重建 `ProfilePage`（key 带 userId），
  /// 新 ProfilePage 的 initState 会调一次 ensureCurrentProfile；而注册/登录页
  /// verifyOTP 之后也调一次。两边并发「查不到就插入」就会撞主键 23505
  /// （duplicate key value violates unique constraint "user_profiles_pkey"），
  /// 让注册看起来失败。这里按 userId 合并，后到的直接复用进行中的请求。
  static final Map<String, Future<void>> _inFlight =
      <String, Future<void>>{};

  Future<void> ensureCurrentProfile({
    String? registrationName,
    String? residentRegion,
    String? residentResort,
  }) {
    final user = _client.auth.currentUser;
    if (user == null) return Future<void>.value();
    final pending = _inFlight[user.id];
    if (pending != null) return pending;
    final task = _ensure(
      user,
      registrationName: registrationName,
      residentRegion: residentRegion,
      residentResort: residentResort,
    );
    _inFlight[user.id] = task;
    return task.whenComplete(() {
      if (identical(_inFlight[user.id], task)) _inFlight.remove(user.id);
    });
  }

  Future<void> _ensure(
    User user, {
    String? registrationName,
    String? residentRegion,
    String? residentResort,
  }) async {
    final existing = await _client
        .from('user_profiles')
        .select('id, nickname, resident_region, resident_resort')
        .eq('id', user.id)
        .maybeSingle();

    final existingNickname = (existing?['nickname'] as String?)?.trim();
    final metadata = user.userMetadata ?? const <String, dynamic>{};
    final displayName =
        (metadata['display_name'] ?? metadata['name'] as String?)
            ?.toString()
            .trim();
    final preferredName = (registrationName?.trim().isNotEmpty == true)
        ? registrationName!.trim()
        : displayName;

    if (existing == null) {
      // upsert + onConflict(id)：即使另一处（比如同一时刻重新挂载的 ProfilePage）
      // 刚插入了这一行，也只会变成 UPDATE，不会再抛 23505。
      await _client.from('user_profiles').upsert({
        'id': user.id,
        if (preferredName != null && preferredName.isNotEmpty)
          'nickname': preferredName,
        if (residentRegion != null && residentRegion.trim().isNotEmpty)
          'resident_region': residentRegion.trim(),
        if (residentResort != null) 'resident_resort': residentResort.trim(),
      }, onConflict: 'id');
      return;
    }

    if (existingNickname == null || existingNickname.isEmpty) {
      if (preferredName != null && preferredName.isNotEmpty) {
        await _client
            .from('user_profiles')
            .update({'nickname': preferredName})
            .eq('id', user.id);
      }
    }

    if (residentRegion != null && residentRegion.trim().isNotEmpty) {
      await _client
          .from('user_profiles')
          .update({
            'resident_region': residentRegion.trim(),
            if (residentResort != null)
              'resident_resort': residentResort.trim(),
          })
          .eq('id', user.id);
    }
  }

  Future<void> updateNickname(String nickname) async {
    final normalized = nickname.trim();
    if (normalized.isEmpty) throw ArgumentError('昵称不能为空');
    final user = _client.auth.currentUser;
    if (user == null) throw StateError('请先登录');

    await _client
        .from('user_profiles')
        .update({'nickname': normalized})
        .eq('id', user.id);
    await _client.auth.updateUser(
      UserAttributes(data: {'display_name': normalized, 'name': normalized}),
    );
  }
}
