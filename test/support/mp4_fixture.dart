import 'dart:typed_data';

/// Deterministic bytes shaped like a complete progressive MP4.
///
/// The file starts with a tiny `ftyp` box and is followed by one `mdat` box
/// covering the rest of [totalBytes]. Tests can compare any byte range against
/// this buffer while the source's MP4 integrity check still passes.
Uint8List mp4Fixture(int totalBytes) {
  final bytes = Uint8List.fromList(
    List<int>.generate(totalBytes, (index) => index % 251),
  );

  // ftyp box: size 24, 'dash' major brand, minor version, two brands.
  _writeBoxHeader(bytes, 0, 24, 'ftyp');
  bytes.setRange(8, 12, 'dash'.codeUnits);
  bytes.setRange(12, 16, const [0, 0, 0, 0]);
  bytes.setRange(16, 20, 'iso6'.codeUnits);
  bytes.setRange(20, 24, 'mp41'.codeUnits);

  // One mdat box covering the rest of the file.
  _writeBoxHeader(bytes, 24, totalBytes - 24, 'mdat');

  return bytes;
}

void _writeBoxHeader(Uint8List bytes, int offset, int size, String type) {
  bytes[offset] = (size >> 24) & 0xff;
  bytes[offset + 1] = (size >> 16) & 0xff;
  bytes[offset + 2] = (size >> 8) & 0xff;
  bytes[offset + 3] = size & 0xff;
  bytes.setRange(offset + 4, offset + 8, type.codeUnits);
}
