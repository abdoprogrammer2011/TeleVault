import 'package:flutter_test/flutter_test.dart';
import 'package:televault/upload_progress.dart';

void main() {
  test('progress fraction is clamped and handles an unknown total', () {
    const progress = UploadProgress(
      fileName: 'archive.zip',
      phase: UploadPhase.transferring,
      chunkIndex: 1,
      totalChunks: 2,
      uploadedBytes: 120,
      totalBytes: 100,
      bytesPerSecond: 50,
      remaining: Duration(seconds: 1),
      retryCount: 0,
      message: 'Uploading',
    );
    expect(progress.fraction, 1);
  });

  test('formats ETA and transfer sizes for the transfer dock', () {
    expect(formatRemaining(const Duration(seconds: 74)), '1m 14s left');
    expect(formatByteCount(1024 * 1024), '1.0 MB');
    expect(formatTransferRate(1024 * 1024), '1.00 MB/s');
  });
}
