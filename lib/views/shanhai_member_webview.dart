import 'dart:convert';

import 'package:fl_clash/widgets/widgets.dart';
import 'package:fl_clash/services/shanhai_account.dart';
import 'package:flutter/material.dart' show ScaffoldMessenger, SnackBar, Text;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

class ShanhaiMemberWebView extends ConsumerStatefulWidget {
  const ShanhaiMemberWebView({super.key});

  @override
  ConsumerState<ShanhaiMemberWebView> createState() =>
      _ShanhaiMemberWebViewState();
}

class _ShanhaiMemberWebViewState extends ConsumerState<ShanhaiMemberWebView> {
  late final WebViewController _controller;
  bool _handlingAuth = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'YunjiAuthBridge',
        onMessageReceived: _onBridgeMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: _onPageFinished,
          onWebResourceError: (error) {
            // Keep the WebView's native error state visible.
          },
        ),
      )
      ..loadRequest(Uri.parse('https://panel.724120.xyz'));
  }

  Future<void> _onPageFinished(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host != 'panel.724120.xyz') return;
    await _controller.runJavaScript(r"""
(function () {
  if (window.__yunjiAuthBridgeInstalled) return;
  window.__yunjiAuthBridgeInstalled = true;

  function sendAuth(value) {
    if (typeof value !== 'string' || value.length === 0 || value.length > 8192) return;
    try {
      YunjiAuthBridge.postMessage(JSON.stringify({
        type: 'auth_data',
        auth_data: value
      }));
    } catch (_) {}
  }

  function findAuth(value, depth) {
    if (!value || depth > 5 || typeof value !== 'object') return null;
    if (typeof value.auth_data === 'string' && value.auth_data.length > 0) {
      return value.auth_data;
    }
    if (Array.isArray(value)) {
      for (const item of value) {
        const found = findAuth(item, depth + 1);
        if (found) return found;
      }
    } else {
      for (const key of Object.keys(value)) {
        const found = findAuth(value[key], depth + 1);
        if (found) return found;
      }
    }
    return null;
  }

  const originalFetch = window.fetch;
  if (originalFetch) {
    window.fetch = async function () {
      const args = arguments;
      const requestUrl = String(args[0] && args[0].url ? args[0].url : args[0]);
      const response = await originalFetch.apply(this, args);
      if (requestUrl.indexOf('/api/v1/passport/auth/login') >= 0 ||
          requestUrl.indexOf('/api/v1/user/login') >= 0) {
        try {
          const payload = await response.clone().json();
          const auth = findAuth(payload, 0);
          if (auth) sendAuth(auth);
        } catch (_) {}
      }
      return response;
    };
  }

  const originalOpen = XMLHttpRequest.prototype.open;
  const originalSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, requestUrl) {
    this.__yunjiLoginRequest = String(requestUrl).indexOf('/api/v1/passport/auth/login') >= 0 ||
      String(requestUrl).indexOf('/api/v1/user/login') >= 0;
    return originalOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function () {
    if (this.__yunjiLoginRequest) {
      this.addEventListener('load', function () {
        try {
          const payload = JSON.parse(this.responseText);
          const auth = findAuth(payload, 0);
          if (auth) sendAuth(auth);
        } catch (_) {}
      });
    }
    return originalSend.apply(this, arguments);
  };
})();
""");
  }

  Future<void> _onBridgeMessage(JavaScriptMessage message) async {
    if (_handlingAuth) return;
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map || decoded['type'] != 'auth_data') return;
      final authData = decoded['auth_data'];
      if (authData is! String || authData.trim().isEmpty) return;
      _handlingAuth = true;
      await ref.read(shanhaiAccountProvider.notifier).acceptWebAuthData(authData);
      if (!mounted) return;
      final accountState = ref.read(shanhaiAccountProvider);
      if (accountState.account != null && accountState.error == null) {
        Navigator.of(context).pop(true);
      } else {
        final error = accountState.error ?? '登录凭据已收到，但账号同步未完成。';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
        _handlingAuth = false;
      }
    } catch (_) {
      _handlingAuth = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('登录信息回传失败，请重新登录。')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '会员中心',
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: const Color(0xFFFFF0D8),
            child: const Text(
              '登录面板前请关闭 VPN，使用直连网络。公告、套餐和购买均在此页面办理。',
              style: TextStyle(
                color: Color(0xFF704A18),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
