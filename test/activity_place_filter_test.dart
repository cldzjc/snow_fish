import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/constants/geo.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/activity_form_sheets.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await GeoRepository.instance.load();
  });

  testWidgets('地点筛选面板点「确定」后把选择结果返回给调用方', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    ActivityPlaceFilter? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showActivityPlaceSheet(
                    context,
                    current: const ActivityPlaceFilter(),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // 区县列表很长，先滚到崇礼再点。
    await tester.dragUntilVisible(
      find.text('崇礼'),
      find.byType(ListView).first,
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('崇礼').first);
    await tester.pumpAndSettle();
    expect(find.text('全部雪场'), findsOneWidget);

    await tester.tap(find.text('全部雪场'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    // 这里是为了防回归：以前面板只有关闭、没有确定，
    // 选完地点结果被丢掉，用户以为筛选按钮坏了。
    expect(result, isNotNull);
    expect(result!.region, contains('崇礼'));
    expect(result!.resort, isEmpty);
  });
}
