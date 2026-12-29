import 'dart:isolate';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:cryptography/cryptography.dart';

class ChunkEnvelope {
  final Uint8List header;
  final Uint8List nonce;
  final Uint8List ciphertextAndTag;

  const ChunkEnvelope(this.header, this.nonce, this.ciphertextAndTag);
}

Uint8List canonicalAad({
  required List<int> fileId,
  required List<int> versionId,
  required List<int> chunkId,
  required int chunkIndex,
  required bool isLast,
  required int formatVersion,
}) {
  final out = BytesBuilder();
  out.add(ascii.encode('TELEVault'));
  out.addByte(formatVersion);
  out.add(fileId);
  out.add(versionId);
  out.add(chunkId);
  for (var i = 7; i >= 0; i--) {
    out.addByte((chunkIndex >> (i * 8)) & 0xff);
  }
  out.addByte(isLast ? 1 : 0);
  return out.takeBytes();
}

Future<SecretKey> deriveEncryptionKey({
  required String password,
  required List<int> salt,
}) async {
  final kdf = Argon2id(
    memory: 19456,
    parallelism: 1,
    iterations: 2,
    hashLength: 32,
  );
  return kdf.deriveKeyFromPassword(password: password, nonce: salt);
}

Future<ChunkEnvelope> encryptChunk({
  required List<int> fileKey,
  required List<int> fileId,
  required List<int> versionId,
  required List<int> chunkId,
  required int chunkIndex,
  required bool isLast,
  required List<int> plaintext,
}) async {
  final nonce = Uint8List(12);
  final random = Random.secure();
  for (var i = 0; i < nonce.length; i++) {
    nonce[i] = random.nextInt(256);
  }
  final aad = canonicalAad(
    fileId: fileId, versionId: versionId, chunkId: chunkId,
    chunkIndex: chunkIndex, isLast: isLast, formatVersion: 1,
  );
  final box = await AesGcm.with256bits(nonceLength: 12).encrypt(
    plaintext,
    secretKey: SecretKey(fileKey),
    nonce: nonce,
    aad: aad,
  );
  final header = BytesBuilder();
  header.add(ascii.encode('TELEVault'));
  header.addByte(1);
  header.add(fileId);
  header.add(versionId);
  header.add(chunkId);
  for (var i = 7; i >= 0; i--) {
    header.addByte((chunkIndex >> (i * 8)) & 0xff);
  }
  header.addByte(isLast ? 1 : 0);
  header.add(nonce);
  final ciphertextAndTag = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  return ChunkEnvelope(header.takeBytes(), nonce, ciphertextAndTag);
}

Future<ChunkEnvelope> encryptChunkOffUiThread({
  required List<int> fileKey,
  required List<int> fileId,
  required List<int> versionId,
  required List<int> chunkId,
  required int chunkIndex,
  required bool isLast,
  required List<int> plaintext,
}) async {
  if (kIsWeb) {
    return encryptChunk(
      fileKey: fileKey,
      fileId: fileId,
      versionId: versionId,
      chunkId: chunkId,
      chunkIndex: chunkIndex,
      isLast: isLast,
      plaintext: plaintext,
    );
  }

  final result = await Isolate.run(() async {
    final envelope = await encryptChunk(
      fileKey: fileKey,
      fileId: fileId,
      versionId: versionId,
      chunkId: chunkId,
      chunkIndex: chunkIndex,
      isLast: isLast,
      plaintext: plaintext,
    );
    return [envelope.header, envelope.nonce, envelope.ciphertextAndTag];
  });
  return ChunkEnvelope(result[0], result[1], result[2]);
}

Future<Uint8List> sha256OffUiThread(List<int> bytes) async {
  if (kIsWeb) return Uint8List.fromList((await Sha256().hash(bytes)).bytes);
  return Isolate.run(() async {
    final hash = await Sha256().hash(bytes);
    return Uint8List.fromList(hash.bytes);
  });
}
