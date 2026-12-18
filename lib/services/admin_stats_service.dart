import 'package:supabase_flutter/supabase_flutter.dart';

/// 数据看板里可以切换的指标。
enum AdminStatMetric { users, posts, comments, interactions, activities }

int _toInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

/// 某一天的新增数据。
class AdminStatDay {
  const AdminStatDay({
    required this.date,
    required this.users,
    required this.posts,
    required this.comments,
    required this.interactions,
    required this.activities,
  });

  final DateTime date;
  final int users;
  final int posts;
  final int comments;
  final int interactions;
  final int activities;

  int valueOf(AdminStatMetric metric) => switch (metric) {
    AdminStatMetric.users => users,
    AdminStatMetric.posts => posts,
    AdminStatMetric.comments => comments,
    AdminStatMetric.interactions => interactions,
    AdminStatMetric.activities => activities,
  };

  factory AdminStatDay.empty() => AdminStatDay(
    date: DateTime.now(),
    users: 0,
    posts: 0,
    comments: 0,
    interactions: 0,
    activities: 0,
  );

  factory AdminStatDay.fromJson(Map<String, dynamic> json) {
    return AdminStatDay(
      date: DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
      users: _toInt(json['users']),
      posts: _toInt(json['posts']),
      comments: _toInt(json['comments']),
      interactions: _toInt(json['interactions']),
      activities: _toInt(json['activities']),
    );
  }
}

/// 累计数据 + 待处理项。
class AdminStatTotals {
  const AdminStatTotals({
    required this.users,
    required this.posts,
    required this.comments,
    required this.interactions,
    required this.activities,
    required this.openReports,
    required this.pendingEntities,
  });

  final int users;
  final int posts;
  final int comments;
  final int interactions;
  final int activities;
  final int openReports;
  final int pendingEntities;

  factory AdminStatTotals.empty() => const AdminStatTotals(
    users: 0,
    posts: 0,
    comments: 0,
    interactions: 0,
    activities: 0,
    openReports: 0,
    pendingEntities: 0,
  );

  factory AdminStatTotals.fromJson(Map<String, dynamic> json) {
    return AdminStatTotals(
      users: _toInt(json['users']),
      posts: _toInt(json['posts']),
      comments: _toInt(json['comments']),
      interactions: _toInt(json['interactions']),
      activities: _toInt(json['activities']),
      openReports: _toInt(json['open_reports']),
      pendingEntities: _toInt(json['pending_entities']),
    );
  }
}

class AdminStats {
  const AdminStats({
    required this.today,
    required this.totals,
    required this.series,
    required this.generatedAt,
  });

  final AdminStatDay today;
  final AdminStatTotals totals;
  final List<AdminStatDay> series;
  final DateTime generatedAt;

  int sumOf(AdminStatMetric metric) =>
      series.fold<int>(0, (sum, day) => sum + day.valueOf(metric));

  factory AdminStats.fromJson(Map<String, dynamic> json) {
    final rawSeries = json['series'];
    final series = rawSeries is List
        ? rawSeries
              .whereType<Map>()
              .map((row) => AdminStatDay.fromJson(Map<String, dynamic>.from(row)))
              .toList(growable: false)
        : const <AdminStatDay>[];
    final rawToday = json['today'];
    final rawTotals = json['totals'];
    return AdminStats(
      today: rawToday is Map
          ? AdminStatDay.fromJson(Map<String, dynamic>.from(rawToday))
          : AdminStatDay.empty(),
      totals: rawTotals is Map
          ? AdminStatTotals.fromJson(Map<String, dynamic>.from(rawTotals))
          : AdminStatTotals.empty(),
      series: series,
      generatedAt:
          DateTime.tryParse(json['generated_at']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
    );
  }
}

/// 管理员数据看板：一次 RPC 取回某一天切分的统计。
///
/// 真正的权限判断在数据库函数里（非管理员调用直接 42501），
/// 客户端这里只是负责取数。
class AdminStatsService {
  AdminStatsService._();

  static final SupabaseClient _client = Supabase.instance.client;

  static Future<AdminStats> fetch({int days = 14}) async {
    final result = await _client.rpc(
      'admin_dashboard_stats',
      params: {'p_days': days},
    );
    if (result is! Map) {
      throw StateError('数据看板返回格式异常');
    }
    return AdminStats.fromJson(Map<String, dynamic>.from(result));
  }
}
