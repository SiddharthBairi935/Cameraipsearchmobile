import 'package:flutter/material.dart';
import '../services/camera_setup_navigation_policy.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// In-app setup surface for a camera already identified by the endpoint
/// detector. Main-frame navigation is restricted to that exact camera host.
class CameraSetupWebViewPage extends StatefulWidget {
  const CameraSetupWebViewPage({
    super.key,
    required this.uri,
    required this.title,
  });

  final Uri uri;
  final String title;

  @override
  State<CameraSetupWebViewPage> createState() => _CameraSetupWebViewPageState();
}

class _CameraSetupWebViewPageState extends State<CameraSetupWebViewPage> {
  late final WebViewController _controller;
  int _progress = 0;
  String? _failure;


