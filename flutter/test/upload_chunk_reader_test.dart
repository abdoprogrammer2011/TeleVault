import 'package:flutter_test/flutter_test.dart';
import 'package:televault/upload_chunk_reader.dart';

void main() {
  test('reads fixed-size chunks across arbitrary stream boundaries', () async {
    final reader = UploadChunkReader(Stream.fromIterable([
      [1, 2],
      [3, 4, 5, 6, 7],
      [8],
    ]));

    expect(await reader.next(3), [1, 2, 3]);
    expect(await reader.next(3), [4, 5, 6]);
    expect(await reader.next(3), [7, 8]);
    expect(await reader.next(3), isNull);
  });

  test('returns null for an empty stream', () async {
    final reader = UploadChunkReader(const Stream.empty());
    expect(await reader.next(8), isNull);
  });
}
