import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/media_model.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/media_strip.dart';

MediaModel _video({Map<String, dynamic>? metadata}) => MediaModel(
  id: 'm1',
  url: 'https://media.skneo.club/a/clip.mp4',
  mediaType: 'video',
  createdAt: DateTime(2026),
  metadata: metadata,
);

Widget _wrap(Widget child, {Size surface = const Size(400, 800)}) =>
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  test('MediaModel 从 metadata 读宽高比', () {
    final media = _video(metadata: {'width': 1080, 'height': 1920});
    expect(media.aspectRatio, closeTo(9 / 16, 0.001));
    expect(_video().aspectRatio, isNull);
  });

  testWidgets('单条竖屏视频按真实比例限高排版，宽度跟着缩', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 400,
          child: MediaStrip(
            media: [
              _video(
                metadata: {
                  'width': 1080,
                  'height': 1920,
                  // 超过自动播放上限，测试里不去初始化播放器。
                  'size_bytes': 30 * 1024 * 1024,
                },
              ),
            ],
            onOpenImage: (_, __) {},
            onOpenVideo: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final size = tester.getSize(find.byType(AutoplayVideoPreview));
    // 800 * 0.62 = 496 是上限；高度顶到上限后，宽度按 9:16 收缩。
    expect(size.height, closeTo(496, 0.5));
    expect(size.width, closeTo(496 * 9 / 16, 0.5));
  });

  testWidgets('单条横屏视频铺满宽度，高度按比例', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 400,
          child: MediaStrip(
            media: [
              _video(
                metadata: {
                  'width': 1920,
                  'height': 1080,
                  'size_bytes': 30 * 1024 * 1024,
                },
              ),
            ],
            onOpenImage: (_, __) {},
            onOpenVideo: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final size = tester.getSize(find.byType(AutoplayVideoPreview));
    expect(size.width, closeTo(400, 0.5));
    expect(size.height, closeTo(400 * 9 / 16, 0.5));
  });
}
