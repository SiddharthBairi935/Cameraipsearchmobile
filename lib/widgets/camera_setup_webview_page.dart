// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../services/camera_setup_navigation_policy.dart';

/// In-app setup surface for a camera already identified by the endpoint
/// detector. Navigation is restricted to the selected camera host.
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
  late final TextEditingController _addressController;
  int _progress = 0;
  String? _failure;
  bool _canGoBack = false;
  bool _canGoForward = false;
  Uri? _currentUri;
  bool _allowHttpFallback = false;
  bool _cameraSessionCleared = false;
  bool _allowRoutePop = false;

  @override
  void initState() {
    super.initState();
    _currentUri = widget.uri;
    _addressController = TextEditingController(text: widget.uri.toString());
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
        onPageStarted: (url) {
          if (!mounted) return;
          setState(() {
            _progress = 0;
            _failure = null;
            _addressController.text = url;
          });
          _refreshHistory();
        },
        onPageFinished: (url) {
          if (!mounted) return;
          setState(() {
            _progress = 100;
            _addressController.text = url;
            _currentUri = Uri.tryParse(url) ?? _currentUri;
          });
          _refreshHistory();
        },
        onUrlChange: (change) {
          final url = change.url;
          if (url == null || !mounted) return;
          final parsed = Uri.tryParse(url);
          if (parsed != null &&
              CameraSetupNavigationPolicy.allows(parsed, widget.uri, allowHttpFallback: _allowHttpFallback)) {
            setState(() {
              _currentUri = parsed;
              _addressController.text = url;
            });
          }
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _failure = error.description);
          }
        },
        onHttpAuthRequest: _handleHttpAuthRequest,
        onSslAuthError: _handleSslAuthError,
        onNavigationRequest: (request) {
          final candidate = Uri.tryParse(request.url);
          if (candidate != null &&
              CameraSetupNavigationPolicy.allows(candidate, widget.uri, allowHttpFallback: _allowHttpFallback)) {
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

  Future<void> _refreshHistory() async {
    final back = await _controller.canGoBack();
    final forward = await _controller.canGoForward();
    if (mounted) {
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    }
  }

  Future<void> _handleHttpAuthRequest(HttpAuthRequest request) async {
    if (request.host.toLowerCase() != widget.uri.host.toLowerCase()) {
      request.onCancel();
      if (mounted) {
        setState(() => _failure =
            'Authentication from a host other than the selected camera was blocked.');
      }
      return;
    }

    final username = TextEditingController();
    final password = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Camera login'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('The camera at ${request.host} requires HTTP authentication.'),
            const SizedBox(height: 12),
            TextField(
              controller: username,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Username'),
            ),
            TextField(
              controller: password,
              obscureText: true,
              onSubmitted: (_) => Navigator.pop(dialogContext, true),
              decoration: const InputDecoration(labelText: 'Password'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Sign in'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted) {
      request.onProceed(WebViewCredential(
        user: username.text,
        password: password.text,
      ));
    } else {
      request.onCancel();
    }
    username.dispose();
    password.dispose();
  }

  Future<void> _handleSslAuthError(SslAuthError error) async {
    // The platform implementations expose the challenged host differently.
    // Never allow an untrusted certificate for an external resource.
    final platformError = error.platform;
    String? challengedHost;
    if (platformError is AndroidSslAuthError) {
      challengedHost = Uri.tryParse(platformError.url)?.host;
    } else if (platformError is WebKitSslAuthError) {
      challengedHost = platformError.host;
    }

    if (challengedHost == null ||
        challengedHost.toLowerCase() != widget.uri.host.toLowerCase()) {
      await error.cancel();
      if (mounted) {
        setState(() => _failure =
            'An untrusted certificate from a host other than the selected camera was blocked.');
      }
      return;
    }

    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Camera HTTPS certificate warning'),
        content: Text(
          'The camera at $challengedHost presented a certificate that the device cannot verify. '
          '${platformError.description}\\n\\n'
          'Continue only if this is the camera you intentionally connected to a trusted local network. '
          'This exception applies to this request only and is not saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue once'),
          ),
        ],
      ),
    );
    if (proceed == true) {
      await error.proceed();
    } else {
      await error.cancel();
    }
  }

  Future<void> _submitAddress() async {
    final rawAddress = _addressController.text.trim();
    var candidate = Uri.tryParse(rawAddress);
    if (!rawAddress.contains('://')) {
      candidate = Uri.tryParse('${_currentUri?.scheme ?? widget.uri.scheme}://$rawAddress');
    }
    // Typing an HTTP URL is an explicit user choice to use the camera's
    // unencrypted fallback after HTTPS failed.
    if (candidate?.scheme == 'http' && widget.uri.scheme == 'https') {
      _allowHttpFallback = true;
    }
    if (candidate == null ||
        !CameraSetupNavigationPolicy.allows(
          candidate, widget.uri, allowHttpFallback: _allowHttpFallback)) {
      setState(() => _failure =
          'Enter an HTTP or HTTPS address for this camera only. Other hosts are blocked.');
      _addressController.text = _currentUri?.toString() ?? widget.uri.toString();
      return;
    }
    if (candidate.scheme == 'http' && widget.uri.scheme == 'https') {
      _allowHttpFallback = true;
    }
    await _controller.loadRequest(candidate);
  }

  Future<void> _tryAlternateScheme() async {
    final current = _currentUri ?? widget.uri;
    final nextScheme = current.scheme == 'https' ? 'http' : 'https';
    final port = current.hasPort ? current.port : (current.scheme == 'https' ? 443 : 80);
    final nextPort = switch (port) {
      443 => 80,
      8443 => 8080,
      80 => 443,
      8080 => 8443,
      _ => port,
    };
    final next = current.replace(
      scheme: nextScheme,
      port: nextPort == (nextScheme == 'https' ? 443 : 80) ? null : nextPort,
    );
    if (nextScheme == 'http' && widget.uri.scheme == 'https') {
      _allowHttpFallback = true;
    }
    await _controller.loadRequest(next);
  }

  Future<void> _clearCameraWebSession() async {
    if (_cameraSessionCleared) return;
    _cameraSessionCleared = true;
    // Remove camera browser state after setup. This app currently has only
    // this camera WebView, so clearing its shared app cookie store is safe.
    // If another WebView is introduced, replace this with origin-scoped cleanup.
    try {
      await _controller.runJavaScript(
        'try { localStorage.clear(); sessionStorage.clear(); } catch (_) {}',
      );
    } catch (_) {
      // Some legacy pages may not expose a scriptable storage context.
    }
    try {
      // The app uses a dedicated camera WebView surface. Clear its cache,
      // but do not call WebViewCookieManager.clearCookies(): that API clears
      // cookies globally for every WebView in the app, not just this camera.
      await _controller.clearCache();
    } catch (_) {
      // Closing the setup surface must remain possible on older WebViews.
    }
  }

  Future<void> _finishSetup(bool completed) async {
    await _clearCameraWebSession();
    if (!mounted) return;
    setState(() => _allowRoutePop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(completed);
    });
  }

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: _allowRoutePop,
    onPopInvokedWithResult: (didPop, result) async {
      if (!didPop && !_allowRoutePop) {
        await _finishSetup(false);
      }
    },
    child: Scaffold(
    appBar: AppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: 'Try ${_currentUri?.scheme == 'https' ? 'HTTP' : 'HTTPS'}',
          onPressed: _tryAlternateScheme,
          icon: const Icon(Icons.swap_horiz),
        ),
        IconButton(
          tooltip: 'Reload camera page',
          onPressed: () async { await _controller.reload(); },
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
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
        child: Row(children: [
          IconButton(
            tooltip: 'Back',
            onPressed: _canGoBack ? () async {
              await _controller.goBack();
              await _refreshHistory();
            } : null,
            icon: const Icon(Icons.arrow_back),
          ),
          IconButton(
            tooltip: 'Forward',
            onPressed: _canGoForward ? () async {
              await _controller.goForward();
              await _refreshHistory();
            } : null,
            icon: const Icon(Icons.arrow_forward),
          ),
          Expanded(
            child: TextField(
              controller: _addressController,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _submitAddress(),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.lock_outline),
                hintText: 'Camera address',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Open camera address',
            onPressed: _submitAddress,
            icon: const Icon(Icons.arrow_circle_right),
          ),
        ]),
      ),
      if ((_currentUri ?? widget.uri).scheme == 'http')
        Material(
          color: const Color(0xFF4A351D),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFFFFD08A), size: 18),
              SizedBox(width: 8),
              Expanded(child: Text(
                'Unencrypted HTTP connection. Use only on a trusted local network; credentials and camera settings are not encrypted in transit.',
                style: TextStyle(fontSize: 11, color: Color(0xFFFFE0B2)),
              )),
            ]),
          ),
        ),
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
                'Top-level navigation is restricted to this camera host. The camera page may still load embedded resources from other hosts. HTTP is unencrypted; a loaded page does not prove activation.',
                style: TextStyle(fontSize: 11),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: () => _finishSetup(true),
              child: const Text('Done — verify'),
            ),
          ]),
        ),
      ),
    ]),
    ),
  );
}
