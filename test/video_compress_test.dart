import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/utils/video_compress.dart';

void main() {
  test('非 Web 环境压缩返回 null，调用方应静默回退上传原片', () async {
    final result = await compressVideoBytes(Uint8List.fromList([1, 2, 3]));
    expect(result, isNull);
  });
}
