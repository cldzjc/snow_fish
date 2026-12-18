import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:dio/dio.dart';
import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart';
import 'supabase_client.dart';
import 'models/media_model.dart';
import 'utils/video_compress.dart';

/// 不支持的视频格式异常
class UnsupportedVideoException implements Exception {
  final String message;
  UnsupportedVideoException(this.message);

  @override
  String toString() => message;
}

/// 视频上传上限。
///
/// 视频不做压缩，是原文件直传 OSS，所以必须在客户端先挡住过大的文件，
/// 否则移动网络下会挂几分钟然后失败。100MB 对滑雪社区的短视频够用。
const int maxVideoBytes = 100 * 1024 * 1024;

/// 媒体服务类
/// 统一处理：选择 -> 压缩 -> 上传 -> 入库
class MediaService {
  static final SupabaseClient _client = SupabaseClientManager.instance;

  /// 选择和上传媒体文件
  /// 支持图片和视频
  /// 自动压缩图片（maxWidth: 1080px, quality: 80）
  /// 返回上传成功的 MediaModel 对象
  Future<MediaModel> uploadMedia({
    required String userId,
    required String entityId,
    required FileType fileType,
    int maxWidth = 1080,
    int quality = 80,
  }) async {
    // 1. 选择文件
    final result = await FilePicker.platform.pickFiles(type: fileType);
    if (result == null || result.files.isEmpty) {
      throw Exception('用户未选择文件');
    }

    final file = result.files.first;
    return _uploadFileToEntity(
      file: file,
      userId: userId,
      entityId: entityId,
      maxWidth: maxWidth,
      quality: quality,
    );
  }

  /// 上传已选择的媒体文件（使用 PlatformFile）
  /// 用于在发布流程中上传用户已选择的文件
  Future<MediaModel> uploadMediaFile({
    required PlatformFile file,
    required String userId,
    required String entityId,
    int maxWidth = 1080,
    int quality = 80,
  }) async {
    // 检查是否为第三方应用视频
    final mimeType = lookupMimeType(file.name) ?? 'application/octet-stream';
    final isVideo = mimeType.startsWith('video');
    final fileName = file.name.toLowerCase();

    if (isVideo &&
        (fileName.contains('wx_camera') || fileName.contains('douyin'))) {
      // 返回警告信息，让调用方处理
      print('⚠️ 检测到 WeChat/抖音 视频：${file.name}');
      throw UnsupportedVideoException('暂不支持微信/抖音拍摄的视频上传哦，麻烦上传系统相机视频或转码为H.264');
    }

    if (isVideo && file.size > maxVideoBytes) {
      final mb = (file.size / 1024 / 1024).toStringAsFixed(0);
      throw UnsupportedVideoException(
        '视频 ${mb}MB 太大了，请控制在 100MB 以内（可以先用手机自带相册裁剪一下）。',
      );
    }

    // iPhone 默认用 HEVC 编码拍视频，容器是 .mov。浏览器基本都解不了 HEVC，
    // 与其让它传上去谁都播不出来，不如在选完文件时就说明白。
    if (isVideo &&
        (mimeType == 'video/quicktime' ||
            fileName.endsWith('.mov'))) {
      throw UnsupportedVideoException(
        '这段视频是 .MOV 格式（iPhone 默认），浏览器里大多无法播放。'
        '请在相册里「编辑 → 存储为新剪辑」或用其他 App 导出成 MP4 再上传。',
      );
    }

    return _uploadFileToEntity(
      file: file,
      userId: userId,
      entityId: entityId,
      maxWidth: maxWidth,
      quality: quality,
    );
  }

  /// 实际的文件上传逻辑
  Future<MediaModel> _uploadFileToEntity({
    required PlatformFile file,
    required String userId,
    required String entityId,
    required int maxWidth,
    required int quality,
  }) async {
    final mimeType = lookupMimeType(file.name) ?? 'application/octet-stream';
    final mediaType = mimeType.startsWith('image') ? 'image' : 'video';

    print('📁 文件上传: ${file.name}');
    print('   MIME type: $mimeType');
    print('   Media type: $mediaType');
    print('   文件大小: ${file.size} bytes');

    // 视频格式检查
    if (mediaType == 'video') {
      print('   ⚠️ 警告：上传的是视频文件');
      print('      建议使用系统相机录制的视频，避免使用第三方应用录制的视频');
      print('      微信、抖音等应用的视频可能使用特殊编码格式导致兼容性问题');

      if (file.name.toLowerCase().contains('wx_camera') ||
          file.name.toLowerCase().contains('douyin')) {
        print('      ⚠️ 检测到第三方应用视频，可能出现播放问题');
      }
    }

    // 2. 压缩（图片重编码 / 视频浏览器端压成 720p）
    Uint8List bytes;
    if (mediaType == 'image' && file.bytes != null) {
      bytes = await compute(_compressImageBytesIsolate, {
        'bytes': file.bytes!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
    } else if (mediaType == 'image' && file.path != null) {
      bytes = await compute(_compressImageIsolate, {
        'path': file.path!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
    } else {
      bytes = await _readFileBytes(file);
    }

    var effectiveMime = mimeType;
    var uploadName = p.basename(file.name);

    // 压缩步骤会把图片重新编码成 JPEG，此时上报的 content-type 必须跟着改，
    // 否则 OSS 会按原扩展名（png/heic 等）标注 Content-Type，浏览器无法显示。
    if (mediaType == 'image' && _looksLikeJpeg(bytes)) {
      effectiveMime = 'image/jpeg';
    }

    if (mediaType == 'video') {
      // 浏览器支持 WebCodecs 就压成 720p H.264 再传；不支持 / 失败 / 压完反而更大，
      // 一律静默上传原片。压缩后的字节整份替换原文件，OSS 里只会存在压缩版。
      final compressed = await compressVideoBytes(bytes);
      if (compressed != null &&
          compressed.isNotEmpty &&
          compressed.length < bytes.length) {
        bytes = compressed;
        effectiveMime = 'video/mp4';
        uploadName = '${p.basenameWithoutExtension(file.name)}.mp4';
      }
    }

    // 3. 调用 Edge Function 获取上传 URL
    final uploadInfo = await _getUploadInfo(
      filename: uploadName,
      contentType: effectiveMime,
      entityType: 'entity', // 使用通用 entity_type
      ownerId: userId,
      entityId: entityId,
    );

    final uploadUrl = uploadInfo['uploadUrl'];
    final publicUrl = uploadInfo['publicUrl'];

    if (uploadUrl == null || publicUrl == null) {
      throw Exception('上传信息不完整');
    }

    // 4. 上传到 OSS
    print('   ☁️ 上传到 OSS...');
    await _uploadFileBytes(bytes, uploadUrl, effectiveMime);
    print('   ✅ OSS 上传成功');

    // 5. 向 media 表插入记录，关联到 entity_id
    final mediaId = _generateUUID();
    final newMedia = {
      'id': mediaId,
      'user_id': userId,
      'entity_id': entityId,
      'url': publicUrl,
      'media_type': mediaType,
      'object_key': uploadInfo['objectKey'],
      'sort_order': 0,
      // 体积记在库里：信息流判断「能不能自动播」就不用再发一次 HEAD，
      // 而 OSS 默认域名对 HEAD/Range 不发 CORS 头，那边根本问不出来。
      'metadata': {
        'size_bytes': bytes.length,
        'content_type': effectiveMime,
      },
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };

    print('   📝 插入 media 表记录:');
    print('      publicUrl: $publicUrl');
    print('      mediaType: $mediaType');

    final response = await _client
        .from('media')
        .insert(newMedia)
        .select()
        .single();

    print('   ✅ media 表插入成功');
    return MediaModel.fromJson(response);
  }

  /// 创建媒体记录到 media 表（直接使用 URL）
  Future<MediaModel> createMediaFromUrl({
    required String userId,
    required String entityId,
    required String url,
    required String mediaType,
    int sortOrder = 0,
    String? thumbnailUrl,
  }) async {
    try {
      final mediaId = _generateUUID();
      final newMedia = {
        'id': mediaId,
        'user_id': userId,
        'entity_id': entityId,
        'url': url,
        'thumbnail_url': thumbnailUrl,
        'media_type': mediaType,
        'sort_order': sortOrder,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      };

      final response = await _client
          .from('media')
          .insert(newMedia)
          .select()
          .single();

      return MediaModel.fromJson(response);
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  /// 获取实体的所有媒体
  Future<List<MediaModel>> getMediaByEntity(String entityId) async {
    try {
      final response = await _client
          .from('media')
          .select()
          .eq('entity_id', entityId)
          .order('sort_order', ascending: true);

      return (response as List)
          .map((m) => MediaModel.fromJson(m as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  /// 删除媒体记录
  Future<void> deleteMedia(String mediaId) async {
    try {
      await _client.functions.invoke(
        'delete-oss-object',
        body: jsonEncode({'media_id': mediaId}),
      );
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  /// 删除实体的所有媒体
  Future<void> deleteMediaByEntity(String entityId) async {
    try {
      await _client.functions.invoke(
        'delete-oss-object',
        body: jsonEncode({'entity_id': entityId}),
      );
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  /// 按公开 URL 删一个 OSS 对象（头像 / 背景图不进 media 表，只能这样删）。
  ///
  /// 对象 key 必须落在自己的 avatar / cover 目录下，由 edge function 校验；
  /// 传别人的地址会被拒绝，这里静默吞掉——删旧图失败不该影响主流程。
  Future<void> deleteOssUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    try {
      await _client.functions.invoke(
        'delete-oss-object',
        body: jsonEncode({'object_url': trimmed}),
      );
    } catch (e) {
      debugPrint('删除旧文件失败($trimmed): $e');
    }
  }

  /// 取头像 / 背景图的上传地址。
  ///
  /// [ownerType] 只能是 `avatar` 或 `cover`，对应 OSS 里各自的目录。
  Future<Map<String, dynamic>> getProfileUploadInfo({
    required String ownerType,
    required String ownerId,
    required String filename,
    required String contentType,
  }) async {
    try {
      final resp = await _client.functions.invoke(
        'get-oss-upload-url',
        body: jsonEncode({
          'filename': filename,
          'contentType': contentType,
          'owner_type': ownerType,
          'owner_id': ownerId,
        }),
      );
      final data = resp.data as Map<String, dynamic>?;
      if (data == null) throw Exception('获取上传地址失败');
      return data;
    } on FunctionException catch (fe) {
      throw Exception('Edge Function 调用失败 (${fe.status}): ${fe.toString()}');
    }
  }

  /// 更新媒体记录
  Future<void> updateMedia(String mediaId, Map<String, dynamic> updates) async {
    try {
      await _client.from('media').update(updates).eq('id', mediaId);
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  /// 调用 Edge Function 获取上传 URL
  /// 返回 {uploadUrl, publicUrl, objectKey}
  Future<Map<String, dynamic>> _getUploadInfo({
    required String filename,
    required String contentType,
    required String entityType,
    required String ownerId,
    String? entityId,
  }) async {
    final body = jsonEncode({
      'filename': filename,
      'contentType': contentType,
      'entity_type': entityType,
      'owner_id': ownerId,
      'entity_id': entityId,
    });

    try {
      final resp = await _client.functions.invoke(
        'get-oss-upload-url',
        body: body,
      );
      final data = resp.data as Map<String, dynamic>?;
      if (data == null) throw Exception('Edge function returned no data');
      return data;
    } on FunctionException catch (fe) {
      throw Exception("Edge Function 调用失败 (${fe.status}): ${fe.toString()}");
    } catch (e) {
      throw Exception('调用 Edge Function 失败: $e');
    }
  }

  /// 读取文件字节
  Future<Uint8List> _readFileBytes(PlatformFile file) async {
    if (file.bytes != null) return file.bytes!;
    if (file.path != null) return await File(file.path!).readAsBytes();
    throw Exception('File bytes unavailable for ${file.name}');
  }

  /// 上传文件字节到 OSS（流式 + 重试机制）
  /// 最多重试 10 次，采用指数退避策略
  Future<void> _uploadFileBytes(
    Uint8List bytes,
    String uploadUrl,
    String contentType,
  ) async {
    print('🔄 开始上传文件字节流:');
    print('   总大小: ${bytes.length} bytes');
    print('   URL: $uploadUrl');

    int retryCount = 0;
    const int maxRetries = 3;

    while (retryCount < maxRetries) {
      final dio = Dio();
      dio.options.connectTimeout = const Duration(seconds: 30);
      dio.options.sendTimeout = const Duration(seconds: 300);

      try {
        print('   🔄 上传尝试 ${retryCount + 1}/$maxRetries');

        final response = await dio.put(
          uploadUrl,
          data: bytes, // 直接传递字节，而不是流
          options: Options(
            headers: {
              'content-type': contentType,
              'content-length': bytes.length.toString(),
            },
            validateStatus: (status) => status != null && status < 500,
          ),
        );

        print('   响应状态码: ${response.statusCode}');

        if (response.statusCode == 200 ||
            response.statusCode == 201 ||
            response.statusCode == 204) {
          print('   ✅ 上传成功');
          dio.close();
          return; // 上传成功
        } else {
          throw Exception('上传返回非成功状态码: ${response.statusCode}');
        }
      } on DioException catch (e) {
        retryCount++;
        print('   ❌ DioException (${retryCount}/$maxRetries): ${e.message}');
        dio.close();

        if (retryCount >= maxRetries) {
          throw Exception('网络环境持续异常，已重试 $maxRetries 次仍失败: ${e.message}');
        }

        // 指数退避
        final delaySeconds = (retryCount * 2) + 5;
        print('   ⏳ 等待 ${delaySeconds}s 后重试...');
        await Future.delayed(Duration(seconds: delaySeconds));
      } catch (e) {
        retryCount++;
        print('   ❌ 错误 (${retryCount}/$maxRetries): $e');
        dio.close();

        if (retryCount >= maxRetries) {
          throw Exception('上传失败: $e');
        }

        final delaySeconds = (retryCount * 2) + 5;
        await Future.delayed(Duration(seconds: delaySeconds));
      }
    }
  }

  /// 生成 UUID
  String _generateUUID() {
    const chars = 'abcdef0123456789';
    final random = Random();
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replaceAllMapped(
      RegExp(r'[xy]'),
      (match) {
        final isX = match.group(0) == 'x';
        final value = isX
            ? random.nextInt(16)
            : (random.nextInt(16) & 0x3) | 0x8;
        return chars[value];
      },
    );
  }

  /// 统一的错误处理
  void _handleError(dynamic e) {
    final msg = e.toString();
    if (msg.contains('Failed host lookup') || msg.contains('SocketException')) {
      throw Exception('network: $e');
    }
    if (msg.contains('permission') ||
        msg.contains('403') ||
        msg.contains('forbidden') ||
        msg.contains('Unauthorized')) {
      throw Exception('permission: $e');
    }
  }
}

/// 判断字节流是否是 JPEG（FF D8 FF）。
bool _looksLikeJpeg(Uint8List bytes) =>
    bytes.length > 3 &&
    bytes[0] == 0xFF &&
    bytes[1] == 0xD8 &&
    bytes[2] == 0xFF;

// Top-level function for compute to compress images in a background isolate
Uint8List _compressImageIsolate(Map<String, dynamic> args) {
  final String path = args['path'] as String;
  final int quality = args['quality'] as int;
  final int maxWidth = args['maxWidth'] as int;

  final bytes = File(path).readAsBytesSync();
  final image = img.decodeImage(bytes);
  if (image == null) return bytes;
  final resized = img.copyResize(image, width: maxWidth);
  return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
}

Uint8List _compressImageBytesIsolate(Map<String, dynamic> args) {
  final bytes = args['bytes'] as Uint8List;
  final quality = args['quality'] as int;
  final maxWidth = args['maxWidth'] as int;
  final image = img.decodeImage(bytes);
  if (image == null) return bytes;
  final resized = image.width > maxWidth
      ? img.copyResize(image, width: maxWidth)
      : image;
  return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
}
