import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../media_service.dart';
import '../utils/app_messenger.dart';
import '../utils/image_compress.dart';
import 'moderation_service.dart';
import 'my_profile_store.dart';

/// 头像 / 背景图的后台上传。
///
/// 用户点「保存」立刻退出编辑页，这里继续跑：
/// 压缩 → 上传 OSS → 图片审核 → 通过才写入 user_profiles → 删掉旧文件。
/// 全部完成后弹「上传完毕」。
class ProfileMediaUploader {
  ProfileMediaUploader._();

  static final SupabaseClient _client = Supabase.instance.client;

  /// [avatar] / [cover] 传 null 表示这一张没改。
  static Future<void> upload({
    required String userId,
    PlatformFile? avatar,
    PlatformFile? cover,
  }) async {
    if (avatar == null && cover == null) return;

    var allOk = true;
    if (avatar != null) {
      final ok = await _uploadOne(
        userId: userId,
        file: avatar,
        kind: _ProfileMediaKind.avatar,
      );
      allOk = allOk && ok;
    }
    if (cover != null) {
      final ok = await _uploadOne(
        userId: userId,
        file: cover,
        kind: _ProfileMediaKind.cover,
      );
      allOk = allOk && ok;
    }

    await MyProfileStore.load(force: true);
    MyProfileStore.changedTick.value++;
    if (allOk) showGlobalToast('上传完毕');
  }

  static Future<bool> _uploadOne({
    required String userId,
    required PlatformFile file,
    required _ProfileMediaKind kind,
  }) async {
    final label = kind.label;
    try {
      final bytes = await _compress(file, maxWidth: kind.maxWidth);
      final mime = lookupMimeType(file.name) ?? 'application/octet-stream';

      final info = await MediaService().getProfileUploadInfo(
        ownerType: kind.ownerType,
        ownerId: userId,
        filename: p.basename(file.name),
        contentType: mime,
      );
      final uploadUrl = info['uploadUrl'] as String?;
      final publicUrl = info['publicUrl'] as String?;
      if (uploadUrl == null || uploadUrl.isEmpty ||
          publicUrl == null || publicUrl.isEmpty) {
        throw Exception('获取上传地址失败');
      }

      await _putBytes(uploadUrl, bytes, mime);

      // 审核不过就把刚传的删掉，原来是哪张还是哪张。
      final passed = await ModerationService().moderateImage(publicUrl);
      if (passed == false) {
        await MediaService().deleteOssUrl(publicUrl);
        showGlobalToast('$label未通过审核，请换一张');
        return false;
      }

      // 先把旧地址读出来，等新地址写成功后再删旧对象。
      final field = kind.column;
      final row = await _client
          .from('user_profiles')
          .select(field)
          .eq('id', userId)
          .maybeSingle();
      final oldUrl = (row?[field] as String?)?.trim() ?? '';

      await _client
          .from('user_profiles')
          .update({field: publicUrl})
          .eq('id', userId);

      if (oldUrl.isNotEmpty && oldUrl != publicUrl) {
        unawaited(MediaService().deleteOssUrl(oldUrl));
      }
      return true;
    } catch (error) {
      debugPrint('$label上传失败: $error');
      showGlobalToast('$label上传失败，请重试');
      return false;
    }
  }

  static Future<Uint8List> _compress(
    PlatformFile file, {
    required int maxWidth,
  }) async {
    final mime = lookupMimeType(file.name) ?? '';
    if (!mime.startsWith('image/')) return _readBytes(file);
    return compressPickedImage(file, maxWidth: maxWidth);
  }

  static Future<Uint8List> _readBytes(PlatformFile file) async {
    final bytes = file.bytes;
    if (bytes != null) return bytes;
    throw Exception('无法读取文件内容（${file.name}）');
  }

  static Future<void> _putBytes(
    String uploadUrl,
    Uint8List bytes,
    String contentType,
  ) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 60),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    await dio.put(
      uploadUrl,
      data: bytes,
      options: Options(
        headers: {
          'content-type': contentType,
          'content-length': bytes.length.toString(),
        },
      ),
    );
  }
}

enum _ProfileMediaKind {
  avatar('avatar', 'avatar_url', 400, '头像'),
  cover('cover', 'background_url', 1080, '背景图');

  const _ProfileMediaKind(this.ownerType, this.column, this.maxWidth, this.label);

  final String ownerType;
  final String column;
  final int maxWidth;
  final String label;
}
