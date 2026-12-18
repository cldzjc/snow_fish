import 'dart:typed_data';

import 'video_compress.dart';

/// 非 Web 平台没有 WebCodecs，直接走原片上传。
Future<CompressedVideo?> compressVideo(Uint8List bytes) async => null;
