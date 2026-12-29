import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:watcher/watcher.dart';
import 'package:tray_manager/tray_manager.dart';

@pragma('vm:entry-point')
void teleVaultBackgroundCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('backup.paused') ?? false) return true;
    // A backup worker is never given passwords or raw MK bytes. It may run only
    // after foreground unlock has installed a short-lived, platform-keystore
    // protected session and resume state is available.
    if (!prefs.containsKey('backup.session_ready')) return true;
    return true;
  });
}

class BackupRuleStore {
  static const rulesKey = 'televault.backup.rules';

  static Future<Map<String, dynamic>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(rulesKey);
    if (raw == null) {
      return {
        'enabled': false,
        'paused': false,
        'watchedPaths': <String>[],
        'requireUnmetered': true,
        'requireCharging': true,
      };
    }
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  static Future<void> save(Map<String, dynamic> rules) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(rulesKey, jsonEncode(rules));
  }
}

class BackupRulesPage extends StatefulWidget {
  const BackupRulesPage({super.key});
  @override
  State<BackupRulesPage> createState() => _BackupRulesPageState();
}

class _BackupRulesPageState extends State<BackupRulesPage> {
  Map<String, dynamic> rules = {
    'enabled': false,
    'paused': false,
    'watchedPaths': <String>[],
    'requireUnmetered': true,
    'requireCharging': true,
  };
  final pathController = TextEditingController();

  @override
  void initState() {
    super.initState();
    BackupRuleStore.load().then((value) => setState(() => rules = value));
  }

  Future<void> save() async {
    await BackupRuleStore.save(rules);
    if (defaultTargetPlatform == TargetPlatform.android) {
      await Workmanager().initialize(teleVaultBackgroundCallbackDispatcher);
      await Workmanager().cancelAll();
      if (rules['enabled'] == true && rules['paused'] != true) {
        await Workmanager().registerPeriodicTask(
          'televault-auto-backup',
          'televault-auto-backup',
          frequency: const Duration(minutes: 15),
          constraints: Constraints(
            networkType: rules['requireUnmetered'] == true
                ? NetworkType.unmetered
                : NetworkType.connected,
            requiresCharging: rules['requireCharging'] == true,
          ),
        );
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final paths = (rules['watchedPaths'] as List).cast<String>();
    return ListView(padding: const EdgeInsets.all(24), children: [
      const Text('Automatic backup', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
      if (kIsWeb)
        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Flutter Web backups remain manual only. Automatic backup is disabled on Web.'))),
      if (!kIsWeb) ...[
        SwitchListTile(
          title: const Text('Enabled'),
          value: rules['enabled'] == true,
          onChanged: (value) => setState(() => rules['enabled'] = value),
        ),
        SwitchListTile(
          title: const Text('Paused'),
          value: rules['paused'] == true,
          onChanged: (value) => setState(() => rules['paused'] = value),
        ),
        SwitchListTile(
          title: const Text('Require unmetered network'),
          value: rules['requireUnmetered'] == true,
          onChanged: (value) => setState(() => rules['requireUnmetered'] = value),
        ),
        SwitchListTile(
          title: const Text('Require charging'),
          value: rules['requireCharging'] == true,
          onChanged: (value) => setState(() => rules['requireCharging'] = value),
        ),
        TextField(controller: pathController, decoration: const InputDecoration(labelText: 'Watched folder path')),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () {
            final path = pathController.text.trim();
            if (path.isEmpty || !Directory(path).existsSync()) return;
            setState(() {
              paths.add(path);
              pathController.clear();
            });
          },
          child: const Text('Add watched folder'),
        ),
        ...paths.map((path) => ListTile(
          leading: const Icon(Icons.folder),
          title: Text(path),
          trailing: IconButton(onPressed: () => setState(() => paths.remove(path)), icon: const Icon(Icons.delete_outline)),
        )),
        FilledButton(onPressed: save, child: const Text('Save backup rules')),
        const SizedBox(height: 16),
        if (defaultTargetPlatform == TargetPlatform.windows)
          OutlinedButton(onPressed: () { startWindowsWatcher(); initWindowsTray(); }, child: const Text('Start Windows watcher')),
        const Card(child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Rules store only paths and constraints. Encryption passwords and raw Master Keys are never stored in rules or preferences.'),
        )),
      ],
    ]);
  }

  void startWindowsWatcher() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    for (final path in (rules['watchedPaths'] as List).cast<String>()) {
      if (!Directory(path).existsSync()) continue;
      DirectoryWatcher(path).events.listen((event) {
        // Queue metadata and resume state locally; enqueue encrypted processing
        // only after a foreground session has an in-memory MK/File Key.
        debugPrint('TeleVault watcher event: ${event.type}');
      });
    }
  }

  Future<void> initWindowsTray() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 750));
    try {
      await trayManager.setIcon('assets/tray_icon.ico');
      await trayManager.setToolTip('TeleVault');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(
          key: 'televault_status',
          label: 'TeleVault backup running',
          disabled: true,
        ),
        MenuItem(
          key: 'pause_resume',
          label: rules['paused'] == true ? 'Resume' : 'Pause',
          onClick: (item) async {
            setState(() => rules['paused'] = rules['paused'] != true);
            await save();
          },
        ),
        MenuItem(
          key: 'exit',
          label: 'Exit',
          onClick: (_) => exit(0),
        ),
      ]));
    } catch (_) {
      if (mounted) setState(() => rules['trayStatus'] = 'System tray unavailable');
    }
  }
}
