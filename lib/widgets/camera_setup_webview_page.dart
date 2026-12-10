import 'package:flutter/material.dart';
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

  bool _isAllowed(Uri candidate) {
    final scheme = candidate.scheme.toLowerCase();
    return candidate.isAbsolute &&
        (scheme == 'http' || scheme == 'https') &&
        candidate.userInfo.isEmpty &&
        candidate.host.isNotEmpty &&
        candidate.host.toLowerCase() == widget.uri.host.toLowerCase();
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
        onPageStarted: (_) {
          if (mounted) setState(() { _progress = 0; _failure = null; });
        },
        onPageFinished: (_) {
          if (mounted) setState(() => _progress = 100);
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _failure = error.description);
          }
        },
        onNavigationRequest: (request) {
          final candidate = Uri.tryParse(request.url);
          if (candidate != null && _isAllowed(candidate)) {
            return NavigationDecision.navigate;
          }
          if (mounted) {
            setState(() => _failure =
                'Navigation outside the selected camera host was blocked.');
          }
          return NavigationDecision.prevent;
        },
      ))
      ..loadRequest(widget.uri);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: 'Reload camera page',
          onPressed: () => _controller.reload(),
          icon: const Icon(Icons.refresh),
        ),
      ],
      bottom: _progress < 100
          ? PreferredSize(
              preferredSize: const Size.fromHeight(3),
              child: LinearProgressIndicator(value: _progress / 100),
            )
          : null,
    ),
    body: Column(children: [
      if (_failure != null)
        Material(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              const Icon(Icons.warning_amber),
              const SizedBox(width: 8),
              Expanded(child: Text(_failure!)),
            ]),
          ),
        ),
      Expanded(child: WebViewWidget(controller: _controller)),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            const Expanded(
              child: Text(
                'Only this camera host can be opened. A loaded page does not prove activation.',
                style: TextStyle(fontSize: 11),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Done — verify'),
            ),
          ]),
        ),
      ),
    ]),
  );
}
