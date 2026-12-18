import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/activity_form_sheets.dart';

void main() {
  testWidgets('时间滚轮显式指定全局字体，避免 Web 上缺字形变乱码', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showDateTimeSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 日期滚轮里的「X月X日」必须带着 NotoSansSC：CupertinoPicker 会把
    // DefaultTextStyle 换成 CupertinoSystemDisplay，不覆盖就会丢字形。
    final monthTexts = tester.widgetList<Text>(find.textContaining('月'));
    expect(monthTexts, isNotEmpty);
    for (final text in monthTexts) {
      expect(text.style?.fontFamily, 'NotoSansSC');
    }
  });
}
