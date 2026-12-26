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

/// 媒体处理阶段回调。
///
/// [phase]：`compressing` 压缩中 / `uploading` 上传中 / `retrying` 重试中；
/// [progress]：0..1，压缩阶段为 null。
typedef MediaUploadProgress = void Function(String phase, double? progress);

/// 视频上传上限。
///
/// 浏览器端会先把视频压成 720p H.264，但原文件仍然要先读进浏览器内存再解码，
/// 手机上太大的文件有内存被打爆的风险；不支持 WebCodecs 的浏览器则会真的上传原片。
/// 200MB 对 1 分钟 1080p 或 30 秒 4K 足够，再大请让用户先裁剪。
const int maxVideoBytes = 200 * 1024 * 1024;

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
    MediaUploadProgress? onProgress,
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
        '视频 ${mb}MB 太大了，请控制在 200MB 以内（发布时会自动压成 720p）。',
      );
    }

    // .MOV 不再在选文件时一刀切拒绝：浏览器端会先尝试转成 720p 的 MP4，
    // 转不了（比如安卓 Chrome 解不了 HEVC）才在 _uploadFileToEntity 里报错。

    return _uploadFileToEntity(
      file: file,
      userId: userId,
      entityId: entityId,
      maxWidth: maxWidth,
      quality: quality,
      onProgress: onProgress,
    );
  }

  /// 管理员专用：只把图片压缩后传到 OSS，返回 {url, object_key, metadata}。
  ///
  /// 水军人设的头像/背景/帖子配图都走这里：不写 media 表（帖子配图由
  /// `admin_persona_publish` RPC 统一写入，user_id 是人设而不是管理员）。
  Future<Map<String, dynamic>> uploadStandaloneImage({
    required PlatformFile file,
    String ownerType = 'files',
    int maxWidth = 1080,
    int quality = 80,
    MediaUploadProgress? onProgress,
  }) async {
    final mimeType = lookupMimeType(file.name) ?? 'application/octet-stream';
    if (!mimeType.startsWith('image/')) {
      throw UnsupportedVideoException('人设账号发布暂只支持图片');
    }
    onProgress?.call('compressing', null);
    final Map<String, dynamic> compressed;
    if (file.bytes != null) {
      compressed = await compute(_compressImageBytesIsolate, {
        'bytes': file.bytes!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
    } else if (file.path != null) {
      compressed = await compute(_compressImageIsolate, {
        'path': file.path!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
    } else {
      throw Exception('无法读取图片内容');
    }
    final bytes = compressed['bytes'] as Uint8List;
    final width = compressed['width'] as int?;
    final height = compressed['height'] as int?;
    final effectiveMime = _looksLikeJpeg(bytes) ? 'image/jpeg' : mimeType;
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw StateError('请先登录');

    final info = await getProfileUploadInfo(
      ownerType: ownerType,
      ownerId: uid,
      filename: p.basename(file.name),
      contentType: effectiveMime,
    );
    final uploadUrl = info['uploadUrl']?.toString() ?? '';
    final publicUrl = info['publicUrl']?.toString() ?? '';
    final objectKey = info['objectKey']?.toString() ?? '';
    if (uploadUrl.isEmpty || publicUrl.isEmpty) {
      throw Exception('获取上传地址失败');
    }
    await _putToOss(
      uploadUrl,
      bytes,
      effectiveMime,
      onProgress: (sent, total) {
        onProgress?.call('uploading', total > 0 ? sent / total : null);
      },
    );
    return {
      'url': publicUrl,
      'object_key': objectKey,
      'media_type': 'image',
      'metadata': {
        'size_bytes': bytes.length,
        'content_type': effectiveMime,
        if (width != null && height != null) ...{
          'width': width,
          'height': height,
        },
      },
    };
  }

  /// 实际的文件上传逻辑
  Future<MediaModel> _uploadFileToEntity({
    required PlatformFile file,
    required String userId,
    required String entityId,
    required int maxWidth,
    required int quality,
    MediaUploadProgress? onProgress,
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
    // 压缩结果顺手带上宽高：存进 media.metadata，信息流按真实比例排版图片/视频。
    int? metaWidth;
    int? metaHeight;
    Uint8List bytes;
    if (mediaType == 'image' && file.bytes != null) {
      final result = await compute(_compressImageBytesIsolate, {
        'bytes': file.bytes!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
      bytes = result['bytes'] as Uint8List;
      metaWidth = result['width'] as int?;
      metaHeight = result['height'] as int?;
    } else if (mediaType == 'image' && file.path != null) {
      final result = await compute(_compressImageIsolate, {
        'path': file.path!,
        'quality': quality,
        'maxWidth': maxWidth,
      });
      bytes = result['bytes'] as Uint8List;
      metaWidth = result['width'] as int?;
      metaHeight = result['height'] as int?;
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
      // .MOV 例外：原片浏览器多半播不了，压不了时宁可直接报错也不上传死文件。
      final lowerName = file.name.toLowerCase();
      final isQuickTime =
          mimeType == 'video/quicktime' || lowerName.endsWith('.mov');
      onProgress?.call('compressing', null);
      final compressed = await compressVideo(bytes);
      if (compressed != null &&
          compressed.bytes.isNotEmpty &&
          (isQuickTime || compressed.bytes.length < bytes.length)) {
        bytes = compressed.bytes;
        metaWidth = compressed.width;
        metaHeight = compressed.height;
        effectiveMime = 'video/mp4';
        uploadName = '${p.basenameWithoutExtension(file.name)}.mp4';
      } else if (isQuickTime) {
        throw UnsupportedVideoException(
          '这段 .MOV 视频浏览器端转不了（可能是 HEVC 编码），'
          '请在相册里导出成 MP4 再上传。',
        );
      }
    }

    // 3. 取签名地址并上传到 OSS：失败会自动重试，每次重试都拿新的签名地址
    //    （OSS 链接 60 秒就过期，重试旧地址必然 403）。
    print('   ☁️ 上传到 OSS...');
    final uploadInfo = await _uploadWithRetry(
      bytes: bytes,
      filename: uploadName,
      contentType: effectiveMime,
      entityType: 'entity', // 使用通用 entity_type
      ownerId: userId,
      entityId: entityId,
      onProgress: onProgress,
    );
    final publicUrl = uploadInfo['publicUrl'];
    if (publicUrl == null) {
      throw Exception('上传信息不完整');
    }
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
      // 宽高也一并存下：信息流里视频卡片要按真实比例排版。
      'metadata': {
        'size_bytes': bytes.length,
        'content_type': effectiveMime,
        if (metaWidth != null && metaHeight != null) ...{
          'width': metaWidth,
          'height': metaHeight,
        },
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

  /// 取签名地址并 PUT 到 OSS，最多试 3 次。
  ///
  /// 每次重试都重新调一次 get-oss-upload-url：它生成的签名 60 秒就过期，
  /// 复用旧地址的话第二次尝试会直接 403。
  Future<Map<String, dynamic>> _uploadWithRetry({
    required Uint8List bytes,
    required String filename,
    required String contentType,
    required String entityType,
    required String ownerId,
    String? entityId,
    MediaUploadProgress? onProgress,
  }) async {
    const int maxAttempts = 3;
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        if (attempt > 1) {
          onProgress?.call('retrying', attempt / maxAttempts);
        }
        final uploadInfo = await _getUploadInfo(
          filename: filename,
          contentType: contentType,
          entityType: entityType,
          ownerId: ownerId,
          entityId: entityId,
        );
        final uploadUrl = uploadInfo['uploadUrl']?.toString() ?? '';
        if (uploadUrl.isEmpty || uploadInfo['publicUrl'] == null) {
          throw Exception('上传信息不完整');
        }
        await _putToOss(
          uploadUrl,
          bytes,
          contentType,
          onProgress: (sent, total) {
            onProgress?.call(
              'uploading',
              total > 0 ? (sent / total).clamp(0.0, 1.0) : null,
            );
          },
        );
        return uploadInfo;
      } catch (e) {
        lastError = e;
        debugPrint('上传第 $attempt/$maxAttempts 次失败: $e');
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
        }
      }
    }
    throw Exception('上传失败：$lastError');
  }

  /// 单次 PUT 到 OSS。
  ///
  /// 这里**不能设 connectTimeout**：dio 的 Web 适配器会把 XHR 的 timeout
  /// 设成 connectTimeout + receiveTimeout，之前只设了 connectTimeout=30s，
  /// 等于给整个上传加了 30 秒上限。现在只给一个宽松的整体上限，
  /// 同时用「连续 60 秒没有任何上传进度」来判定卡死，避免真的挂 15 分钟。
  Future<void> _putToOss(
    String uploadUrl,
    Uint8List bytes,
    String contentType, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final dio = Dio();
    dio.options.sendTimeout = const Duration(minutes: 15);
    dio.options.receiveTimeout = const Duration(minutes: 15);
    final cancelToken = CancelToken();
    var lastProgressAt = DateTime.now();
    final stallTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (DateTime.now().difference(lastProgressAt) > const Duration(seconds: 60)) {
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('上传停滞超过 60 秒');
        }
      }
    });
    try {
      final response = await dio.put(
        uploadUrl,
        data: bytes,
        cancelToken: cancelToken,
        onSendProgress: (sent, total) {
          lastProgressAt = DateTime.now();
          onProgress?.call(sent, total > 0 ? total : bytes.length);
        },
        options: Options(
          headers: {
            'content-type': contentType,
            'content-length': bytes.length.toString(),
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final status = response.statusCode ?? 0;
      if (status == 200 || status == 201 || status == 204) return;
      throw Exception('上传返回非成功状态码: $status');
    } finally {
      stallTimer.cancel();
      dio.close();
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
Map<String, dynamic> _compressImageIsolate(Map<String, dynamic> args) {
  final String path = args['path'] as String;
  final int quality = args['quality'] as int;
  final int maxWidth = args['maxWidth'] as int;

  final bytes = File(path).readAsBytesSync();
  final image = img.decodeImage(bytes);
  if (image == null) return {'bytes': bytes};
  final resized = image.width > maxWidth
      ? img.copyResize(image, width: maxWidth)
      : image;
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(resized, quality: quality)),
    'width': resized.width,
    'height': resized.height,
  };
}

Map<String, dynamic> _compressImageBytesIsolate(Map<String, dynamic> args) {
  final bytes = args['bytes'] as Uint8List;
  final quality = args['quality'] as int;
  final maxWidth = args['maxWidth'] as int;
  final image = img.decodeImage(bytes);
  if (image == null) return {'bytes': bytes};
  final resized = image.width > maxWidth
      ? img.copyResize(image, width: maxWidth)
      : image;
  return {
    'bytes': Uint8List.fromList(img.encodeJpg(resized, quality: quality)),
    'width': resized.width,
    'height': resized.height,
  };
}
