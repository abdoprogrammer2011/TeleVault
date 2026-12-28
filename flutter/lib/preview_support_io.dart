import 'dart:io';
import 'package:video_player/video_player.dart';

Future<VideoPlayerController> createTeleVaultVideoController(List<int> bytes) async {
  final temp = await File('${Directory.systemTemp.path}/televault-preview-${DateTime.now().microsecondsSinceEpoch}.video').create();
  await temp.writeAsBytes(bytes, flush: true);
  final controller = VideoPlayerController.file(temp);
  await controller.initialize();
  return controller;
}
