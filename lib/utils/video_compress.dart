import 'dart:typed_data';

import 'video_compress_stub.dart'
    if (dart.library.js_interop) 'video_compress_web.dart'
    as impl;

/// 浏览器端把视频压成 720p H.264 MP4。
///
/// 返回 null 表示当前浏览器不支持 WebCodecs、解码/编码失败或脚本加载失败——
/// 调用方应当静默回退到上传原片，不给用户任何提示。
Future<Uint8List?> compressVideoBytes(Uint8List bytes) => impl.compressVideoBytes(bytes);
