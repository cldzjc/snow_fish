import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'video_compress.dart';

/// 由 web/index.html 注入：负责按需加载打包脚本，再把字节交给 WebCodecs 处理。
///
/// 打包脚本返回 `{ bytes, width, height }`；旧的只返回 `Uint8Array` 的情况也兼容。
@JS('skneoCompressVideo')
external JSPromise<JSAny?> _skneoCompressVideo(
  JSUint8Array bytes,
  JSNumber maxShortEdge,
  JSNumber bitrate,
);

/// 短边上限 720，约 720p。
const int _maxShortEdge = 720;

/// 720p 目标码率约 1.5Mbps：15 秒 ≈ 2.8MB，够手机看，上传也快些。
const int _targetBitrate = 1500000;

int? _toInt(JSAny? value) {
  if (value == null || !value.isA<JSNumber>()) return null;
  return (value as JSNumber).toDartDouble.round();
}

Future<CompressedVideo?> compressVideo(Uint8List bytes) async {
  try {
    final result = await _skneoCompressVideo(
      bytes.toJS,
      _maxShortEdge.toJS,
      _targetBitrate.toJS,
    ).toDart;
    if (result == null) return null;
    if (result.isA<JSUint8Array>()) {
      return CompressedVideo(bytes: (result as JSUint8Array).toDart);
    }
    if (!result.isA<JSObject>()) return null;
    final object = result as JSObject;
    final rawBytes = object.getProperty('bytes'.toJS);
    if (rawBytes == null || !rawBytes.isA<JSUint8Array>()) return null;
    return CompressedVideo(
      bytes: (rawBytes as JSUint8Array).toDart,
      width: _toInt(object.getProperty('width'.toJS)),
      height: _toInt(object.getProperty('height'.toJS)),
    );
  } catch (_) {
    return null;
  }
}
