import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/persona.dart';

/// 管理员水军人设：增删改查 + 以人设发布 + 处理人设活动的报名申请。
class PersonaService {
  static final SupabaseClient _client = Supabase.instance.client;

  Future<List<Persona>> fetchPersonas() async {
    final rows = await _client
        .from('personas')
        .select()
        .order('created_at', ascending: true);
    return (rows as List)
        .map((row) => Persona.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
  }

  Future<Persona> createPersona({
    required String nickname,
    String? bio,
    String? avatarUrl,
    String? backgroundUrl,
    String? residentRegion,
    String? residentResort,
    String? contactPhone,
  }) async {
    final data = await _invoke({
      'action': 'create',
      'nickname': nickname,
      'bio': bio,
      'avatar_url': avatarUrl,
      'background_url': backgroundUrl,
      'resident_region': residentRegion,
      'resident_resort': residentResort,
      'contact_phone': contactPhone,
    });
    return Persona.fromJson(Map<String, dynamic>.from(data['persona'] as Map));
  }

  Future<Persona> updatePersona({
    required String userId,
    required String nickname,
    String? bio,
    String? avatarUrl,
    String? backgroundUrl,
    String? residentRegion,
    String? residentResort,
    String? contactPhone,
    bool isActive = true,
  }) async {
    final data = await _invoke({
      'action': 'update',
      'persona_id': userId,
      'nickname': nickname,
      'bio': bio,
      'avatar_url': avatarUrl,
      'background_url': backgroundUrl,
      'resident_region': residentRegion,
      'resident_resort': residentResort,
      'contact_phone': contactPhone,
      'is_active': isActive,
    });
    return Persona.fromJson(Map<String, dynamic>.from(data['persona'] as Map));
  }

  Future<void> deletePersona(String userId) async {
    await _invoke({'action': 'delete', 'persona_id': userId});
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    try {
      final resp = await _client.functions.invoke('admin-personas', body: body);
      final data = resp.data;
      if (data is Map && data['error'] != null) {
        throw Exception(data['error'].toString());
      }
      if (data is! Map) throw Exception('人设服务返回数据异常');
      return Map<String, dynamic>.from(data);
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] != null) {
        throw Exception(details['error'].toString());
      }
      throw Exception('人设服务调用失败：${e.reasonPhrase ?? e.status}');
    }
  }

  /// 以人设身份发布帖子 / 约约约活动。
  Future<String> publish({
    required String personaUserId,
    required String entityType,
    required String title,
    String content = '',
    Map<String, dynamic> extraData = const <String, dynamic>{},
    String? circleId,
    List<Map<String, dynamic>> media = const <Map<String, dynamic>>[],
  }) async {
    final result = await _client.rpc(
      'admin_persona_publish',
      params: {
        'p_persona_id': personaUserId,
        'p_entity_type': entityType,
        'p_title': title,
        'p_content': content,
        'p_extra_data': extraData,
        'p_circle_id': circleId,
        'p_media': media,
      },
    );
    return result.toString();
  }

  Future<List<PersonaActivityRequest>> fetchPendingRequests() async {
    final result = await _client.rpc('admin_persona_activity_requests');
    if (result is List) {
      return result
          .map(
            (row) => PersonaActivityRequest.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList();
    }
    return const <PersonaActivityRequest>[];
  }

  Future<void> respondRequest(String requestId, bool accept) async {
    await _client.rpc(
      'activity_respond_request',
      params: {'p_request_id': requestId, 'p_accept': accept},
    );
  }
}
