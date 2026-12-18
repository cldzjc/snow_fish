import 'package:flutter/widgets.dart';

import 'video_tap_shield_stub.dart'
    if (dart.library.js_interop) 'video_tap_shield_web.dart'
    as impl;

/// 盖在 HTML `<video>` 上方的透明层。
///
/// iOS Safari 里点 `<video>` 的触摸经常不会把 pointer 事件交给 Flutter，
/// 导致 GestureDetector 收不到。这层是一个普通透明 div，点击事件正常冒泡回
/// Flutter，由外层手势（进全屏 / 暂停播放）处理。非 Web 平台什么都不画。
class VideoTapShield extends StatelessWidget {
  const VideoTapShield({super.key});

  @override
  Widget build(BuildContext context) => impl.buildTapShield();
}
