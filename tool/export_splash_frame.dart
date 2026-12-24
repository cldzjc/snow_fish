// 导出开屏动画（assets/brand/splash.json）第 0 帧，给 web/index.html 的
// 静态开屏做占位图：静态画面必须和 Flutter 里 Lottie 的第一帧完全一致，
// 引擎启动完成时“静帧 → 动画”才不会跳。
//
// 用法（改了 splash.json 之后重新跑一次）：
//   flutter test tool/export_splash_frame.dart
// 输出：web/splash-frame0.png（500×500 画布 @2x = 1000×1000，白底）
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';

void main() {
  testWidgets('export splash frame 0', (tester) async {
    late LottieComposition composition;
    await tester.runAsync(() async {
      final raw = File('assets/brand/splash.json').readAsBytesSync();
      composition = await LottieComposition.fromByteData(
        ByteData.sublistView(Uint8List.fromList(raw)),
      );
    });
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: Container(
              width: 500,
              height: 500,
              color: Colors.white,
              child: Lottie(
                composition: composition,
                animate: false,
                controller: const AlwaysStoppedAnimation<double>(0),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File('web/splash-frame0.png');
      await out.writeAsBytes(data!.buffer.asUint8List());
      // ignore: avoid_print
      print('wrote ${out.path} (${out.lengthSync()} bytes)');
    });
  });
}
