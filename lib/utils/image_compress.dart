import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// 在后台 isolate 里把图片压成 JPEG。
///
/// 优先用内存字节：Web 端没有可读的文件路径。
Uint8List _compressImageIsolate(Map<String, dynamic> args) {
  final String? path = args['path'] as String?;
  final Uint8List? sourceBytes = args['bytes'] as Uint8List?;
  final int quality = args['quality'] as int;
  final int maxWidth = args['maxWidth'] as int;

  final bytes = sourceBytes ?? File(path!).readAsBytesSync();
  final image = img.decodeImage(bytes);
  if (image == null) return bytes;
  final resized = img.copyResize(image, width: maxWidth);
  return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
}

/// 有字节就按字节压缩，只有路径（移动端）才回退到读文件。
Future<Uint8List> compressPickedImage(
  PlatformFile file, {
  required int maxWidth,
  int quality = 80,
}) async {
  final bytes = file.bytes;
  if (bytes != null) {
    return compute(_compressImageIsolate, {
      'bytes': bytes,
      'quality': quality,
      'maxWidth': maxWidth,
    });
  }
  return compute(_compressImageIsolate, {
    'path': file.path,
    'quality': quality,
    'maxWidth': maxWidth,
  });
}
