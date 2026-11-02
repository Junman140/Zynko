import 'dart:typed_data';

import 'package:camera_app/lut/cube_lut.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses a 17-point cube into native RGBA float data', () {
    final source = StringBuffer()
      ..writeln('TITLE "Neutral LUT"')
      ..writeln('LUT_3D_SIZE 17')
      ..writeln('DOMAIN_MIN 0 0.1 0')
      ..writeln('DOMAIN_MAX 1 0.9 1')
      ..writeln('# RGB values follow');
    for (var i = 0; i < 17 * 17 * 17; i++) {
      source.writeln('0.25 0.5 0.75');
    }

    final lut = CubeLut.parse(source.toString());
    final values = ByteData.sublistView(lut.rgba32F);
    expect(lut.size, 17);
    expect(lut.title, 'Neutral LUT');
    expect(lut.domainMin, [0, 0.1, 0]);
    expect(lut.domainMax, [1, 0.9, 1]);
    expect(lut.rgba32F.length, 17 * 17 * 17 * 4 * Float32List.bytesPerElement);
    expect(values.getFloat32(0, Endian.little), 0.25);
    expect(values.getFloat32(4, Endian.little), 0.5);
    expect(values.getFloat32(8, Endian.little), 0.75);
    expect(values.getFloat32(12, Endian.little), 1.0);
  });

  test('rejects unsupported dimensions, missing samples, and 1D LUTs', () {
    expect(() => CubeLut.parse('LUT_3D_SIZE 16\n'), throwsFormatException);
    expect(
      () => CubeLut.parse('LUT_3D_SIZE 17\n0 0 0\n'),
      throwsFormatException,
    );
    expect(() => CubeLut.parse('LUT_1D_SIZE 17\n'), throwsFormatException);
  });
}
