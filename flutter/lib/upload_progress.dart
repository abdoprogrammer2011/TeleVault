enum UploadPhase {
  preparing,
  transferring,
  finalizing,
  cancelling,
  cancelled,
  completed,
  failed,
}

class UploadProgress {
  final String fileName;
  final UploadPhase phase;
  final int chunkIndex;
  final int totalChunks;
  final int uploadedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final Duration? remaining;
  final int retryCount;
  final String message;

  const UploadProgress({
    required this.fileName,
    required this.phase,
    required this.chunkIndex,
    required this.totalChunks,
    required this.uploadedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
    required this.remaining,
    required this.retryCount,
    required this.message,
  });

  double get fraction =>
      totalBytes == 0 ? 0 : (uploadedBytes / totalBytes).clamp(0, 1).toDouble();

  UploadProgress copyWith({
    UploadPhase? phase,
    int? chunkIndex,
    int? uploadedBytes,
    double? bytesPerSecond,
    Duration? remaining,
    bool clearRemaining = false,
    int? retryCount,
    String? message,
  }) =>
      UploadProgress(
        fileName: fileName,
        phase: phase ?? this.phase,
        chunkIndex: chunkIndex ?? this.chunkIndex,
        totalChunks: totalChunks,
        uploadedBytes: uploadedBytes ?? this.uploadedBytes,
        totalBytes: totalBytes,
        bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
        remaining: clearRemaining ? null : remaining ?? this.remaining,
        retryCount: retryCount ?? this.retryCount,
        message: message ?? this.message,
      );
}

String formatByteCount(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = -1;
  do {
    value /= 1024;
    unit++;
  } while (value >= 1024 && unit < units.length - 1);
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

String formatTransferRate(double bytesPerSecond) =>
    '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(2)} MB/s';

String formatRemaining(Duration? duration) {
  if (duration == null) return 'Estimating time';
  final seconds = duration.inSeconds;
  if (seconds < 60) return '${seconds}s left';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '${minutes}m ${seconds % 60}s left';
  return '${minutes ~/ 60}h ${minutes % 60}m left';
}
