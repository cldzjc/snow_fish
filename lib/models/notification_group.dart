/// 消息分类。
///
/// 分类规则由数据库统一定义（`notification_category_of`），
/// 客户端只负责展示和筛选，不自己维护一份类型列表，
/// 免得以后加消息类型时两边对不上。
enum NotificationCategory {
  all('all', '全部'),
  interaction('interaction', '互动'),
  official('official', '官方'),
  system('system', '系统');

  const NotificationCategory(this.value, this.label);

  /// 传给 RPC 的分类值；[all] 传 null 表示不过滤。
  final String value;
  final String label;

  String? get filter => this == NotificationCategory.all ? null : value;
}

/// 一条聚合后的消息。
///
/// 点赞类消息会把同一条内容上的多个赞合并成一条（`actorCount > 1`），
/// 原始通知仍在 notifications 表里，[ids] 就是这一组对应的全部 id，
/// 点已读时要整组一起标。
class NotificationGroup {
  const NotificationGroup({
    required this.groupKey,
    required this.ids,
    required this.type,
    required this.createdAt,
    required this.unread,
    required this.actorCount,
    required this.targetAlive,
    this.actors = const <NotificationActor>[],
    this.entityId,
    this.commentId,
    this.requestId,
    this.title,
    this.body,
    this.entityTitle,
    this.entityCover,
    this.commentPreview,
  });

  final String groupKey;
  final List<String> ids;
  final String type;
  final DateTime createdAt;
  final bool unread;

  /// 参与这条聚合消息的人数；非点赞类恒为 0 或 1。
  final int actorCount;

  /// 目标内容是否还能打开。删掉或被隐藏的内容不该让用户点进去看到白屏。
  final bool targetAlive;

  final List<NotificationActor> actors;
  final String? entityId;
  final String? commentId;
  final String? requestId;
  final String? title;
  final String? body;
  final String? entityTitle;
  final String? entityCover;
  final String? commentPreview;

  bool get isLike => type == 'like';
  bool get isCommentLike => type == 'comment_like';
  bool get isComment => type == 'comment';
  bool get isReply => type == 'reply';

  /// 点赞类可以聚合，其它类型都带具体内容，合并会读不懂。
  bool get aggregated => (isLike || isCommentLike) && actorCount > 1;

  String? get latestActorName =>
      actors.isEmpty ? null : actors.first.nickname;

  String? get latestActorAvatar =>
      actors.isEmpty ? null : actors.first.avatarUrl;

  factory NotificationGroup.fromJson(Map<String, dynamic> json) {
    final rawIds = json['ids'];
    final rawActors = json['actors'];
    return NotificationGroup(
      groupKey: json['group_key']?.toString() ?? '',
      ids: rawIds is List
          ? rawIds.map((id) => id.toString()).toList(growable: false)
          : const <String>[],
      type: json['type']?.toString() ?? 'system',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      unread: json['unread'] == true,
      actorCount: (json['actor_count'] as num?)?.toInt() ?? 0,
      targetAlive: json['target_alive'] == true,
      actors: rawActors is List
          ? rawActors
                .map(
                  (item) =>
                      NotificationActor.fromJson(Map<String, dynamic>.from(item as Map)),
                )
                .toList(growable: false)
          : const <NotificationActor>[],
      entityId: _text(json['entity_id']),
      commentId: _text(json['comment_id']),
      requestId: _text(json['request_id']),
      title: _text(json['title']),
      body: _text(json['body']),
      entityTitle: _text(json['entity_title']),
      entityCover: _text(json['entity_cover']),
      commentPreview: _text(json['comment_preview']),
    );
  }

  static String? _text(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

class NotificationActor {
  const NotificationActor({
    required this.id,
    required this.nickname,
    this.avatarUrl,
  });

  final String id;
  final String nickname;
  final String? avatarUrl;

  factory NotificationActor.fromJson(Map<String, dynamic> json) {
    final nickname = (json['nickname'] as String?)?.trim() ?? '';
    return NotificationActor(
      id: json['id']?.toString() ?? '',
      nickname: nickname.isEmpty ? '雪友' : nickname,
      avatarUrl: (json['avatar_url'] as String?)?.trim(),
    );
  }
}
