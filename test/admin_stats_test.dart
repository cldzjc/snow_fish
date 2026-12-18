import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/pages/admin_stats_page.dart';
import 'package:snow_fish/services/admin_stats_service.dart';
import 'package:snow_fish/theme/app_theme.dart';

void main() {
  test('解析数据看板返回的 json，并汇总指标', () {
    final stats = AdminStats.fromJson({
      'generated_at': '2026-12-18T01:24:46.402678+00:00',
      'days': 3,
      'today': {
        'date': '2026-12-18',
        'users': 2,
        'posts': 5,
        'comments': 9,
        'interactions': 14,
        'activities': 1,
      },
      'totals': {
        'users': 108,
        'posts': 432,
        'comments': 220,
        'interactions': 1900,
        'activities': 36,
        'open_reports': 3,
        'pending_entities': 4,
      },
      'series': [
        {
          'date': '2026-12-16',
          'users': 1,
          'posts': 2,
          'comments': 0,
          'interactions': 3,
          'activities': 0,
        },
        {
          'date': '2026-12-17',
          'users': 0,
          'posts': 4,
          'comments': 5,
          'interactions': 8,
          'activities': 2,
        },
        {
          'date': '2026-12-18',
          'users': 2,
          'posts': 5,
          'comments': 9,
          'interactions': 14,
          'activities': 1,
        },
      ],
    });

    expect(stats.today.users, 2);
    expect(stats.today.posts, 5);
    expect(stats.today.activities, 1);
    expect(stats.totals.users, 108);
    expect(stats.totals.openReports, 3);
    expect(stats.totals.pendingEntities, 4);
    expect(stats.series.length, 3);
    expect(stats.series.first.date, DateTime(2026, 12, 16));
    expect(stats.sumOf(AdminStatMetric.posts), 11);
    expect(stats.sumOf(AdminStatMetric.comments), 14);
    expect(stats.sumOf(AdminStatMetric.activities), 3);
  });

  test('字段缺失或格式异常不崩溃', () {
    final stats = AdminStats.fromJson({
      'series': [
        {'date': 'not-a-date', 'posts': '7'},
      ],
    });

    expect(stats.series.length, 1);
    expect(stats.series.first.posts, 7);
    expect(stats.series.first.users, 0);
    expect(stats.today.posts, 0);
    expect(stats.totals.users, 0);
  });

  testWidgets('数据看板在手机宽度下正常渲染并能切换指标', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final stats = AdminStats.fromJson({
      'generated_at': '2026-12-18T01:24:46Z',
      'today': {
        'date': '2026-12-18',
        'users': 2,
        'posts': 5,
        'comments': 9,
        'interactions': 14,
        'activities': 1,
      },
      'totals': {
        'users': 108,
        'posts': 432,
        'comments': 220,
        'interactions': 1900,
        'activities': 36,
        'open_reports': 3,
        'pending_entities': 4,
      },
      'series': [
        for (var i = 1; i <= 14; i++)
          {
            'date': '2026-12-${i.toString().padLeft(2, '0')}',
            'users': i % 3,
            'posts': i,
            'comments': i * 2,
            'interactions': i * 3,
            'activities': i % 4,
          },
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AdminStatsPage(loader: () async => stats),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('数据看板'), findsOneWidget);
    expect(find.text('新注册'), findsOneWidget);
    expect(find.text('新帖子'), findsOneWidget);
    expect(find.text('总用户'), findsOneWidget);

    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('近 14 天全为 0 时显示空提示而不是空白图表', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final stats = AdminStats.fromJson({
      'generated_at': '2026-12-18T01:24:46Z',
      'today': {'date': '2026-12-18'},
      'totals': {},
      'series': [
        for (var i = 1; i <= 14; i++) {'date': '2026-12-${i.toString().padLeft(2, '0')}'},
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AdminStatsPage(loader: () async => stats),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('这段时间还没有新增'), findsOneWidget);
  });
}
