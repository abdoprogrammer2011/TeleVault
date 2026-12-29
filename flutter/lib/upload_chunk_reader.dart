import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

class UploadChunkReader {
  final StreamIterator<List<int>> _source;
  List<int>? _current;
  int _offset = 0;
  bool _ended = false;

  UploadChunkReader(Stream<List<int>> source) : _source = StreamIterator(source);

  Future<Uint8List?> next(int maxBytes) async {
    if (maxBytes <= 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    if (_ended) return null;

    final builder = BytesBuilder(copy: false);
    var length = 0;
    while (length < maxBytes) {
      if (_current == null || _offset == _current!.length) {
        if (!await _source.moveNext()) {
          _ended = true;
          break;
        }
        _current = _source.current;
        _offset = 0;
        if (_current!.isEmpty) continue;
      }

      final current = _current!;
      final count = math.min(maxBytes - length, current.length - _offset);
      builder.add(current.sublist(_offset, _offset + count));
      _offset += count;
      length += count;
    }

    if (length == 0) return null;
    return builder.takeBytes();
  }

  Future<void> cancel() async {
    _ended = true;
    await _source.cancel();
  }
}
