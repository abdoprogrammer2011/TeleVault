import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FontFeature;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cryptography/cryptography.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'api_client.dart';
import 'key_manager.dart';
import 'crypto/native_crypto.dart';
import 'phase4_page.dart';
import 'upload_config.dart';
import 'upload_chunk_reader.dart';
import 'upload_progress.dart';

final _teleVaultThemeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
final _teleVaultRtl = ValueNotifier<bool>(false);

void main() {
  debugPrint('TeleVault: Dart main started');
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  runApp(const TeleVaultApp());
}

class TeleVaultApp extends StatelessWidget {
  const TeleVaultApp({super.key});
  @override
  Widget build(BuildContext context) {
    const lightScheme = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF2F5BEA),
      onPrimary: Color(0xFFFFFFFF),
      secondary: Color(0xFF2549C4),
      onSecondary: Color(0xFFFFFFFF),
      error: Color(0xFFA91F36),
      onError: Color(0xFFFFFFFF),
      surface: Color(0xFFFFFFFF),
      onSurface: Color(0xFF101A33),
      outline: Color(0xFFCBD5E1),
      outlineVariant: Color(0xFFDCE3EC),
      surfaceContainerHighest: Color(0xFFE7EDF5),
      tertiary: Color(0xFF7A4D00),
      onTertiary: Color(0xFFFFFFFF),
    );
    const darkScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFF2F5BEA),
      onPrimary: Color(0xFFFFFFFF),
      secondary: Color(0xFF7FA2FF),
      onSecondary: Color(0xFF0E1528),
      error: Color(0xFFFF9AA8),
      onError: Color(0xFF3A0B14),
      surface: Color(0xFF18223B),
      onSurface: Color(0xFFEAF0FA),
      outline: Color(0xFF34445F),
      outlineVariant: Color(0xFF2A3650),
      surfaceContainerHighest: Color(0xFF24324E),
      tertiary: Color(0xFFFFD48A),
      onTertiary: Color(0xFF3A2A00),
    );
    ThemeData buildTheme(ColorScheme scheme, bool dark) {
      return ThemeData(
        useMaterial3: true,
        brightness: scheme.brightness,
        colorScheme: scheme,
        scaffoldBackgroundColor: dark ? const Color(0xFF0E1528) : const Color(0xFFF3F6FA),
        dividerColor: scheme.outlineVariant,
        fontFamily: 'sans-serif',
        textTheme: ThemeData(brightness: scheme.brightness).textTheme.apply(
              bodyColor: scheme.onSurface,
              displayColor: scheme.onSurface,
            ),
        cardTheme: CardThemeData(
          color: scheme.surface,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: scheme.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: scheme.outline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: scheme.outline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: scheme.secondary, width: 2),
          ),
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: dark ? const Color(0xFF0E1528) : const Color(0xFFF3F6FA),
          foregroundColor: scheme.onSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: scheme.surface,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
        ),
      );
    }
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _teleVaultThemeMode,
      builder: (context, themeMode, _) => ValueListenableBuilder<bool>(
        valueListenable: _teleVaultRtl,
        builder: (context, rtl, _) => MaterialApp(
          title: 'TeleVault',
          theme: buildTheme(lightScheme, false),
          darkTheme: buildTheme(darkScheme, true),
          themeMode: themeMode,
          builder: (context, child) => Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HomePage(),
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final api = ApiClient(baseUrl: const String.fromEnvironment('TELEVAULT_API_URL', defaultValue: 'http://localhost:3000'));
  final email = TextEditingController();
  final loginPassword = TextEditingController();
  final encryptionPassword = TextEditingController();
  final totp = TextEditingController();
  final recoveryKey = TextEditingController();
  final searchController = TextEditingController();
  final trashFileIdController = TextEditingController();
  Uint8List? mk;
  bool loggedIn = false;
  bool restoringSession = true;
  int destination = 0;
  String status = '';
  bool uploading = false;
  final uploadState = ValueNotifier<UploadProgress?>(null);
  final _clockTick = ValueNotifier<DateTime>(DateTime.now());
  Timer? _progressFlushTimer;
  UploadProgress? _queuedUploadProgress;
  Completer<void>? _uploadAbort;
  UploadChunkReader? _activeFileReader;
  bool _cancelRequested = false;
  Timer? _telegramPollTimer;
  Timer? _clockTimer;
  Map<String, dynamic> _telegramStatus = {'state': 'unlinked'};
  DateTime? _telegramLinkExpiresAt;
  DateTime? _lastTelegramCheck;
  String? _telegramDeepLink;
  String? _telegramStatusError;
  bool _checkingTelegramStatus = false;
  final decryptedFileMetadata = <Map<String, String>>[];
  final decryptedFolderMetadata = <Map<String, String>>[];
  String? selectedFileId;
  List<Map<String, dynamic>> selectedVersions = [];

  @override
  void initState() {
    super.initState();
    restoreSession();
  }

  Future<void> restoreSession() async {
    try {
      if (await api.restoreSession()) {
        email.text = api.userEmail ?? '';
        status = 'Session restored. Enter your encryption password to unlock the vault.';
      }
    } catch (error) {
      status = 'Could not restore the saved session: $error';
    } finally {
      if (mounted) setState(() => restoringSession = false);
    }
  }

  Future<void> refreshFolders() async {
    if (mk == null) return;
    final response = await api.folders();
    decryptedFolderMetadata.clear();
    for (final row in (response['folders'] as List).cast<Map<String, dynamic>>()) {
      final envelope = Uint8List.fromList(base64Decode(row['encrypted_metadata'] as String));
      final clear = await TeleVaultKeyManager.aesGcmDecrypt(SecretKey(mk!), envelope);
      final metadata = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
      decryptedFolderMetadata.add({'id': row['id'].toString(), 'name': metadata['name'] as String});
    }
  }

  Future<void> login() async {
    try {
      if (api.keyRecord == null) {
        await api.login(email: email.text, password: loginPassword.text, totp: totp.text.isEmpty ? null : totp.text);
      }
      final record = api.keyRecord;
      if (record == null) throw StateError('The session did not provide the wrapped master key');
      mk = await TeleVaultKeyManager.unwrapMk(
        password: encryptionPassword.text,
        wrapBase64: record['mk_password_wrap'] as String,
        saltBase64: record['mk_password_wrap_salt'] as String,
      );
      await refreshFolders();
      var sessionStatus = 'Signed in';
      try {
        _telegramStatus = await api.telegramLinkStatus();
        _lastTelegramCheck = DateTime.now();
        _telegramLinkExpiresAt = _parseDate(_telegramStatus['code_expires_at']);
        _syncTelegramTimers();
      } catch (error) {
        sessionStatus = 'Signed in; Telegram status could not refresh: $error';
      }
      setState(() { loggedIn = true; status = sessionStatus; });
    } catch (e) {
      if (mounted) setState(() => status = e.toString());
    }
  }

  Future<void> signOut() async {
    var message = 'Signed out';
    try {
      await api.logout();
    } catch (error) {
      message = 'Signed out on this device; the server could not confirm revocation: $error';
    }
    mk = null;
    loggedIn = false;
    encryptionPassword.clear();
    loginPassword.clear();
    recoveryKey.clear();
    totp.clear();
    decryptedFileMetadata.clear();
    decryptedFolderMetadata.clear();
    selectedVersions = [];
    selectedFileId = null;
    if (mounted) {
      setState(() {
        status = message;
        destination = 0;
      });
    }
  }

  @override
  void dispose() {
    _requestUploadCancel();
    _progressFlushTimer?.cancel();
    _telegramPollTimer?.cancel();
    _clockTimer?.cancel();
    uploadState.dispose();
    _clockTick.dispose();
    api.close();
    email.dispose();
    loginPassword.dispose();
    encryptionPassword.dispose();
    totp.dispose();
    recoveryKey.dispose();
    searchController.dispose();
    trashFileIdController.dispose();
    super.dispose();
  }

  Future<void> register() async {
    try {
      final envelopes = await TeleVaultKeyManager.createRegistrationEnvelopes(
        encryptionPassword: encryptionPassword.text,
        recoveryKey: recoveryKey.text,
      );
      await api.register({
        'login_email': email.text,
        'login_password': loginPassword.text,
        'mk_password_wrap': envelopes['mk_password_wrap'],
        'mk_password_wrap_salt': envelopes['mk_password_wrap_salt'],
        'mk_password_wrap_kdf_params': envelopes['mk_password_wrap_kdf_params'],
        'mk_recovery_wrap': envelopes['mk_recovery_wrap'],
        'mk_recovery_wrap_salt': envelopes['mk_recovery_wrap_salt'],
        'mk_recovery_wrap_kdf_params': envelopes['mk_recovery_wrap_kdf_params'],
        'recovery_key_id': Uuid().v4(),
      });
      mk = envelopes['mk'] as Uint8List;
      setState(() => status = 'Account created. Sign in.');
    } catch (e) {
      setState(() => status = e.toString());
    }
  }

  Future<void> setupTotp() async {
    try {
      final result = await api.totpSetup();
      setState(() => status = 'TOTP secret: ${result['secret']}');
    } catch (e) {
      setState(() => status = e.toString());
    }
  }

  Future<void> enableTotp() async {
    try {
      await api.totpEnable(totp.text);
      setState(() => status = 'TOTP enabled');
    } catch (e) {
      setState(() => status = e.toString());
    }
  }

  Future<void> linkTelegram() async {
    try {
      final result = await api.telegramLinkStart();
      if (!mounted) return;
      setState(() {
        _telegramDeepLink = result['deep_link'] as String;
        _telegramLinkExpiresAt = _parseDate(result['expires_at']);
        _telegramStatus = {
          ..._telegramStatus,
          'state': 'pending',
          'code_expires_at': result['expires_at'],
        };
        _telegramStatusError = null;
        _lastTelegramCheck = DateTime.now();
        status = 'Telegram link created. Open it before it expires.';
      });
      _syncTelegramTimers();
    } catch (e) {
      if (mounted) setState(() => status = e.toString());
    }
  }

  Future<void> refreshTelegramStatus({bool silent = false}) async {
    if (_checkingTelegramStatus) return;
    _checkingTelegramStatus = true;
    try {
      final result = await api.telegramLinkStatus();
      if (mounted) {
        setState(() {
          _telegramStatus = result;
          _telegramLinkExpiresAt =
              _parseDate(result['code_expires_at']) ??
                  (result['state'] == 'linked' ? null : _telegramLinkExpiresAt);
          if (result['state'] == 'linked') _telegramDeepLink = null;
          _lastTelegramCheck = DateTime.now();
          _telegramStatusError = null;
          if (!silent) {
            status = switch (result['state']) {
              'linked' => 'Telegram linked successfully',
              'pending' => 'Waiting for Telegram to confirm the link',
              'expired' => 'The Telegram link expired. Create a new one.',
              'revoked' => 'Telegram link was revoked',
              _ => 'Telegram is not linked',
            };
          }
        });
        _syncTelegramTimers();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _telegramStatusError = error.toString();
          if (!silent) status = 'Could not refresh Telegram status: $error';
        });
      }
    } finally {
      _checkingTelegramStatus = false;
    }
  }

  void _syncTelegramTimers() {
    final pending = _telegramStatus['state'] == 'pending' &&
        _telegramLinkExpiresAt != null &&
        _telegramLinkExpiresAt!.isAfter(DateTime.now());
    if (pending) {
      _telegramPollTimer ??= Timer.periodic(
        const Duration(seconds: 4),
        (_) => refreshTelegramStatus(silent: true),
      );
      _clockTimer ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _clockTick.value = DateTime.now(),
      );
    } else {
      _telegramPollTimer?.cancel();
      _telegramPollTimer = null;
      _clockTimer?.cancel();
      _clockTimer = null;
    }
  }

  DateTime? _parseDate(dynamic value) {
    if (value is DateTime) return value.toLocal();
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }

  Future<void> _copyText(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$label copied')));
    }
  }

  Future<void> _openLink(String value, String label) async {
    final opened = await launchUrl(
      Uri.parse(value),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) throw StateError('Could not open $label');
  }

  void _reportUpload(UploadProgress progress, {bool immediate = false}) {
    if (!mounted) return;
    _queuedUploadProgress = progress;
    final terminal = progress.phase == UploadPhase.completed ||
        progress.phase == UploadPhase.cancelled ||
        progress.phase == UploadPhase.failed;
    if (immediate || terminal) {
      _progressFlushTimer?.cancel();
      _progressFlushTimer = null;
      _queuedUploadProgress = null;
      uploadState.value = progress;
      return;
    }
    _progressFlushTimer ??= Timer(const Duration(milliseconds: 120), () {
      _progressFlushTimer = null;
      final queued = _queuedUploadProgress;
      _queuedUploadProgress = null;
      if (mounted && queued != null) uploadState.value = queued;
    });
  }

  void cancelUpload() {
    if (!uploading || _cancelRequested) return;
    _requestUploadCancel();
  }

  void _requestUploadCancel() {
    if (!uploading || _cancelRequested) return;
    _cancelRequested = true;
    final abort = _uploadAbort;
    if (abort != null && !abort.isCompleted) abort.complete();
    final current = uploadState.value;
    if (current != null) {
      _reportUpload(
        current.copyWith(
          phase: UploadPhase.cancelling,
          message: 'Cancelling transfer…',
        ),
        immediate: true,
      );
    }
    unawaited(_activeFileReader?.cancel());
  }

  Future<void> createFolder() async {
    if (mk == null) return;
    final nameController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New encrypted folder'),
        content: TextField(controller: nameController, decoration: const InputDecoration(labelText: 'Folder name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, nameController.text), child: const Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final payload = await TeleVaultKeyManager.aesGcmEncrypt(
      SecretKey(mk!),
      Uint8List.fromList(utf8.encode(jsonEncode({'name': name}))),
    );
    await api.createFolder(base64Encode(payload));
    await refreshFolders();
  }

  Future<void> showVersions(String fileId) async {
    final response = await api.versions(fileId);
    setState(() {
      selectedFileId = fileId;
      selectedVersions = (response['versions'] as List).cast<Map<String, dynamic>>();
      destination = 5;
    });
  }

  Future<void> moveToTrash(String fileId) async {
    await api.trashFile(fileId);
    setState(() => status = 'Moved to trash. Purge is due after 30 days.');
  }

  Future<void> restoreTrash() async {
    final fileId = trashFileIdController.text.trim();
    if (fileId.isEmpty) return;
    await api.restoreFile(fileId);
    setState(() => status = 'File restored');
  }

  Future<void> purgeTrash() async {
    await api.purgeDueTrash();
    setState(() => status = 'Purge complete. Telegram ciphertext may remain because bots cannot reliably delete messages older than 48 hours.');
  }

  Future<void> pickAndUpload({String? existingFileId}) async {
    if (mk == null) {
      setState(() => status = 'Encryption key is not unlocked');
      return;
    }
    if (uploading) return;
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        withData: false,
        withReadStream: true,
      );
    } catch (error) {
      if (mounted) setState(() => status = 'Could not open the file picker: $error');
      return;
    }
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.single;
    final source = file.readStream;
    if (source == null) {
      if (mounted) {
        setState(() => status =
            'This platform did not provide a streaming file reader. Choose a smaller file or use a platform that supports streamed picking.');
      }
      return;
    }
    if (file.size <= 0) {
      if (mounted) setState(() => status = 'Selected file is empty or its size could not be determined');
      return;
    }
    if (uploadChunkSizeBytes + chunkEnvelopeOverheadBytes > maxCiphertextChunkSizeBytes) {
      if (mounted) setState(() => status = 'Configured upload chunk exceeds the Telegram ciphertext limit');
      return;
    }
    final reader = UploadChunkReader(source);
    final abort = Completer<void>();
    final totalChunks = (file.size + uploadChunkSizeBytes - 1) ~/ uploadChunkSizeBytes;
    final stopwatch = Stopwatch();
    final hashSink = Sha256().newHashSink();
    var uploadedBytes = 0;
    var currentChunk = 0;
    var retryCount = 0;
    _cancelRequested = false;
    _activeFileReader = reader;
    _uploadAbort = abort;
    if (mounted) {
      setState(() {
        uploading = true;
        status = 'Preparing encrypted upload';
      });
    }
    _reportUpload(
      UploadProgress(
        fileName: file.name,
        phase: UploadPhase.preparing,
        chunkIndex: 0,
        totalChunks: totalChunks,
        uploadedBytes: 0,
        totalBytes: file.size,
        bytesPerSecond: 0,
        remaining: null,
        retryCount: 0,
        message: 'Preparing encrypted upload',
      ),
      immediate: true,
    );
    try {
      final fileKey = TeleVaultKeyManager.randomBytes(32);
      final fileId = TeleVaultKeyManager.randomBytes(16);
      final versionId = TeleVaultKeyManager.randomBytes(16);
      final wrappedFileKey = await TeleVaultKeyManager.aesGcmEncrypt(SecretKey(mk!), fileKey);
      final metadata = await TeleVaultKeyManager.aesGcmEncrypt(
        SecretKey(fileKey),
        Uint8List.fromList(utf8.encode(jsonEncode({'name': file.name}))),
      );
      final fileIdDb = existingFileId ??
          (await api.createFile({
            'random_file_id': base64Encode(fileId),
            'encrypted_metadata': base64Encode(metadata),
          }))['file_id'] as String;
      final version = await api.createVersion(fileIdDb, {
        'random_version_id': base64Encode(versionId),
        'chunk_size': uploadChunkSizeBytes,
        'wire_budget': maxCiphertextChunkSizeBytes,
        'header_format': 'televault-chunk-v1',
        'algorithm': 'AES-256-GCM',
        'wrapped_file_key': base64Encode(wrappedFileKey),
        'encrypted_metadata': base64Encode(metadata),
      });
      if (existingFileId == null) {
        decryptedFileMetadata.add({'id': fileIdDb, 'name': file.name});
      }
      if (mounted) setState(() => destination = 1);
      _reportUpload(
        uploadState.value!.copyWith(
          phase: UploadPhase.transferring,
          message: 'Encrypting and sending chunks',
        ),
        immediate: true,
      );
      stopwatch.start();

      while (true) {
        if (_cancelRequested) break;
        final plaintext = await reader.next(uploadChunkSizeBytes);
        if (plaintext == null) break;
        final nextUploadedBytes = uploadedBytes + plaintext.length;
        if (nextUploadedBytes > file.size ||
            (plaintext.length < uploadChunkSizeBytes && nextUploadedBytes != file.size)) {
          throw StateError('File size changed while reading; upload stopped before sending an invalid final chunk.');
        }
        final isLast = nextUploadedBytes == file.size;
        final currentProgress = _queuedUploadProgress ?? uploadState.value!;
        _reportUpload(
          currentProgress.copyWith(
            chunkIndex: currentChunk + 1,
            message: 'Encrypting chunk ${currentChunk + 1} of $totalChunks',
          ),
        );
        hashSink.add(plaintext);
        final chunkId = TeleVaultKeyManager.randomBytes(16);
        final envelope = await encryptChunkOffUiThread(
          fileKey: fileKey,
          fileId: fileId,
          versionId: versionId,
          chunkId: chunkId,
          chunkIndex: currentChunk,
          isLast: isLast,
          plaintext: plaintext,
        );
        if (_cancelRequested) break;
        final bytes = Uint8List(envelope.header.length + envelope.ciphertextAndTag.length)
          ..setRange(0, envelope.header.length, envelope.header)
          ..setRange(
            envelope.header.length,
            envelope.header.length + envelope.ciphertextAndTag.length,
            envelope.ciphertextAndTag,
          );
        final hash = await sha256OffUiThread(bytes);
        final uploadResponse = await api.putChunk(
          fileId: fileIdDb,
          versionId: version['version_id'] as String,
          index: currentChunk,
          bytes: bytes,
          idempotencyKey: Uuid().v4(),
          chunkId: base64UrlEncode(chunkId),
          ciphertextHash: base64Encode(hash),
          isLast: isLast,
          abortTrigger: abort.future,
          isCancelled: () => _cancelRequested,
          onRetry: (_, delay) {
            retryCount++;
            final progress = _queuedUploadProgress ?? uploadState.value;
            if (progress != null) {
              _reportUpload(
                progress.copyWith(
                  retryCount: retryCount,
                  message: 'Retrying chunk ${currentChunk + 1} in ${delay.inSeconds}s',
                ),
              );
            }
          },
        );
        if (_cancelRequested) break;
        retryCount += (uploadResponse['telegram_retry_count'] as num?)?.toInt() ?? 0;
        uploadedBytes = nextUploadedBytes;
        currentChunk++;
        final elapsedSeconds = stopwatch.elapsed.inMilliseconds / 1000;
        final speed = elapsedSeconds <= 0 ? 0.0 : uploadedBytes / elapsedSeconds;
        final remainingBytes = file.size - uploadedBytes;
        final eta = speed <= 0
            ? null
            : Duration(seconds: (remainingBytes / speed).ceil());
        final current = _queuedUploadProgress ?? uploadState.value!;
        _reportUpload(
          current.copyWith(
            phase: UploadPhase.transferring,
            chunkIndex: currentChunk,
            uploadedBytes: uploadedBytes,
            bytesPerSecond: speed,
            remaining: eta,
            clearRemaining: eta == null,
            retryCount: retryCount,
            message: 'Chunk $currentChunk of $totalChunks confirmed',
          ),
        );
        if (mounted) setState(() {});
      }
      if (_cancelRequested) {
        _reportUpload(
          uploadState.value!.copyWith(
            phase: UploadPhase.cancelled,
            message: 'Cancelled locally; the in-flight chunk may still finish on the server',
            clearRemaining: true,
          ),
          immediate: true,
        );
        hashSink.close();
        _showToast('Upload cancelled locally; the in-flight chunk may still finish on the server');
        return;
      }
      if (uploadedBytes != file.size || currentChunk != totalChunks) {
        throw StateError('The selected file ended before all expected bytes were uploaded.');
      }
      _reportUpload(
        uploadState.value!.copyWith(
          phase: UploadPhase.finalizing,
          message: 'Finalizing integrity record',
        ),
        immediate: true,
      );
      hashSink.close();
      final plaintextHash = await hashSink.hash();
      var completionMessage = 'Upload complete';
      try {
        final fingerprint = await TeleVaultKeyManager.perUserDedupHmacFromHash(
          mk!,
          plaintextHash.bytes,
        );
        await api.storeDedup(
          base64Encode(fingerprint),
          version['version_id'] as String,
        );
      } catch (error) {
        completionMessage = 'Upload complete; integrity index update failed: $error';
      }
      _reportUpload(
        uploadState.value!.copyWith(
          phase: UploadPhase.completed,
          chunkIndex: totalChunks,
          uploadedBytes: file.size,
          remaining: Duration.zero,
          message: completionMessage,
        ),
        immediate: true,
      );
      _showToast(completionMessage);
      unawaited(HapticFeedback.mediumImpact());
      final completedState = uploadState.value;
      unawaited(Future<void>.delayed(const Duration(seconds: 6), () {
        if (mounted && identical(uploadState.value, completedState)) {
          uploadState.value = null;
        }
      }));
    } catch (error) {
      if (_cancelRequested) {
        _reportUpload(
          uploadState.value!.copyWith(
            phase: UploadPhase.cancelled,
            message: 'Cancelled locally; the in-flight chunk may still finish on the server',
            clearRemaining: true,
          ),
          immediate: true,
        );
        hashSink.close();
        _showToast('Upload cancelled locally; the in-flight chunk may still finish on the server');
      } else {
        final errorMessage = error.toString();
        _reportUpload(
          uploadState.value!.copyWith(
            phase: UploadPhase.failed,
            message: 'Upload stopped: $errorMessage',
            clearRemaining: true,
          ),
          immediate: true,
        );
        _showToast('Upload failed: $errorMessage');
      }
      if (mounted) setState(() {});
    } finally {
      await reader.cancel();
      _activeFileReader = null;
      _uploadAbort = null;
      _cancelRequested = false;
      if (mounted) setState(() => uploading = false);
    }
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (restoringSession) {
      return const _SessionSkeleton();
    }
    if (!loggedIn) {
      final canUnlock = api.keyRecord != null;
      return Scaffold(
        appBar: AppBar(title: const Text('TeleVault')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(padding: const EdgeInsets.all(24), shrinkWrap: true, children: [
              Text(canUnlock ? 'Unlock your vault' : 'Sign in to your vault',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              if (!canUnlock) ...[
                TextField(controller: email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.username], decoration: const InputDecoration(labelText: 'Login email')),
                const SizedBox(height: 12),
                TextField(controller: loginPassword, obscureText: true, autofillHints: const [AutofillHints.password], decoration: const InputDecoration(labelText: 'Login password')),
              ] else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(api.userEmail ?? email.text),
                  subtitle: const Text('Session restored; encryption password is never saved.'),
                ),
              const SizedBox(height: 12),
              TextField(controller: encryptionPassword, obscureText: true, autofillHints: const [AutofillHints.password], decoration: const InputDecoration(labelText: 'Encryption password')),
              if (!canUnlock) ...[
                const SizedBox(height: 12),
                TextField(controller: recoveryKey, obscureText: true, decoration: const InputDecoration(labelText: 'Recovery key (registration)')),
              ],
              const SizedBox(height: 20),
              FilledButton(onPressed: login, child: Text(canUnlock ? 'Unlock vault' : 'Sign in')),
              if (!canUnlock) OutlinedButton(onPressed: register, child: const Text('Create account')),
              if (canUnlock)
                TextButton(onPressed: signOut, child: const Text('Sign out and use another account')),
              if (status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(status)),
            ]),
          ),
        ),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      final extended = constraints.maxWidth >= 1200;
      final isWindows = defaultTargetPlatform == TargetPlatform.windows;
      return Scaffold(
        appBar: AppBar(
          title: Text(
            isWindows
                ? 'TeleVault  /  ${_destinationTitle(destination)}'
                : _destinationTitle(destination),
          ),
          actions: [
            IconButton(
              tooltip: 'Toggle Arabic RTL',
              onPressed: () => _teleVaultRtl.value = !_teleVaultRtl.value,
              icon: const Icon(Icons.translate),
            ),
            IconButton(
              tooltip: 'Toggle light or dark theme',
              onPressed: () {
                final mode = Theme.of(context).brightness == Brightness.dark
                    ? ThemeMode.light
                    : ThemeMode.dark;
                _teleVaultThemeMode.value = mode;
              },
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
            ),
            if (api.userEmail != null && extended)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(child: Text(api.userEmail!)),
              ),
            IconButton(
              tooltip: 'Sign out',
              onPressed: signOut,
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: SafeArea(
          child: Stack(
            children: [
              Row(children: [
                if (wide) ...[
                  NavigationRail(
                    extended: extended,
                    selectedIndex: destination,
                    onDestinationSelected: (index) {
                      unawaited(HapticFeedback.selectionClick());
                      setState(() => destination = index);
                    },
                    labelType: extended ? null : NavigationRailLabelType.all,
                    destinations: _navigationDestinations,
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 1600 : double.infinity),
                      child: Padding(
                        padding: EdgeInsets.all(wide ? 24 : 16),
                        child: _pageWithStatus(destination, wide: wide),
                      ),
                    ),
                  ),
                ),
              ]),
              if (wide)
                Positioned(
                  right: 24,
                  bottom: 24,
                  child: SizedBox(
                    width: constraints.maxWidth >= 1200 ? 420 : 340,
                    child: _uploadDock(
                      compact: false,
                      onTap: () => setState(() => destination = 1),
                    ),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _uploadDock(
                    compact: true,
                    onTap: () => setState(() => destination = 1),
                  ),
                  NavigationBar(
                    selectedIndex: destination < 4 ? destination : 4,
                    onDestinationSelected: (index) {
                      unawaited(HapticFeedback.selectionClick());
                      if (index == 4) {
                        _showMoreDestinations();
                      } else {
                        setState(() => destination = index);
                      }
                    },
                    destinations: const [
                      NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: 'Files'),
                      NavigationDestination(icon: Icon(Icons.upload_outlined), selectedIcon: Icon(Icons.upload), label: 'Upload'),
                      NavigationDestination(icon: Icon(Icons.telegram), label: 'Telegram'),
                      NavigationDestination(icon: Icon(Icons.security_outlined), selectedIcon: Icon(Icons.security), label: 'Security'),
                      NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
                    ],
                  ),
                ],
              ),
      );
    });
  }

  Widget _uploadDock({
    required bool compact,
    required VoidCallback onTap,
  }) =>
      ValueListenableBuilder<UploadProgress?>(
        valueListenable: uploadState,
        builder: (context, progress, _) {
          if (progress == null) return const SizedBox.shrink();
          return _UploadProgressCard(
            progress: progress,
            compact: compact,
            onTap: onTap,
            onCancel: uploading ? cancelUpload : null,
          );
        },
      );

  static const _navigationDestinations = [
    NavigationRailDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: Text('Files')),
    NavigationRailDestination(icon: Icon(Icons.upload_outlined), selectedIcon: Icon(Icons.upload), label: Text('Transfers')),
    NavigationRailDestination(icon: Icon(Icons.telegram), label: Text('Telegram')),
    NavigationRailDestination(icon: Icon(Icons.security_outlined), selectedIcon: Icon(Icons.security), label: Text('Security')),
    NavigationRailDestination(icon: Icon(Icons.search), label: Text('Search')),
    NavigationRailDestination(icon: Icon(Icons.history), label: Text('Versions')),
    NavigationRailDestination(icon: Icon(Icons.delete_outline), selectedIcon: Icon(Icons.delete), label: Text('Trash')),
    NavigationRailDestination(icon: Icon(Icons.link_outlined), selectedIcon: Icon(Icons.link), label: Text('Shares')),
  ];

  String _destinationTitle(int index) => const [
        'Files', 'Transfers', 'Telegram', 'Security',
        'Search', 'Versions', 'Trash', 'Shares',
      ][index];

  Widget _pageWithStatus(int index, {required bool wide}) => Column(children: [
        if (status.isNotEmpty && !status.contains('t.me/'))
          Semantics(
            liveRegion: true,
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(status),
                trailing: IconButton(
                  tooltip: 'Dismiss message',
                  onPressed: () => setState(() => status = ''),
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
          ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(
              key: ValueKey(index),
              child: _destinationPage(index, wide: wide),
            ),
          ),
        ),
      ]);

  Future<void> _showMoreDestinations() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final index in [4, 5, 6, 7])
              ListTile(
                leading: _navigationDestinations[index].icon,
                title: Text(_destinationTitle(index)),
                selected: destination == index,
                onTap: () => Navigator.pop(context, index),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) setState(() => destination = selected);
  }

  Widget _filesPage({required bool wide}) {
    final files = ListView(
      padding: const EdgeInsets.only(bottom: 100),
      children: [
        Text('Encrypted files', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          '${decryptedFileMetadata.length} files · ${decryptedFolderMetadata.length} folders',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (decryptedFileMetadata.isEmpty)
          _emptyState(
            Icons.lock_outline,
            'No encrypted files yet',
            'Choose Upload to encrypt and back up your first file.',
          ),
        for (final item in decryptedFileMetadata)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(item['name'] ?? ''),
                    subtitle: SelectableText('File ID  ${item['id'] ?? ''}'),
                    onLongPress: () {
                      unawaited(HapticFeedback.selectionClick());
                      _copyText(item['id']!, 'File reference');
                    },
                    trailing: IconButton(
                      tooltip: 'Copy file reference',
                      onPressed: () => _copyText(item['id']!, 'File reference'),
                      icon: const Icon(Icons.content_copy_outlined),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: () => showVersions(item['id']!),
                        icon: const Icon(Icons.history),
                        label: const Text('Versions'),
                      ),
                      TextButton.icon(
                        onPressed: () => moveToTrash(item['id']!),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Move to trash'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: createFolder,
          icon: const Icon(Icons.create_new_folder),
          label: const Text('New encrypted folder'),
        ),
        if (decryptedFolderMetadata.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('Folders', style: Theme.of(context).textTheme.titleLarge),
          for (final item in decryptedFolderMetadata)
            Card(
              child: ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(item['name'] ?? '(encrypted)'),
                subtitle: SelectableText('Folder ID  ${item['id'] ?? ''}'),
                onLongPress: () {
                  unawaited(HapticFeedback.selectionClick());
                  _copyText(item['id']!, 'Folder reference');
                },
                trailing: IconButton(
                  tooltip: 'Copy folder reference',
                  onPressed: () => _copyText(item['id']!, 'Folder reference'),
                  icon: const Icon(Icons.content_copy_outlined),
                ),
              ),
            ),
        ],
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Trash retention: 30 days'),
            subtitle: const Text(
              'Telegram may retain encrypted messages older than 48 hours; bots cannot reliably delete them.',
            ),
          ),
        ),
        OutlinedButton.icon(
          onPressed: purgeTrash,
          icon: const Icon(Icons.delete_sweep_outlined),
          label: const Text('Purge due trash'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: trashFileIdController,
          decoration: InputDecoration(
            labelText: 'Trash file ID',
            suffixIcon: IconButton(
              tooltip: 'Restore file',
              onPressed: restoreTrash,
              icon: const Icon(Icons.restore),
            ),
          ),
        ),
      ],
    );

    if (!wide) return files;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 7, child: files),
        const SizedBox(width: 20),
        SizedBox(
          width: 280,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 100),
            children: [
              Text('Vault overview', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: Icon(
                    _telegramStatus['state'] == 'linked'
                        ? Icons.verified_outlined
                        : Icons.link_off,
                    color: _telegramStatus['state'] == 'linked'
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  title: Text(
                    _telegramStatus['state'] == 'linked'
                        ? 'Telegram connected'
                        : 'Telegram not connected',
                  ),
                  subtitle: Text('${_telegramStatus['state']}'),
                  onTap: () => setState(() => destination = 2),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Encrypted locally', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      const Text(
                        'File names and contents are encrypted before a chunk leaves this device.',
                      ),
                    ],
                  ),
                ),
              ),
              if (uploadState.value != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.cloud_upload_outlined),
                    title: const Text('Transfer in progress'),
                    subtitle: Text(uploadState.value!.fileName),
                    onTap: () => setState(() => destination = 1),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _telegramPage() {
    final state = _telegramStatus['state'] as String? ?? 'unlinked';
    final stateLabel = switch (state) {
      'linked' => 'Linked',
      'pending' => 'Waiting for Telegram',
      'expired' => 'Link expired',
      'revoked' => 'Revoked',
      _ => 'Not linked',
    };
    final stateColor = state == 'linked'
        ? Theme.of(context).colorScheme.primary
        : state == 'expired' || state == 'revoked'
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.tertiary;
    final linkIsExpired = _telegramLinkExpiresAt != null &&
        !_telegramLinkExpiresAt!.isAfter(DateTime.now());
    final canOpenLink = _telegramDeepLink != null &&
        state == 'pending' &&
        !linkIsExpired;

    return ListView(
      padding: const EdgeInsets.only(bottom: 100),
      children: [
        Text('Telegram connection', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      state == 'linked' ? Icons.check_circle : Icons.link,
                      color: stateColor,
                    ),
                    Text(stateLabel, style: Theme.of(context).textTheme.titleLarge),
                    Chip(label: Text(state)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  state == 'linked'
                      ? 'Telegram confirmed this chat. Encrypted chunks can be delivered.'
                      : state == 'pending'
                          ? 'Open the one-time link below, then this screen checks for Telegram confirmation.'
                          : 'Link a private bot chat to deliver encrypted backup chunks.',
                ),
                if (_telegramStatus['chat_id'] != null) ...[
                  const SizedBox(height: 12),
                  SelectableText('Telegram chat ID  ${_telegramStatus['chat_id']}'),
                  TextButton.icon(
                    onPressed: () => _copyText(
                      '${_telegramStatus['chat_id']}',
                      'Telegram chat ID',
                    ),
                    icon: const Icon(Icons.content_copy_outlined),
                    label: const Text('Copy chat ID'),
                  ),
                ],
                if (_telegramStatus['last_updated_at'] != null)
                  Text('Last link update: ${_formatTimestamp(_telegramStatus['last_updated_at'])}'),
                if (_lastTelegramCheck != null)
                  Text('Last checked: ${_formatTimestamp(_lastTelegramCheck)}'),
                if (_telegramStatusError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Status check failed: $_telegramStatusError',
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_telegramDeepLink != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('One-time Telegram link', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  SelectableText(
                    _telegramDeepLink!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                  const SizedBox(height: 8),
                  if (_telegramLinkExpiresAt != null)
                    ValueListenableBuilder<DateTime>(
                      valueListenable: _clockTick,
                      builder: (context, now, _) {
                        final remaining = _telegramLinkExpiresAt!.difference(now);
                        return Text(
                          state == 'expired' ||
                                  remaining.isNegative ||
                                  remaining == Duration.zero
                              ? 'Expired. Create a fresh link.'
                              : 'Expires in ${formatRemaining(remaining).replaceAll(' left', '')}',
                        );
                      },
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: canOpenLink
                            ? () async {
                                try {
                                  await _openLink(_telegramDeepLink!, 'Telegram');
                                } catch (error) {
                                  _showToast(error.toString());
                                }
                              }
                            : null,
                        icon: const Icon(Icons.telegram),
                        label: const Text('Open in Telegram'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _copyText(_telegramDeepLink!, 'Telegram link'),
                        icon: const Icon(Icons.content_copy_outlined),
                        label: const Text('Copy link'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: linkTelegram,
              icon: const Icon(Icons.add_link),
              label: const Text('Create a new link'),
            ),
            OutlinedButton.icon(
              onPressed: _checkingTelegramStatus ? null : refreshTelegramStatus,
              icon: const Icon(Icons.refresh),
              label: const Text('Check status now'),
            ),
          ],
        ),
      ],
    );
  }

  String _formatTimestamp(dynamic value) {
    final date = _parseDate(value);
    if (date == null) return '$value';
    return '${date.toLocal()}';
  }

  Widget _destinationPage(int index, {required bool wide}) {
    switch (index) {
      case 0:
        return _filesPage(wide: wide);
      case 1:
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.enhanced_encryption_outlined, size: 40),
                  const SizedBox(height: 12),
                  Text('Encrypted before upload', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  const Text('Files are read and encrypted one 8 MiB chunk at a time. Confirmed chunks are sent below the backend 19 MiB limit.'),
                  const SizedBox(height: 20),
                  if (uploadState.value != null) ...[
                    _UploadProgressCard(
                      progress: uploadState.value!,
                      compact: false,
                      onTap: () {},
                      onCancel: uploading ? cancelUpload : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    onPressed: uploading ? null : pickAndUpload,
                    icon: const Icon(Icons.upload_file),
                    label: Text(uploading ? 'Upload in progress' : 'Select and encrypt'),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'You can cancel at any time. Confirmed chunks are retained; unfinished uploads are not yet resumable from the app.',
                    textAlign: TextAlign.center,
                  ),
                ]),
              ),
            ),
          ),
        );
      case 2:
        return _telegramPage();
      case 3:
        return ListView(
          padding: const EdgeInsets.only(bottom: 100),
          children: [
            Text('Account security', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.password_outlined),
                title: const Text('Encryption password'),
                subtitle: const Text('Never saved or sent to the server.'),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.key_outlined),
                title: const Text('Recovery key'),
                subtitle: const Text('Not stored by this app. Keep the key shown during registration.'),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Active sessions', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const Text('Revoke every refresh-token family except the session currently in use.'),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          await api.revokeSessions();
                          if (mounted) _showToast('All other sessions revoked');
                        } catch (error) {
                          if (mounted) _showToast('Could not revoke sessions: $error');
                        }
                      },
                      icon: const Icon(Icons.devices_outlined),
                      label: const Text('Revoke all other sessions'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      case 4:
        final matches = [...decryptedFileMetadata, ...decryptedFolderMetadata]
            .where((item) => (item['name'] ?? '').toLowerCase().contains(searchController.text.toLowerCase()))
            .toList();
        return ListView(children: [
          TextField(
            controller: searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Search decrypted metadata', prefixIcon: Icon(Icons.search)),
          ),
          const SizedBox(height: 12),
          if (matches.isEmpty)
            _emptyState(Icons.search_off, 'No matches', 'Search uses decrypted names stored on this device.'),
          for (final item in matches) Card(child: ListTile(leading: const Icon(Icons.description_outlined), title: Text(item['name'] ?? ''))),
        ]);
      case 5:
        return ListView(children: [
          Text('Versions', style: Theme.of(context).textTheme.headlineSmall),
          if (selectedVersions.isEmpty)
            _emptyState(Icons.history, 'No versions selected', 'Open a file and choose Versions to inspect its backups.'),
          for (final version in selectedVersions)
            Card(
              child: ListTile(
                title: Text('Version ${version['version_number']}'),
                subtitle: SelectableText('Version ID  ${version['id']}'),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Copy version ID',
                      onPressed: () => _copyText('${version['id']}', 'Version ID'),
                      icon: const Icon(Icons.content_copy_outlined),
                    ),
                    TextButton(
                      onPressed: () async {
                        try {
                          await api.selectVersion(selectedFileId!, version['id'] as String);
                          if (mounted) setState(() => status = 'Version selected');
                        } catch (error) {
                          if (mounted) setState(() => status = 'Could not select version: $error');
                        }
                      },
                      child: const Text('Select'),
                    ),
                  ],
                ),
              ),
            ),
        ]);
      case 6:
        return ListView(
          padding: const EdgeInsets.only(bottom: 100),
          children: [
            Text('Trash', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: const Text('30-day trash retention'),
                subtitle: const Text(
                  'Purge removes vault records and keys. Encrypted Telegram messages may remain orphaned; Telegram bots cannot reliably delete messages older than 48 hours.',
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: purgeTrash,
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Purge due trash'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: trashFileIdController,
              decoration: InputDecoration(
                labelText: 'File ID to restore',
                suffixIcon: IconButton(
                  tooltip: 'Restore file',
                  onPressed: restoreTrash,
                  icon: const Icon(Icons.restore),
                ),
              ),
            ),
          ],
        );
      case 7:
        return Phase4Page(api: api);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _emptyState(IconData icon, String title, String detail) => Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            Icon(icon, size: 36, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(detail, textAlign: TextAlign.center),
          ]),
        ),
      );
}

class _UploadProgressCard extends StatelessWidget {
  final UploadProgress progress;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback? onCancel;

  const _UploadProgressCard({
    required this.progress,
    required this.compact,
    required this.onTap,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phaseColor = switch (progress.phase) {
      UploadPhase.completed => theme.colorScheme.primary,
      UploadPhase.failed => theme.colorScheme.error,
      UploadPhase.cancelled => theme.colorScheme.tertiary,
      UploadPhase.cancelling => theme.colorScheme.tertiary,
      _ => theme.colorScheme.primary,
    };
    final showCancel = onCancel != null &&
        progress.phase != UploadPhase.finalizing &&
        progress.phase != UploadPhase.cancelling &&
        progress.phase != UploadPhase.completed &&
        progress.phase != UploadPhase.cancelled &&
        progress.phase != UploadPhase.failed;
    final tabular = theme.textTheme.labelLarge?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_upload_outlined, color: phaseColor),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        progress.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ),
                ),
                if (showCancel)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Cancel upload',
                    onPressed: onCancel,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              progress.message,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: phaseColor),
            ),
            const SizedBox(height: 8),
            _SealingSegmentBar(progress: progress),
            const SizedBox(height: 8),
            Wrap(
              spacing: compact ? 10 : 16,
              runSpacing: 4,
              children: [
                Text(
                  '${progress.chunkIndex}/${progress.totalChunks} chunks',
                  style: tabular,
                ),
                Text(
                  '${formatByteCount(progress.uploadedBytes)} / ${formatByteCount(progress.totalBytes)}',
                  style: tabular,
                ),
                Text(formatTransferRate(progress.bytesPerSecond), style: tabular),
                Text(
                  progress.phase == UploadPhase.completed
                      ? 'Complete'
                      : progress.phase == UploadPhase.cancelled ||
                              progress.phase == UploadPhase.failed
                          ? '—'
                          : formatRemaining(progress.remaining),
                  style: tabular,
                ),
                Text('Retries ${progress.retryCount}', style: tabular),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SealingSegmentBar extends StatelessWidget {
  final UploadProgress progress;
  const _SealingSegmentBar({required this.progress});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final completed = progress.phase == UploadPhase.completed;
    final sealed = completed
        ? 4
        : progress.phase == UploadPhase.preparing
            ? 0
            : progress.chunkIndex >= progress.totalChunks
                ? 4
                : progress.chunkIndex > 0
                    ? 3
                    : 1;
    final stages = completed
        ? const [
            'Prepared',
            'Sealed',
            'Uploaded',
            'Verified',
          ]
        : const [
            'Prepare',
            'Seal',
            'Upload',
            'Verify',
          ];
    return Semantics(
      label:
          'Transfer progress ${progress.chunkIndex} of ${progress.totalChunks} chunks',
      value: formatByteCount(progress.uploadedBytes),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: List.generate(4, (index) {
              final active = index < sealed;
              final current = index == sealed && progress.phase == UploadPhase.transferring;
              return Expanded(
                child: Container(
                  height: 7,
                  margin: EdgeInsetsDirectional.only(
                    end: index == 3 ? 0 : 4,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? (progress.phase == UploadPhase.failed ||
                                progress.phase == UploadPhase.cancelled
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary)
                        : current
                            ? theme.colorScheme.secondary.withValues(alpha: 0.55)
                            : theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          Row(
            children: List.generate(4, (index) {
              final active = index < sealed;
              final color = active
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurface.withValues(alpha: 0.62);
              return Expanded(
                child: Text(
                  stages[index],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: index == 0
                      ? TextAlign.start
                      : index == 3
                          ? TextAlign.end
                          : TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _SessionSkeleton extends StatelessWidget {
  const _SessionSkeleton();

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final surface = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget bar(double width, double height) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(height / 2),
          ),
        );
    return Scaffold(
      body: SafeArea(
        child: Semantics(
          liveRegion: true,
          label: 'Restoring saved TeleVault session',
          child: Column(
            children: [
              const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: Row(
                  children: [
                    if (wide)
                      Container(
                        width: 80,
                        margin: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1000),
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                bar(180, 24),
                                const SizedBox(height: 12),
                                bar(280, 14),
                                const SizedBox(height: 28),
                                Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        bar(220, 18),
                                        const SizedBox(height: 18),
                                        bar(wide ? 600 : MediaQuery.sizeOf(context).width * .65, 14),
                                        const SizedBox(height: 10),
                                        bar(wide ? 360 : MediaQuery.sizeOf(context).width * .65, 14),
                                      ],
                                    ),
                                  ),
                                ),
                                if (wide)
                                  Row(
                                    children: [
                                      for (var index = 0; index < 3; index++)
                                        Expanded(
                                          child: Card(
                                            child: Padding(
                                              padding: const EdgeInsets.all(20),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  bar(96, 14),
                                                  const SizedBox(height: 14),
                                                  bar(140, 22),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
