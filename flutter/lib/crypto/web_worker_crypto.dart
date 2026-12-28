// ignore: avoid_web_libraries_in_flutter
import 'dart:js_interop';

@JS('Worker')
extension type Worker(JSObject _) implements JSObject {
  external factory Worker(String url);
  external void postMessage(JSAny message, JSArray<JSObject> transfer);
  external set onmessage(JSFunction callback);
}

class WebCryptoWorkerClient {
  final Worker worker;

  WebCryptoWorkerClient()
      : worker = Worker('televault_crypto_worker.js');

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
    }.jsify()!;
    worker.postMessage(message, JSArray<JSObject>());
  }
}
