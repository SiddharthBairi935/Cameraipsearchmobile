import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/camera_device.dart';
import '../services/camera_stream_uri.dart';

class CameraLiveViewPage extends StatefulWidget {
  const CameraLiveViewPage({super.key, required this.device, this.initialStreamUri, this.initialUsername = '', this.initialPassword = ''});

  final CameraDevice device;
  final Uri? initialStreamUri;
  final String initialUsername;
  final String initialPassword;

  @override
  State<CameraLiveViewPage> createState() => _CameraLiveViewPageState();
}

class _CameraLiveViewPageState extends State<CameraLiveViewPage> {
  late final Player _player;
  late final VideoController _videoController;
  late final TextEditingController _urlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  StreamSubscription<String>? _errorSubscription;
  StreamSubscription<int?>? _widthSubscription;
  bool _opened = false;
  String? _error;
  bool _connecting = false;
  bool _connected = false;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _videoController = VideoController(_player);
    _urlController = TextEditingController(
      text: widget.initialStreamUri?.toString() ?? 'rtsp://${widget.device.ipAddress}:554/',
    );
    _usernameController = TextEditingController(text: widget.initialUsername);
    _passwordController = TextEditingController(text: widget.initialPassword);
    _errorSubscription = _player.stream.error.listen((message) {
      if (!mounted) return;
      setState(() {
        _error = message.replaceAll(
          RegExp(r'://[^/@\s]+:[^/@\s]+@'),
          '://***@',
        );
        _connecting = false;
        _connected = false;
        _opened = false;
      });
    });
    _widthSubscription = _player.stream.width.listen((width) {
      if (!mounted || width == null || width <= 0) return;
      setState(() {
        _connected = true;
        _connecting = false;
        _opened = true;
      });
    });
  }

  Future<void> _connect() async {
    final result = buildCameraStreamUri(
      cameraIp: widget.device.ipAddress,
      rawUrl: _urlController.text,
      username: _usernameController.text,
      password: _passwordController.text,
    );
    if (!result.isSuccess) {
      setState(() => _error = result.error);
      return;
    }
    setState(() {
      _connecting = true;
      _connected = false;
      _error = null;
    });
    try {
      await _player.stop();
      await _player.open(Media(result.uri.toString()));
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _connected = false;
        _opened = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _connected = false;
        _error = error.toString().replaceAll(
          RegExp(r'://[^/@\s]+:[^/@\s]+@'),
          '://***@',
        );
        _opened = false;
      });
    }
  }

  @override
  void dispose() {
    _errorSubscription?.cancel();
    _widthSubscription?.cancel();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        'Live view · ${widget.device.userLabel.isEmpty ? widget.device.ipAddress : widget.device.userLabel}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: Colors.black,
              child: Video(controller: _videoController),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Icon(
            _connected ? Icons.circle : Icons.circle_outlined,
            size: 12,
            color: _connected ? Colors.greenAccent : Colors.white54,
          ),
          const SizedBox(width: 8),
          Text(
            _connecting ? 'Connecting to camera…' : _connected ? 'Live video' : _opened ? 'Waiting for video frames…' : 'Not connected',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          if (_connecting) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: 16),
        TextField(
          controller: _urlController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'RTSP stream URL',
            hintText: 'rtsp://192.168.1.100:554/stream1',
            helperText: 'Use the RTSP path documented for this camera model.',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _usernameController,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Camera username (optional)'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _passwordController,
          obscureText: true,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Camera password (optional)'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _connecting ? null : _connect,
          icon: const Icon(Icons.play_arrow),
          label: Text(_connecting ? 'Connecting…' : 'Connect live stream'),
        ),
        const SizedBox(height: 8),
        const Text(
          'The URL is restricted to the selected camera IP. Credentials are used only for this playback session and are not saved by this screen. Some cameras require a model-specific RTSP path or ONVIF-enabled stream profile.',
          style: TextStyle(fontSize: 12, color: Colors.white60, height: 1.4),
        ),
      ],
    ),
  );
}
