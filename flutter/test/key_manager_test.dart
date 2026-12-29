import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:televault/key_manager.dart';
import 'package:cryptography/cryptography.dart';

void main() {
  test('incremental plaintext hashing preserves the per-user dedup fingerprint', () async {
    final masterKey = Uint8List.fromList(List.generate(32, (index) => index));
    final first = Uint8List.fromList([1, 2, 3]);
    final second = Uint8List.fromList([4, 5]);
    final sink = Sha256().newHashSink()
      ..add(first)
      ..add(second)
      ..close();
    final plaintextHash = await sink.hash();

    expect(
      await TeleVaultKeyManager.perUserDedupHmacFromHash(masterKey, plaintextHash.bytes),
      await TeleVaultKeyManager.perUserDedupHmac(
        masterKey,
        Uint8List.fromList([...first, ...second]),
      ),
    );
  });
}
