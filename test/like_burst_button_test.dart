import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/like_burst_button.dart';

Widget _host(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: Center(child: child)),
);

double _iconExtent(WidgetTester tester) =>
    tester.getRect(find.byType(Icon).first).width;

void main() {
  testWidgets('点赞时心形会弹一下并散出粒子，取消点赞不播放', (tester) async {
    var liked = false;
    late StateSetter setOuter;

    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return LikeBurstButton(liked: liked, count: 3, onTap: () {});
          },
        ),
      ),
    );

    final baseExtent = _iconExtent(tester);
    final basePainters = find.byType(CustomPaint).evaluate().length;

    setOuter(() => liked = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // 动画进行中：心形被放大，且多出一层粒子绘制。
    expect(_iconExtent(tester), greaterThan(baseExtent));
    expect(
      find.byType(CustomPaint).evaluate().length,
      greaterThan(basePainters),
    );

    // 动画结束：尺寸和绘制层都回到起点。
    await tester.pumpAndSettle();
    expect(_iconExtent(tester), closeTo(baseExtent, 0.01));
    expect(find.byType(CustomPaint).evaluate().length, basePainters);
    expect(tester.takeException(), isNull);

    // 取消点赞不应触发动画。
    setOuter(() => liked = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(_iconExtent(tester), closeTo(baseExtent, 0.01));
    expect(find.byType(CustomPaint).evaluate().length, basePainters);
  });
}
