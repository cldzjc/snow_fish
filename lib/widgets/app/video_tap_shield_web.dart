import 'package:flutter/widgets.dart';

/// 一个透明的 HTML div 平台视图：盖在视频上方接收点击，事件冒泡回 Flutter。
Widget buildTapShield() =>
    HtmlElementView.fromTagName(tagName: 'div');
