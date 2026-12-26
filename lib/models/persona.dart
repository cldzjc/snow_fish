/// 管理员运营用的水军/人设账号（存于 admin-only 的 `personas` 表）。
///
/// 前台看到的仍然是普通的 `user_profiles` 资料，所以对外和真实用户没有区别；
/// 这里多出的是给管理员用的字段（联系手机号、启用状态等）。
class Persona {
  const Persona({
    required this.userId,
    required this.nickname,
    this.bio,
    this.avatarUrl,
    this.backgroundUrl,
    this.residentRegion,
    this.residentResort,
    this.contactPhone,
    this.isActive = true,
    this.kind = 'persona',
  });

  final String userId;
  final String nickname;
  final String? bio;
  final String? avatarUrl;
  final String? backgroundUrl;
  final String? residentRegion;
  final String? residentResort;

  /// 约约约活动发起者的联系手机号（报名通过后对方可见）；可空。
  final String? contactPhone;
  final bool isActive;
  final String kind;

  factory Persona.fromJson(Map<String, dynamic> json) => Persona(
    userId: (json['user_id'] ?? '').toString(),
    nickname: (json['nickname'] ?? '').toString(),
    bio: json['bio']?.toString(),
    avatarUrl: json['avatar_url']?.toString(),
    backgroundUrl: json['background_url']?.toString(),
    residentRegion: json['resident_region']?.toString(),
    residentResort: json['resident_resort']?.toString(),
    contactPhone: json['contact_phone']?.toString(),
    isActive: json['is_active'] != false,
    kind: (json['kind'] ?? 'persona').toString(),
  );
}

/// 水军发起的活动里，待管理员处理的报名申请。
class PersonaActivityRequest {
  const PersonaActivityRequest({
    required this.requestId,
    required this.entityId,
    required this.entityTitle,
    required this.applicantId,
    required this.applicantNickname,
    this.applicantAvatar,
    this.createdAt,
  });

  final String requestId;
  final String entityId;
  final String entityTitle;
  final String applicantId;
  final String applicantNickname;
  final String? applicantAvatar;
  final DateTime? createdAt;

  factory PersonaActivityRequest.fromJson(Map<String, dynamic> json) =>
      PersonaActivityRequest(
        requestId: (json['request_id'] ?? '').toString(),
        entityId: (json['entity_id'] ?? '').toString(),
        entityTitle: (json['entity_title'] ?? '').toString(),
        applicantId: (json['applicant_id'] ?? '').toString(),
        applicantNickname: (json['applicant_nickname'] ?? '雪友').toString(),
        applicantAvatar: json['applicant_avatar']?.toString(),
        createdAt: json['created_at'] != null
            ? DateTime.tryParse(json['created_at'].toString())?.toLocal()
            : null,
      );
}
