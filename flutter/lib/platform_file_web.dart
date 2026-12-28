import 'dart:typed_data';

Future<Uint8List> readNativeFile(String? path) {
  throw UnsupportedError('Web uploads use PlatformFile.bytes');
}
