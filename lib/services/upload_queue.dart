import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../media_service.dart';
import 'moderation_service.dart';

/// 后台媒体上传队列。
///
/// 发布页点完「发布」立刻退出，图片 / 视频在这里继续传：
/// 传完再触发服务端审核，用户不用盯着进度条等。关掉标签页上传会中断，
/// 这是 Web 的固有约束，所以界面上会明确提示「不要关闭页面」。
class UploadQueue {
  UploadQueue._();

  static final UploadQueue instance = UploadQueue._();

  /// 正在上传的任务数（媒体文件个数）。
  static final ValueNotifier<int> pending = ValueNotifier<int>(0);

  /// 上传失败的文件数，界面上给一次提示。
  static final ValueNotifier<int> failed = ValueNotifier<int>(0);

  Future<void> _tail = Future<void>.value();

  /// 把一批文件排进队列，立刻返回。
  void enqueue({
    required String entityId,
    required String userId,
    required List<PlatformFile> files,
    int maxWidth = 1080,
    int quality = 80,
  }) {
    if (files.isEmpty) {
      unawaited(_review(entityId));
      return;
    }
    pending.value += files.length;
    _tail = _tail.then((_) async {
      var failures = 0;
      for (final file in files) {
        try {
          await _uploadOne(
            entityId: entityId,
            userId: userId,
            file: file,
            maxWidth: maxWidth,
            quality: quality,
          );
        } catch (error) {
          failures++;
          debugPrint('后台媒体上传失败(${file.name}): $error');
        } finally {
          pending.value = pending.value - 1;
        }
      }
      if (failures > 0) failed.value += failures;
      // 不管成功几个，都让服务端重新判一次：有图才会走图片审核。
      await _review(entityId);
    });
  }

  Future<void> _uploadOne({
    required String entityId,
    required String userId,
    required PlatformFile file,
    required int maxWidth,
    required int quality,
  }) async {
    await MediaService().uploadMediaFile(
      file: file,
      userId: userId,
      entityId: entityId,
      maxWidth: maxWidth,
      quality: quality,
    );
  }

  Future<void> _review(String entityId) async {
    try {
      await ModerationService().requestAutoReview(entityId);
    } catch (error) {
      debugPrint('后台审核触发失败: $error');
    }
  }

  static void clearFailure() => failed.value = 0;
}
