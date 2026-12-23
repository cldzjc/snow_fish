import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../media_service.dart';
import '../utils/app_messenger.dart';
import 'moderation_service.dart';
import 'post_cache.dart';

/// 后台媒体上传队列。
///
/// 发布页 / 编辑资料页点完「发布」立刻退出，图片和视频都在这里继续传：
/// 传完后触发服务端审核，审核结果（需要人工复核时）再弹提示。关掉标签页上传会中断，
/// 这是 Web 的固有约束，所以有文件在传时界面上会提示「不要关闭页面」。
class UploadQueue {
  UploadQueue._();

  static final UploadQueue instance = UploadQueue._();

  /// 正在上传的任务数（媒体文件个数）。
  static final ValueNotifier<int> pending = ValueNotifier<int>(0);

  /// 上传失败的文件数，界面上给一次提示。
  static final ValueNotifier<int> failed = ValueNotifier<int>(0);

  /// 一批上传（含随后的审核）全部结束的信号。
  ///
  /// 首页监听它做刷新，这样后台传完的图片不用用户手动下拉。
  static final ValueNotifier<int> finishedTick = ValueNotifier<int>(0);

  /// 当前上传阶段文案（压缩中 / 上传中 42% / 重试中），给首页横幅显示。
  static final ValueNotifier<String?> statusText = ValueNotifier<String?>(null);

  Future<void> _tail = Future<void>.value();

  /// 把一批文件排进队列，立刻返回。
  ///
  /// [files] 为空时只跑一次审核（纯文字帖子 / 编辑后重新送审）。
  /// [revertOnTotalFailure] 为新帖专用：所有文件都没传上去时，把刚建的帖子撤回，
  /// 不让一条没有媒体的空帖变成「已发布」。
  void enqueue({
    required String entityId,
    required String userId,
    required List<PlatformFile> files,
    int maxWidth = 1080,
    int quality = 80,
    bool revertOnTotalFailure = false,
  }) {
    if (files.isEmpty) {
      unawaited(_review(entityId));
      return;
    }
    pending.value += files.length;
    _tail = _tail.then((_) async {
      var failures = 0;
      var succeeded = 0;
      var explained = false;
      for (final file in files) {
        try {
          await _uploadOne(
            entityId: entityId,
            userId: userId,
            file: file,
            maxWidth: maxWidth,
            quality: quality,
          );
          succeeded++;
        } catch (error) {
          failures++;
          debugPrint('后台媒体上传失败(${file.name}): $error');
          if (error is UnsupportedVideoException) {
            explained = true;
            showGlobalToast(error.message, duration: const Duration(seconds: 5));
          }
        } finally {
          pending.value = pending.value - 1;
        }
      }
      statusText.value = null;
      if (revertOnTotalFailure && succeeded == 0) {
        await _discardEntity(entityId);
        showGlobalToast('上传失败，这条内容没有发出去');
        finishedTick.value++;
        return;
      }
      if (failures > 0) {
        failed.value += failures;
        if (!explained) showGlobalToast('有 $failures 个文件上传失败');
      }
      // 上传成功不再单独弹「上传完毕」：首页的上传进度条消失就是结论，
      // 下面紧接着的审核结果才是用户真正关心的。
      // 不管成功几个，都让服务端重新判一次：有图才会走图片审核。
      await _review(entityId);
    });
  }

  /// 上传全失败时把刚建的 pending 帖子删掉，避免留下一条没有媒体的空帖。
  Future<void> _discardEntity(String entityId) async {
    try {
      await Supabase.instance.client
          .from('entities')
          .delete()
          .eq('id', entityId);
      PostCache.invalidate(entityId);
    } catch (error) {
      debugPrint('清理上传失败的帖子失败: $error');
    }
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
      onProgress: (phase, progress) {
        final text = switch (phase) {
          'compressing' => '正在压缩视频，请不要关闭页面',
          'uploading' =>
            progress == null
                ? '正在上传，请不要关闭页面'
                : '正在上传 ${(progress * 100).clamp(0, 100).round()}%，请不要关闭页面',
          'retrying' => '网络不稳，正在重试（${((progress ?? 0) * 3).round()}/3）',
          _ => null,
        };
        if (text != null) statusText.value = text;
      },
    );
  }

  Future<void> _review(String entityId) async {
    try {
      final status = await ModerationService().requestAutoReview(entityId);
      if (status == 'pending') {
        showGlobalToast(
          '内容审核中，通过后其他人才能看到',
          duration: const Duration(seconds: 4),
        );
      }
    } catch (error) {
      debugPrint('后台审核触发失败: $error');
    }
    finishedTick.value++;
  }

  static void clearFailure() => failed.value = 0;
}
