import 'dart:typed_data';

/// 非 Web 平台没有 WebCodecs，直接走原片上传。
Future<Uint8List?> compressVideoBytes(Uint8List bytes) async => null;
