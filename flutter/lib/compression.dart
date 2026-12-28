import 'dart:typed_data';
import 'package:archive/archive.dart';

const compressibleTextExtensions = {
  '.txt',
  '.json',
  '.csv',
  '.log',
  '.md',
};

Uint8List maybeCompress({
  required String fileName,
  required Uint8List plaintext,
  required bool userEnabled,
}) {
  final lowerName = fileName.toLowerCase();
  final extension = lowerName.contains('.')
      ? '.${lowerName.split('.').last}'
      : '';
  if (!userEnabled && !compressibleTextExtensions.contains(extension)) return plaintext;
  if (extension.isEmpty && !userEnabled) return plaintext;
  final encoded = GZipEncoder().encode(plaintext);
  if (encoded == null) throw StateError('Unable to compress plaintext');
  return Uint8List.fromList(encoded);
}

Uint8List decompressIfGzip(Uint8List ciphertext, {required bool compressed}) {
  if (!compressed) return ciphertext;
  return Uint8List.fromList(GZipDecoder().decodeBytes(ciphertext));
}
