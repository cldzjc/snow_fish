import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/services/banner_dismiss_store.dart';
import 'package:snow_fish/services/board_pin_service.dart';
import 'package:snow_fish/services/site_banner_service.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/board_pin_carousel.dart';
import 'package:snow_fish/widgets/app/site_banner_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: child),
);

List<BoardPin> _pins(int count) => List<BoardPin>.generate(
  count,
  (i) => BoardPin(id: 'pin-$i', title: '置顶标题 $i', pinOrder: i),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('板块置顶大图区', () {
    testWidgets('没有置顶时整块消失，不留空白', (tester) async {
      await tester.pumpWidget(
        _wrap(
          BoardPinCarousel(
            section: BoardSection.sk,
            onOpen: (_) {},
            loadPins: (_) async => const <BoardPin>[],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing);
      // 只渲染了一个 SizedBox.shrink，占位高度为 0。
      expect(tester.getSize(find.byType(BoardPinCarousel)).height, 0);
    });

    testWidgets('只有一条时展示一张大图，且没有分页指示器', (tester) async {
      await tester.pumpWidget(
        _wrap(
          BoardPinCarousel(
            section: BoardSection.sk,
            onOpen: (_) {},
            loadPins: (_) async => _pins(1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('置顶标题 0'), findsOneWidget);
      // 只有一条时不该出现可左右滑的 PageView。
      expect(find.byType(PageView), findsNothing);
    });

    testWidgets('多条时可以左右滑动，并有分页指示器', (tester) async {
      await tester.pumpWidget(
        _wrap(
          BoardPinCarousel(
            section: BoardSection.sk,
            onOpen: (_) {},
            loadPins: (_) async => _pins(3),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsOneWidget);
      expect(find.text('置顶标题 0'), findsOneWidget);

      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('置顶标题 1'), findsOneWidget);
    });

    testWidgets('点卡片把帖子 id 交给调用方', (tester) async {
      String? opened;
      await tester.pumpWidget(
        _wrap(
          BoardPinCarousel(
            section: BoardSection.sk,
            onOpen: (id) => opened = id,
            loadPins: (_) async => _pins(1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('置顶标题 0'));
      await tester.pumpAndSettle();
      expect(opened, 'pin-0');
    });
  });

  group('公告横幅', () {
    testWidgets('显示公告内容，叉掉后消失且记住 id', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SiteBannerBar(
            loadBanner: () async => SiteBanner(
              id: 'banner-1',
              content: '本周六崇礼夜场开放',
              startsAt: DateTime.now(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本周六崇礼夜场开放'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('本周六崇礼夜场开放'), findsNothing);
      expect(await BannerDismissStore.isDismissed('banner-1'), isTrue);
    });

    testWidgets('叉掉旧公告后，新公告照常展示', (tester) async {
      await BannerDismissStore.dismiss('banner-1');

      await tester.pumpWidget(
        _wrap(
          SiteBannerBar(
            loadBanner: () async => SiteBanner(
              id: 'banner-2',
              content: '平台将于周日凌晨维护',
              startsAt: DateTime.now(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('平台将于周日凌晨维护'), findsOneWidget);
    });

    testWidgets('已经叉掉过的公告不会再次出现', (tester) async {
      await BannerDismissStore.dismiss('banner-1');

      await tester.pumpWidget(
        _wrap(
          SiteBannerBar(
            loadBanner: () async => SiteBanner(
              id: 'banner-1',
              content: '本周六崇礼夜场开放',
              startsAt: DateTime.now(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本周六崇礼夜场开放'), findsNothing);
      expect(tester.getSize(find.byType(SiteBannerBar)).height, 0);
    });

    testWidgets('没有生效公告时不占空间', (tester) async {
      await tester.pumpWidget(
        _wrap(SiteBannerBar(loadBanner: () async => null)),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(SiteBannerBar)).height, 0);
    });
  });
}
