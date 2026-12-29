import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

class TeleVaultKeyManager {
  static Uint8List randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  }

  static Future<SecretKey> deriveArgon2id(String password, Uint8List salt) async {
    final kdf = Argon2id(memory: 19456, parallelism: 1, iterations: 2, hashLength: 32);
    return kdf.deriveKeyFromPassword(password: password, nonce: salt);
  }

  static Future<Uint8List> aesGcmEncrypt(SecretKey key, Uint8List plaintext, {Uint8List? aad}) async {
    final nonce = randomBytes(12);
    final box = await AesGcm.with256bits(nonceLength: 12).encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: aad ?? const <int>[],
    );
    return Uint8List.fromList([...nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  static Future<Uint8List> aesGcmDecrypt(SecretKey key, Uint8List envelope, {Uint8List? aad}) async {
    if (envelope.length < 28) throw ArgumentError('Invalid AES-GCM envelope');
    final nonce = Uint8List.sublistView(envelope, 0, 12);
    final ciphertext = Uint8List.sublistView(envelope, 12, envelope.length - 16);
    final mac = Uint8List.sublistView(envelope, envelope.length - 16);
    final box = SecretBox(ciphertext, nonce: nonce, mac: Mac(mac));
    final clear = await AesGcm.with256bits(nonceLength: 12).decrypt(
      box,
      secretKey: key,
      aad: aad ?? const <int>[],
    );
    return Uint8List.fromList(clear);
  }

  static Future<Map<String, dynamic>> createRegistrationEnvelopes({
    required String encryptionPassword,
    required String recoveryKey,
  }) async {
    final mk = randomBytes(32);
    final passwordSalt = randomBytes(16);
    final recoverySalt = randomBytes(16);
    final passwordKek = await deriveArgon2id(encryptionPassword, passwordSalt);
    final recoveryKek = await deriveArgon2id(recoveryKey, recoverySalt);
    final passwordWrap = await aesGcmEncrypt(passwordKek, mk);
    final recoveryWrap = await aesGcmEncrypt(recoveryKek, mk);
    final params = {'format': 1, 'memory': 19456, 'time': 2, 'parallelism': 1};
    return {
      'mk_password_wrap': base64Encode(passwordWrap),
      'mk_password_wrap_salt': base64Encode(passwordSalt),
      'mk_password_wrap_kdf_params': params,
      'mk_recovery_wrap': base64Encode(recoveryWrap),
      'mk_recovery_wrap_salt': base64Encode(recoverySalt),
      'mk_recovery_wrap_kdf_params': params,
      'mk': mk,
      'recovery_key': recoveryKey,
    };
  }

  static Future<SecretKey> deriveDedupSubkey(Uint8List mk) async {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: SecretKey(mk),
      nonce: Uint8List.fromList(List<int>.filled(16, 0)),
      info: utf8.encode('TeleVault Phase 2 per-user dedup v1'),
    );
  }

  static Future<Uint8List> perUserDedupHmac(Uint8List mk, Uint8List plaintext) async {
    final plaintextHash = await Sha256().hash(plaintext);
    return perUserDedupHmacFromHash(mk, plaintextHash.bytes);
  }

  static Future<Uint8List> perUserDedupHmacFromHash(
    Uint8List mk,
    List<int> plaintextHash,
  ) async {
    final subkey = await deriveDedupSubkey(mk);
    final mac = await Hmac.sha256().calculateMac(plaintextHash, secretKey: subkey);
    return Uint8List.fromList(mac.bytes);
  }

  static Future<Uint8List> unwrapMk({
    required String password,
    required String wrapBase64,
    required String saltBase64,
  }) async {
    final salt = base64Decode(saltBase64);
    final kek = await deriveArgon2id(password, Uint8List.fromList(salt));
    return aesGcmDecrypt(kek, Uint8List.fromList(base64Decode(wrapBase64)));
  }
}
