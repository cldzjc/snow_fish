import 'dart:js_interop';
import 'dart:typed_data';

/// 由 web/index.html 注入：负责按需加载打包脚本，再把字节交给 WebCodecs 处理。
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

Future<Uint8List?> compressVideoBytes(Uint8List bytes) async {
  try {
    final result = await _skneoCompressVideo(
      bytes.toJS,
      _maxShortEdge.toJS,
      _targetBitrate.toJS,
    ).toDart;
    if (result != null && result.isA<JSUint8Array>()) {
      return (result as JSUint8Array).toDart;
    }
    return null;
  } catch (_) {
    return null;
  }
}
