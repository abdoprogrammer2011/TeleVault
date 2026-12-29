import 'package:flutter_test/flutter_test.dart';
import 'package:televault/upload_config.dart';

void main() {
  test('default plaintext chunks fit safely within the ciphertext upload limit', () {
    expect(uploadChunkSizeBytes, inInclusiveRange(5 * 1024 * 1024, 10 * 1024 * 1024));
    expect(uploadChunkSizeBytes + chunkEnvelopeOverheadBytes, lessThan(maxCiphertextChunkSizeBytes));
    expect(maxCiphertextChunkSizeBytes, 19 * 1024 * 1024);
  });
}
