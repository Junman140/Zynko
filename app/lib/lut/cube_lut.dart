import 'dart:typed_data';

/// Parsed 3D .cube lookup data ready for native GPU texture upload.
class CubeLut {
  const CubeLut({
    required this.size,
    required this.title,
    required this.domainMin,
    required this.domainMax,
    required this.rgba32F,
  });

  final int size;
  final String? title;
  final List<double> domainMin;
  final List<double> domainMax;

  /// Little-endian RGBA float32 values in .cube row order (red changes fastest).
  final Uint8List rgba32F;

  static CubeLut parse(String source) {
    int? size;
    String? title;
    var domainMin = const [0.0, 0.0, 0.0];
    var domainMax = const [1.0, 1.0, 1.0];
    final samples = <List<double>>[];

    for (final rawLine in source.split(RegExp(r'\r?\n'))) {
      final line = rawLine.split('#').first.trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'\s+'));
      switch (parts.first.toUpperCase()) {
        case 'TITLE':
          title = parts.skip(1).join(' ').replaceAll('"', '').trim();
        case 'LUT_3D_SIZE':
          if (parts.length != 2) {
            throw const FormatException('LUT_3D_SIZE requires one dimension');
          }
          size = int.tryParse(parts[1]);
          if (size == null || !{17, 33, 65}.contains(size)) {
            throw const FormatException(
              'Only 17, 33, and 65 point 3D LUTs are supported',
            );
          }
        case 'DOMAIN_MIN':
          domainMin = _parseTriple(parts, 'DOMAIN_MIN');
        case 'DOMAIN_MAX':
          domainMax = _parseTriple(parts, 'DOMAIN_MAX');
        case 'LUT_1D_SIZE':
          throw const FormatException(
            '1D LUTs are not supported; use a 3D .cube LUT',
          );
        default:
          if (parts.length != 3) {
            throw FormatException('Unexpected .cube directive: ${parts.first}');
          }
          final sample = parts.map(double.tryParse).toList();
          if (sample.any((value) => value == null || !value.isFinite)) {
            throw const FormatException(
              'LUT samples must be finite RGB triples',
            );
          }
          samples.add(sample.cast<double>());
      }
    }

    final dimension = size;
    if (dimension == null) {
      throw const FormatException('Missing LUT_3D_SIZE directive');
    }
    final expectedSamples = dimension * dimension * dimension;
    if (samples.length != expectedSamples) {
      throw FormatException(
        'LUT has ${samples.length} samples; expected $expectedSamples for a $dimension³ cube',
      );
    }
    for (var channel = 0; channel < 3; channel++) {
      if (!domainMin[channel].isFinite ||
          !domainMax[channel].isFinite ||
          domainMax[channel] <= domainMin[channel]) {
        throw const FormatException(
          'Each DOMAIN_MAX value must exceed DOMAIN_MIN',
        );
      }
    }

    final buffer = ByteData(expectedSamples * 4 * Float32List.bytesPerElement);
    for (var sampleIndex = 0; sampleIndex < samples.length; sampleIndex++) {
      final sample = samples[sampleIndex];
      final offset = sampleIndex * 4 * Float32List.bytesPerElement;
      buffer.setFloat32(offset, sample[0], Endian.little);
      buffer.setFloat32(offset + 4, sample[1], Endian.little);
      buffer.setFloat32(offset + 8, sample[2], Endian.little);
      buffer.setFloat32(offset + 12, 1.0, Endian.little);
    }

    return CubeLut(
      size: dimension,
      title: title,
      domainMin: List.unmodifiable(domainMin),
      domainMax: List.unmodifiable(domainMax),
      rgba32F: buffer.buffer.asUint8List(),
    );
  }

  static List<double> _parseTriple(List<String> parts, String directive) {
    if (parts.length != 4) {
      throw FormatException('$directive requires three numeric values');
    }
    final values = parts.skip(1).map(double.tryParse).toList();
    if (values.any((value) => value == null || !value.isFinite)) {
      throw FormatException('$directive values must be finite numbers');
    }
    return values.cast<double>();
  }
}
