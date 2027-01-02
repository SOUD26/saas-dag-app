import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

class CameraInfo {
  const CameraInfo(this.id, this.label);
  final String id;
  final String label;
}

const bool webcamSupported = false;

Future<List<CameraInfo>> listCameras() async => const [];

Future<XFile?> captureWebcam(BuildContext context, String deviceId, String title, {double maxWidth = 1600, int quality = 85}) async =>
    null;
