import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/utils/custom_cropper.dart';

void main() {
  const frame = Size(320, 180); // 16:9

  test('同比例图片：不缩放时裁出整张图', () {
    final region = computeCropRegion(
      imageSize: const Size(1600, 900),
      frameSize: frame,
      baseSize: frame,
      scale: 1,
      offset: Offset.zero,
    );

    expect(region!.x, 0);
    expect(region.y, 0);
    expect(region.width, 1600);
    expect(region.height, 900);
  });

  test('方图进 16:9 框：裁掉上下多余部分并从中间取', () {
    // 1000x1000 的方图，cover 后显示尺寸 320x320，垂直居中 → 上边缘 y=-70
    final region = computeCropRegion(
      imageSize: const Size(1000, 1000),
      frameSize: frame,
      baseSize: const Size(320, 320),
      scale: 1,
      offset: const Offset(0, -70),
    );

    expect(region!.x, 0);
    expect(region.width, 1000);
    // 70 * (1000 / 320) = 218.75 → 219
    expect(region.y, 219);
    // 180 * (1000 / 320) = 562.5 → 563
    expect(region.height, 563);
    expect(region.y + region.height, lessThanOrEqualTo(1000));
  });

  test('放大两倍后居中：裁切区域变成原来的一半宽', () {
    final region = computeCropRegion(
      imageSize: const Size(1000, 1000),
      frameSize: frame,
      baseSize: const Size(320, 320),
      scale: 2,
      offset: const Offset(-160, -230),
    );

    expect(region!.x, 250);
    expect(region.y, 359);
    expect(region.width, 500);
    expect(region.height, 281);
  });

  test('拖到边缘时结果仍落在图片范围内', () {
    // baseSize 320x320、scale 1 → 最小偏移 (0, -140)
    final region = computeCropRegion(
      imageSize: const Size(1000, 1000),
      frameSize: frame,
      baseSize: const Size(320, 320),
      scale: 1,
      offset: const Offset(0, -140),
    );

    expect(region!.y, greaterThan(0));
    expect(region.y + region.height, lessThanOrEqualTo(1000));
  });

  test('尺寸非法时返回 null', () {
    expect(
      computeCropRegion(
        imageSize: const Size(100, 100),
        frameSize: Size.zero,
        baseSize: const Size(320, 320),
        scale: 1,
        offset: Offset.zero,
      ),
      isNull,
    );
  });
}
