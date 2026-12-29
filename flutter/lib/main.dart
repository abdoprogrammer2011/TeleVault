import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';
import 'api_client.dart';
import 'key_manager.dart';
import 'crypto/native_crypto.dart';
import 'platform_file.dart';
import 'backup_rules.dart';
import 'phase4_page.dart';
import 'compression.dart';

void main() {
  debugPrint('TeleVault: Dart main started');
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TeleVaultApp());
}

class TeleVaultApp extends StatelessWidget {
  const TeleVaultApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TeleVault',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2F6FED)), useMaterial3: true),
      darkTheme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF83A9FF), brightness: Brightness.dark), useMaterial3: true),
      themeMode: ThemeMode.system,
      home: const HomePage(),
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
  int destination = 0;
  String status = '';
  final decryptedFileMetadata = <Map<String, String>>[];
  final decryptedFolderMetadata = <Map<String, String>>[];
  String? selectedFileId;
  List<Map<String, dynamic>> selectedVersions = [];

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
    if (mounted) setState(() {});
  }

  Future<void> login() async {
    try {
      final result = await api.login(email: email.text, password: loginPassword.text, totp: totp.text.isEmpty ? null : totp.text);
      final record = result['key_record'] as Map<String, dynamic>;
      mk = await TeleVaultKeyManager.unwrapMk(
        password: encryptionPassword.text,
        wrapBase64: record['mk_password_wrap'] as String,
        saltBase64: record['mk_password_wrap_salt'] as String,
      );
      await refreshFolders();
      setState(() { loggedIn = true; status = 'Signed in'; });
    } catch (e) {
      setState(() => status = e.toString());
    }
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
      setState(() => status = 'Open ${result['deep_link']}');
    } catch (e) {
      setState(() => status = e.toString());
    }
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
    if (mk == null) { setState(() => status = 'Encryption key is not unlocked'); return; }
    final picked = await FilePicker.platform.pickFiles(withData: kIsWeb, withReadStream: !kIsWeb);
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.single;
    final rawPlaintext = kIsWeb ? Uint8List.fromList(file.bytes ?? const []) : await readNativeFile(file.path);
    final plaintext = maybeCompress(fileName: file.name, plaintext: rawPlaintext, userEnabled: false);
    if (plaintext.isEmpty) { setState(() => status = 'Selected file is empty'); return; }
    final fileKey = TeleVaultKeyManager.randomBytes(32);
    final fileId = TeleVaultKeyManager.randomBytes(16);
    final versionId = TeleVaultKeyManager.randomBytes(16);
    final wrappedFileKey = await TeleVaultKeyManager.aesGcmEncrypt(SecretKey(mk!), fileKey);
    final metadata = await TeleVaultKeyManager.aesGcmEncrypt(SecretKey(fileKey), Uint8List.fromList(utf8.encode(jsonEncode({'name': file.name}))));
    final fileIdDb = existingFileId ?? (await api.createFile({
      'random_file_id': base64Encode(fileId),
      'encrypted_metadata': base64Encode(metadata),
    }))['file_id'] as String;
    if (existingFileId == null) decryptedFileMetadata.add({'id': fileIdDb, 'name': file.name});
    final version = await api.createVersion(fileIdDb, {
      'random_version_id': base64Encode(versionId),
      'chunk_size': 4096,
      'wire_budget': 19 * 1024 * 1024,
      'header_format': 'televault-chunk-v1',
      'algorithm': 'AES-256-GCM',
      'wrapped_file_key': base64Encode(wrappedFileKey),
      'encrypted_metadata': base64Encode(metadata),
    });
    for (var index = 0, offset = 0; offset < plaintext.length; index++, offset += 4096) {
      final end = offset + 4096 < plaintext.length ? offset + 4096 : plaintext.length;
      final isLast = end == plaintext.length;
      final chunkId = TeleVaultKeyManager.randomBytes(16);
      final envelope = await encryptChunk(fileKey: fileKey, fileId: fileId, versionId: versionId, chunkId: chunkId, chunkIndex: index, isLast: isLast, plaintext: plaintext.sublist(offset, end));
      final bytes = [...envelope.header, ...envelope.ciphertextAndTag];
      final hash = await Sha256().hash(bytes);
      await api.putChunk(fileId: fileIdDb, versionId: version['version_id'] as String, index: index, bytes: bytes, idempotencyKey: Uuid().v4(), chunkId: base64UrlEncode(chunkId), ciphertextHash: base64Encode(hash.bytes), isLast: isLast);
      if (mounted) setState(() => status = 'Uploaded chunk ${index + 1}');
    }
    await api.storeDedup(base64Encode(await TeleVaultKeyManager.perUserDedupHmac(mk!, plaintext)), version['version_id'] as String);
  }

  @override
  Widget build(BuildContext context) {
    if (!loggedIn) {
      return Scaffold(appBar: AppBar(title: const Text('TeleVault')), body: ListView(padding: const EdgeInsets.all(24), children: [
        TextField(controller: email, decoration: const InputDecoration(labelText: 'Login email')),
        TextField(controller: loginPassword, obscureText: true, decoration: const InputDecoration(labelText: 'Login password')),
        TextField(controller: encryptionPassword, obscureText: true, decoration: const InputDecoration(labelText: 'Encryption password')),
        TextField(controller: totp, decoration: const InputDecoration(labelText: 'TOTP')),
        TextField(controller: recoveryKey, obscureText: true, decoration: const InputDecoration(labelText: 'Recovery key (registration)')),
        const SizedBox(height: 16),
        FilledButton(onPressed: login, child: const Text('Sign in')),
        OutlinedButton(onPressed: register, child: const Text('Create account')),
        Text(status),
      ]));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('TeleVault')),
      bottomNavigationBar: NavigationBar(
        selectedIndex: destination,
        onDestinationSelected: (i) => setState(() => destination = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.folder), label: 'Files'),
          NavigationDestination(icon: Icon(Icons.upload), label: 'Upload'),
          NavigationDestination(icon: Icon(Icons.telegram), label: 'Telegram'),
          NavigationDestination(icon: Icon(Icons.security), label: 'Security'),
          NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Versions'),
          NavigationDestination(icon: Icon(Icons.backup), label: 'Backup'),
          NavigationDestination(icon: Icon(Icons.dashboard), label: 'Dashboard'),
        ],
      ),
      body: [
        ListView(padding: const EdgeInsets.all(24), children: [
          const Text('Encrypted files', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          ...decryptedFileMetadata.map((item) => Card(child: ListTile(title: Text(item['name'] ?? ''), trailing: Wrap(children: [
            TextButton(onPressed: () => showVersions(item['id']!), child: const Text('Versions')),
            IconButton(onPressed: () => moveToTrash(item['id']!), icon: const Icon(Icons.delete_outline)),
          ])))),
          FilledButton.icon(onPressed: createFolder, icon: const Icon(Icons.create_new_folder), label: const Text('New encrypted folder')),
          ...decryptedFolderMetadata.map((item) => ListTile(leading: const Icon(Icons.folder), title: Text(item['name'] ?? '(encrypted)'))),
          const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Trash purge is 30 days. Telegram ciphertext older than 48 hours may remain orphaned; Telegram bot deletion is not guaranteed.'))),
          OutlinedButton(onPressed: purgeTrash, child: const Text('Purge due trash')),
          Row(children: [Expanded(child: TextField(controller: trashFileIdController, decoration: const InputDecoration(labelText: 'Trash file ID'))), OutlinedButton(onPressed: restoreTrash, child: const Text('Restore'))]),
        ]),
        Center(child: FilledButton.icon(onPressed: pickAndUpload, icon: const Icon(Icons.upload), label: const Text('Select and encrypt'))),
        Center(child: FilledButton(onPressed: linkTelegram, child: const Text('Create Telegram link'))),
        ListView(children: [
          ListTile(title: const Text('Set up TOTP'), trailing: OutlinedButton(onPressed: setupTotp, child: const Text('Setup'))),
          ListTile(title: const Text('Enable TOTP'), trailing: OutlinedButton(onPressed: enableTotp, child: const Text('Enable'))),
        ]),
        Padding(padding: const EdgeInsets.all(24), child: Column(children: [
          TextField(controller: searchController, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Search decrypted metadata')),
          ...[...decryptedFileMetadata, ...decryptedFolderMetadata].where((item) => (item['name'] ?? '').toLowerCase().contains(searchController.text.toLowerCase())).map((item) => ListTile(title: Text(item['name'] ?? ''))),
        ])),
        ListView(padding: const EdgeInsets.all(24), children: [
          const Text('Versions', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          ...selectedVersions.map((v) => ListTile(title: Text('Version ${v['version_number']}'), trailing: TextButton(onPressed: () async => api.selectVersion(selectedFileId!, v['id'] as String), child: const Text('Select')))),
        ]),
        const BackupRulesPage(),
        Phase4Page(api: api),
      ][destination],
    );
  }
}
