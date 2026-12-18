import 'package:flutter/widgets.dart';

/// 非 Web 平台没有 HTML video 平台视图，不需要遮罩。
Widget buildTapShield() => const SizedBox.shrink();
