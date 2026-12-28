import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readNativeFile(String? path) async {
  if (path == null || path.isEmpty) throw ArgumentError('Missing native file path');
  return Uint8List.fromList(await File(path).readAsBytes());
}
