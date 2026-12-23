import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/base_entity.dart';
import 'package:snow_fish/pages/activity_list_widget.dart';
import 'package:snow_fish/theme/app_theme.dart';

BaseEntity _activity({Map<String, dynamic> extraData = const {}}) =>
    BaseEntity(
      id: 'a1',
      userId: 'u1',
      entityType: 'activity_ski',
      title: '明天崇礼约滑',
      createdAt: DateTime(2026, 12, 20),
      extraData: extraData,
    );

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('活动卡片右下角展示开始日期（只到年月日）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ActivityRow(
          activity: _activity(
            extraData: {
              'start_at': '2026-12-24T09:30:00+08:00',
              'region_id': '河北·张家口·崇礼区',
              'resort_id': '富龙滑雪场',
              'activity_status': 'recruiting',
            },
          ),
          onTap: () {},
        ),
      ),
    );

    expect(find.text('2026-12-24'), findsOneWidget);
    expect(find.text('崇礼区·富龙'), findsOneWidget);
  });

  testWidgets('没填开始时间的活动不显示日期', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ActivityRow(
          activity: _activity(
            extraData: {'region_id': '河北·张家口·崇礼区'},
          ),
          onTap: () {},
        ),
      ),
    );

    expect(find.textContaining('2026-'), findsNothing);
  });
}
