import 'package:flutter/material.dart';

import '../models/refresh_result.dart';
import '../services/board_pin_service.dart';
import '../services/my_profile_store.dart';
import '../services/site_banner_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app/app_tabs.dart';
import '../widgets/app/brand_mark.dart';
import '../widgets/app/immersive.dart';
import '../widgets/app/lottie_pull_refresh.dart';
import 'activity_list_widget.dart';
import 'circle_feed_widget.dart';
import 'posts_list_widget.dart';

/// 首页当前是否停留在「约约约」，供底部发布入口判断默认发布类型。
final ValueNotifier<bool> homeActivityTabActive = ValueNotifier<bool>(false);

/// 首页当前是否停留在「圈」，发布时据此决定归属。
final ValueNotifier<bool> homeCircleTabActive = ValueNotifier<bool>(false);

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const double _brandBarHeight = 58;
  static const double _tabsHeight = 42;
  static const double headerHeight = _brandBarHeight + _tabsHeight;

  final GlobalKey<PostsListWidgetState> _postsKey =
      GlobalKey<PostsListWidgetState>();
  final GlobalKey<ActivityListWidgetState> _activityKey =
      GlobalKey<ActivityListWidgetState>();
  final GlobalKey<CircleFeedWidgetState> _circleKey =
      GlobalKey<CircleFeedWidgetState>();

  /// 顶栏 logo 与下拉刷新共用同一个进度：0 = 完整 logo，0.44 = 擦净。
  late final AnimationController _brandAnim = AnimationController(
    vsync: this,
    value: 0,
    duration: const Duration(milliseconds: 720),
  );

  int _index = 0;

  @override
  void initState() {
    super.initState();
    homeActivityTabActive.value = false;
    homeCircleTabActive.value = false;
    MyProfileStore.load();
  }

  @override
  void dispose() {
    homeActivityTabActive.value = false;
    homeCircleTabActive.value = false;
    _brandAnim.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
    homeActivityTabActive.value = index == 2;
    homeCircleTabActive.value = index == 1;
    revealChrome();
    // 公告横幅可能刚被管理员更新：切换板块时让各板块的横幅重新读一次。
    SiteBannerService.requestRefresh();
  }

  /// Tab 文案：中间那个显示当前浏览的圈，没入圈时是「?圈」。
  List<String> _tabLabels() {
    final circle =
        activeCircleForPublish.value ?? MyProfileStore.circle?.district;
    return <String>['sk社区', circle?.label ?? '?圈', '约约约'];
  }

  /// 下拉刷新当前板块，完成后提示「新增了几条」。
  Future<void> _refreshCurrent() async {
    final RefreshResult? result;
    final String unit;
    if (_index == 2) {
      result = await _activityKey.currentState?.refreshNow();
      unit = '个活动';
    } else if (_index == 1) {
      result = await _circleKey.currentState?.refreshNow();
      unit = '篇帖子';
    } else {
      result = await _postsKey.currentState?.refreshNow();
      unit = '篇帖子';
    }
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(result.message(unit: unit)),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            MyProfileStore.profile,
            activeCircleForPublish,
          ]),
          builder: (context, _) => Stack(
            children: [
              Positioned.fill(
                child: LottiePullRefresh(
                  controller: _brandAnim,
                  onRefresh: _refreshCurrent,
                  // 顶栏是浮层，留白放进列表自身的 padding，
                  // 这样它会随内容滚走，不会在顶部留下一条空白。
                  child: IndexedStack(
                    index: _index,
                    children: [
                      PostsListWidget(
                        key: _postsKey,
                        topInset: headerHeight,
                        pinSection: BoardSection.sk,
                        showBanner: true,
                      ),
                      CircleFeedWidget(key: _circleKey, topInset: headerHeight),
                      ActivityListWidget(
                        key: _activityKey,
                        topInset: headerHeight,
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: ImmersiveHide(
                  hideOffset: const Offset(0, -headerHeight),
                  child: Container(
                    color: colors.paper,
                    child: Column(
                      children: [
                        _buildBrandBar(),
                        AppTabs(
                          tabs: _tabLabels(),
                          index: _index,
                          onChanged: _select,
                          height: _tabsHeight,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 品牌标识栏：只有居中的 logo。
  ///
  /// 产品要求极致简化：左上角的头像入口、右上角的常驻地点都已去掉，
  /// 顶栏只留品牌标识，把注意力全给内容。
  Widget _buildBrandBar() {
    return SizedBox(
      height: _brandBarHeight,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: BrandMarkLottie(controller: _brandAnim, height: 40),
        ),
      ),
    );
  }
}
