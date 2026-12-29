import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pdfx/pdfx.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'api_client.dart';
import 'preview_support.dart';

class Phase4Page extends StatefulWidget {
  final ApiClient api;
  const Phase4Page({super.key, required this.api});

  @override
  State<Phase4Page> createState() => _Phase4PageState();
}

class _Phase4PageState extends State<Phase4Page> {
  Map<String, dynamic>? status;
  bool arabic = false;
  bool rtl = false;
  final fileController = TextEditingController();
  final versionController = TextEditingController();
  final keyController = TextEditingController();
  final publicIdController = TextEditingController();
  String shareLink = '';
  String? shareId;
  DateTime? shareExpiresAt;
  bool shareRevoked = false;
  Timer? _shareExpiryTimer;
  final _shareClock = ValueNotifier<DateTime>(DateTime.now());
  String previewError = '';
  Uint8List? previewBytes;
  String previewKind = '';
  PdfDocument? pdf;
  PdfPageImage? pdfImage;
  VideoPlayerController? video;

  @override
  void initState() {
    super.initState();
    refreshStatus();
  }

  @override
  void dispose() {
    _shareExpiryTimer?.cancel();
    _shareClock.dispose();
    pdf?.close();
    video?.dispose();
    super.dispose();
  }

  Future<void> refreshStatus() async {
    try {
      final value = await widget.api.statusDashboard();
      if (mounted) setState(() => status = value);
    } catch (e) {
      if (mounted) setState(() => previewError = e.toString());
    }
  }

  Future<void> createShare() async {
    try {
      final key = keyController.text.trim();
      if (key.isEmpty) {
        throw ArgumentError('Enter the version File Key locally; it will not be sent to the backend.');
      }
      if (fileController.text.trim().isEmpty || versionController.text.trim().isEmpty) {
        throw ArgumentError('Enter both the file ID and version ID.');
      }
      final result = await widget.api.createShare(
        fileId: fileController.text.trim(),
        versionId: versionController.text.trim(),
        expiresAt: DateTime.now().add(const Duration(hours: 24)).toUtc().toIso8601String(),
      );
      final template = result['url_fragment_template'] as String;
      if (!mounted) return;
      setState(() {
        shareId = result['share_id'] as String;
        shareExpiresAt = DateTime.parse(result['expires_at'] as String).toLocal();
        shareRevoked = false;
        shareLink = template.replaceFirst('<FILE_KEY_ONLY>', Uri.encodeComponent(key));
        previewError = '';
      });
      _shareExpiryTimer?.cancel();
      _shareExpiryTimer = Timer.periodic(
        const Duration(seconds: 1),
        (timer) {
          final now = DateTime.now();
          _shareClock.value = now;
          if (shareExpiresAt == null || !shareExpiresAt!.isAfter(now)) {
            timer.cancel();
            _shareExpiryTimer = null;
          }
        },
      );
    } catch (e) {
      if (mounted) setState(() => previewError = e.toString());
    }
  }

  Future<void> copyShareLink() async {
    await _copyValue(shareLink, 'Secret share link');
  }

  Future<void> _copyValue(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$label copied')));
    }
  }

  Future<void> openShareLink() async {
    final opened = await launchUrl(
      Uri.parse(shareLink),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) throw StateError('Could not open the share link');
  }

  Future<void> revokeShare() async {
    final currentShareId = shareId;
    if (currentShareId == null) return;
    try {
      await widget.api.revokeShare(currentShareId);
      if (mounted) {
        setState(() {
          shareRevoked = true;
          previewError = '';
        });
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Share link revoked')));
      }
    } catch (error) {
      if (mounted) setState(() => previewError = 'Could not revoke share: $error');
    }
  }

  Future<void> loadPreview(String kind) async {
    setState(() { previewError = ''; previewBytes = null; pdfImage = null; previewKind = kind; });
    video?.dispose();
    video = null;
    try {
      final publicId = publicIdController.text.trim();
      if (publicId.isEmpty) throw ArgumentError('Public share ID required');
      await widget.api.publicShare(publicId);
      final List<int> bytes = [];
      for (var index = 0; index < 64; index++) {
        final response = await http.get(Uri.parse('${widget.api.baseUrl}/api/v1/shares/public/$publicId/chunks/$index'));
        if (response.statusCode == 404) break;
        if (response.statusCode >= 400) throw Exception('Preview chunk $index failed');
        bytes.addAll(response.bodyBytes);
        if (bytes.length > 50 * 1024 * 1024) throw Exception('Preview limit exceeded (50 MiB). Unsupported/large file: download instead.');
      }
      if (bytes.isEmpty) throw Exception('No preview chunks available');
      setState(() => previewBytes = Uint8List.fromList(bytes));
      if (kind == 'pdf') {
        pdf?.close();
        pdf = await PdfDocument.openData(previewBytes!);
        final page = await pdf!.getPage(1);
        pdfImage = await page.render(width: page.width, height: page.height);
        await page.close();
        setState(() {});
      } else if (kind == 'video') {
        if (kIsWeb) throw UnsupportedError('Chunked video preview is unsupported in this Web browser. Download to a supported native app.');
        video = await createTeleVaultVideoController(bytes);
        setState(() {});
      }
    } catch (e) {
      setState(() => previewError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = status?['counts'] as Map<String, dynamic>? ?? {};
    final dates = status?['dates'] as Map<String, dynamic>? ?? {};
    final queue = status?['queue'] as Map<String, dynamic>? ?? {};
    final content = ListView(padding: const EdgeInsets.all(24), children: [
      Row(children: [
        Expanded(child: Text(arabic ? 'لوحة التخزين والحالة' : 'Storage & status', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
        TextButton(onPressed: () => setState(() { arabic = !arabic; rtl = !rtl; }), child: Text(arabic ? 'English' : 'العربية')),
      ]),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Wrap(spacing: 24, runSpacing: 16, children: [
        Text('${arabic ? 'الملفات' : 'Files'}: ${counts['active_files'] ?? '-'}'),
        Text('${arabic ? 'المهملات' : 'Trash'}: ${counts['trashed_files'] ?? '-'}'),
        Text('${arabic ? 'الرفع النشط' : 'Active uploads'}: ${counts['active_uploads'] ?? '-'}'),
        Text('${arabic ? 'الأجزاء المؤكدة' : 'Confirmed chunks'}: ${counts['confirmed_chunks'] ?? '-'}'),
        Text('${arabic ? 'آخر ملف' : 'Last file'}: ${dates['last_file_at'] ?? '-'}'),
        Text('${arabic ? 'الطابور' : 'Queue'}: ${queue['state'] ?? '-'}'),
      ]))),
      const Divider(),
      Text(arabic ? 'رابط مشاركة مؤقت' : 'Temporary share link', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: fileController,
                decoration: InputDecoration(
                  labelText: arabic ? 'معرّف الملف' : 'File ID',
                  suffixIcon: IconButton(
                    tooltip: 'Copy file ID',
                    onPressed: () => _copyValue(fileController.text, 'File ID'),
                    icon: const Icon(Icons.content_copy_outlined),
                  ),
                ),
              ),
              TextField(
                controller: versionController,
                decoration: InputDecoration(
                  labelText: arabic ? 'معرّف النسخة' : 'Version ID',
                  suffixIcon: IconButton(
                    tooltip: 'Copy version ID',
                    onPressed: () => _copyValue(versionController.text, 'Version ID'),
                    icon: const Icon(Icons.content_copy_outlined),
                  ),
                ),
              ),
              TextField(
                controller: keyController,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: arabic ? 'مفتاح ملف النسخة فقط' : 'Version File Key only',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: createShare,
                icon: const Icon(Icons.link),
                label: Text(arabic ? 'إنشاء رابط مشاركة' : 'Create share link'),
              ),
              if (shareLink.isNotEmpty) ...[
                const SizedBox(height: 14),
                SelectableText(shareLink),
                const SizedBox(height: 8),
                ValueListenableBuilder<DateTime>(
                  valueListenable: _shareClock,
                  builder: (context, now, _) {
                    final expiry = shareExpiresAt;
                    final expired = expiry == null || !expiry.isAfter(now);
                    return Text(
                      shareRevoked
                          ? 'Revoked'
                          : expired
                              ? 'Expired'
                              : 'Active · ${_remainingText(expiry.difference(now))}',
                    );
                  },
                ),
                if (shareId != null)
                  Row(
                    children: [
                      Expanded(child: SelectableText('Share ID  $shareId')),
                      IconButton(
                        tooltip: 'Copy share ID',
                        onPressed: () => _copyValue(shareId!, 'Share ID'),
                        icon: const Icon(Icons.content_copy_outlined),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: shareRevoked || shareExpiresAt == null ||
                              !shareExpiresAt!.isAfter(DateTime.now())
                          ? null
                          : () async {
                              try {
                                await openShareLink();
                              } catch (error) {
                                if (mounted) setState(() => previewError = error.toString());
                              }
                            },
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('Open in browser'),
                    ),
                    OutlinedButton.icon(
                      onPressed: copyShareLink,
                      icon: const Icon(Icons.content_copy_outlined),
                      label: const Text('Copy share link'),
                    ),
                    TextButton.icon(
                      onPressed: shareRevoked ? null : revokeShare,
                      icon: const Icon(Icons.link_off),
                      label: const Text('Revoke'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'The File Key is in the URL fragment only. Anyone with this complete link can decrypt the shared file.',
              ),
            ],
          ),
        ),
      ),
      if (previewError.isNotEmpty)
        Text(previewError, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      const Divider(),
      Text(arabic ? 'معاينة مجزأة' : 'Chunked preview', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      TextField(controller: publicIdController, decoration: InputDecoration(labelText: arabic ? 'معرّف المشاركة العام' : 'Public share ID')),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: () => loadPreview('image'), child: const Text('Image')),
        OutlinedButton(onPressed: () => loadPreview('pdf'), child: const Text('PDF')),
        OutlinedButton(onPressed: () => loadPreview('video'), child: const Text('Video')),
      ]),
      if (previewBytes != null && previewKind == 'image' && pdfImage == null && video == null)
        Image.memory(previewBytes!, height: 300, fit: BoxFit.contain),
      if (pdfImage != null) Image.memory(pdfImage!.bytes, height: 300),
      if (video != null) AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!)),
    ]);
    return Directionality(textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: content);
  }

  String _remainingText(Duration remaining) {
    if (remaining.isNegative || remaining == Duration.zero) return 'expired';
    final seconds = remaining.inSeconds;
    if (seconds < 60) return '${seconds}s remaining';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '${minutes}m ${seconds % 60}s remaining';
    return '${minutes ~/ 60}h ${minutes % 60}m remaining';
  }
}
