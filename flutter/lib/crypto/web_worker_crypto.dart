import 'dart:js_interop';
import 'package:web/web.dart' as web;

class WebCryptoWorkerClient {
  final web.Worker worker;

  WebCryptoWorkerClient()
      : worker = web.Worker('televault_crypto_worker.js'.toJS);

  void encrypt({
    required String requestId,
    required JSUint8Array fileId,
    required JSUint8Array versionId,
    required JSUint8Array chunkId,
    required int chunkIndex,
    required bool isLast,
    required JSUint8Array fileKey,
    required JSArrayBuffer plaintext,
  }) {
    final message = <String, JSAny>{
      'type': 'encrypt-request'.toJS,
      'requestId': requestId.toJS,
      'fileId': fileId,
      'versionId': versionId,
      'chunkId': chunkId,
      'chunkIndex': chunkIndex.toJS,
      'isLast': isLast.toJS,
      'fileKey': fileKey,
      'plaintext': plaintext,
      'formatVersion': 1.toJS,
    }.jsify();
    worker.postMessage(message);
  }
}
