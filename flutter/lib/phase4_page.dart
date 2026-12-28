import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:pdfx/pdfx.dart';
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
      final result = await widget.api.createShare(
        fileId: fileController.text.trim(),
        versionId: versionController.text.trim(),
        expiresAt: DateTime.now().add(const Duration(hours: 24)).toUtc().toIso8601String(),
      );
      final template = result['url_fragment_template'] as String;
      final key = keyController.text.trim();
      if (key.isEmpty) throw ArgumentError('Enter the version File Key locally; it will not be sent to the backend.');
      setState(() => shareLink = template.replaceFirst('<FILE_KEY_ONLY>', Uri.encodeComponent(key)));
    } catch (e) {
      setState(() => previewError = e.toString());
    }
  }

  Future<void> loadPreview(String kind) async {
    setState(() { previewError = ''; previewBytes = null; pdfImage = null; previewKind = kind; });
    video?.dispose();
    video = null;
    try {
      final publicId = publicIdController.text.trim();
      if (publicId.isEmpty) throw ArgumentError('Public share ID required');
      final share = await widget.api.publicShare(publicId);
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
      Text(arabic ? 'مشاركة منتهية قابلة للإلغاء' : 'Expiring, revocable share', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      TextField(controller: fileController, decoration: InputDecoration(labelText: arabic ? 'معرّف الملف' : 'File ID')),
      TextField(controller: versionController, decoration: InputDecoration(labelText: arabic ? 'معرّف النسخة' : 'Version ID')),
      TextField(controller: keyController, obscureText: true, decoration: InputDecoration(labelText: arabic ? 'مفتاح ملف النسخة فقط' : 'Version File Key only')),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: createShare, child: Text(arabic ? 'إنشاء رابط مشاركة' : 'Create share link')),
      SelectableText(shareLink),
      const Text('The File Key is placed only in the fragment and is never sent to the backend.'),
      const Divider(),
      Text(arabic ? 'معاينة مجزأة' : 'Chunked preview', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      TextField(controller: publicIdController, decoration: InputDecoration(labelText: arabic ? 'معرّف المشاركة العام' : 'Public share ID')),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: () => loadPreview('image'), child: const Text('Image')),
        OutlinedButton(onPressed: () => loadPreview('pdf'), child: const Text('PDF')),
        OutlinedButton(onPressed: () => loadPreview('video'), child: const Text('Video')),
      ]),
      if (previewError.isNotEmpty) Text(previewError, style: const TextStyle(color: Colors.red)),
      if (previewBytes != null && previewKind == 'image' && pdfImage == null && video == null)
        Image.memory(previewBytes!, height: 300, fit: BoxFit.contain),
      if (pdfImage != null) Image.memory(pdfImage!.bytes, height: 300),
      if (video != null) AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!)),
    ]);
    return Directionality(textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: content);
  }
}
