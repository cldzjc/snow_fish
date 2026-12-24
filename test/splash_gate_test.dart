import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/splash_gate.dart';

void main() {
  testWidgets('预加载好开屏动画时，第一帧就是开屏动画而不是首页', (tester) async {
    late LottieComposition composition;
    await tester.runAsync(() async {
      final loaded = await SplashGate.loadComposition();
      expect(loaded, isNotNull);
      composition = loaded!;
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SplashGate(
          composition: composition,
          prefetch: () async {},
          child: const Text('HOME'),
        ),
      ),
    );

    // 只 pump 一帧（首帧）：开屏必须已经在画面上，不能先露出首页。
    expect(find.byType(Lottie), findsOneWidget);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1.0,
    );

    // 释放，顺手把 _prepare 里的定时器走完。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
