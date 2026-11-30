import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// The phone apps have no in-page camera; selfie_capture_service uses the
/// device camera (image_picker) there instead. This stands in for
/// web_camera.dart, which uses browser-only libraries and would stop the
/// Android and iOS builds from compiling.
class WebCamera {
  static bool get isSupported => false;

  static Future<Uint8List?> capture({
    required BuildContext context,
    required String label,
    void Function(String reason)? onUnavailable,
  }) async =>
      null;
}
