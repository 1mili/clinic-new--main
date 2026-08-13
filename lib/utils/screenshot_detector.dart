import 'package:flutter_screenshot_callback_plus/flutter_screenshot_callback_plus.dart';

class ScreenshotDetector implements IScreenshotCallback {
  final void Function() onScreenshot;
  ScreenshotCallback? _callback;

  ScreenshotDetector({required this.onScreenshot});

  void start() {
    _callback = ScreenshotCallback();
    _callback!.startScreenshot();
    _callback!.setInterfaceScreenshotCallback(this);
  }

  void stop() {
    _callback?.stopScreenshot();
    _callback = null;
  }

  @override
  void screenshotCallback(String data) => onScreenshot();

  @override
  void deniedPermission() {}
}
