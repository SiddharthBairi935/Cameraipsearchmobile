import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'dashboard_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const CameraIpSearchApp());
}
