import 'package:flutter/material.dart';

/// 全局 SnackBar 入口。
///
/// 后台任务（上传队列、上传完成后的审核）没有页面 context，
/// 但完成时仍然需要给用户一条提示，所以挂到 MaterialApp 上统一的 messenger。
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// 弹一条全局提示；页面已经退出时依然能显示。
void showGlobalToast(String message, {Duration? duration}) {
  final messenger = appMessengerKey.currentState;
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), duration: duration ?? const Duration(seconds: 2)),
    );
}
