import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

class ShanhaiMemberWebView extends StatefulWidget {
  const ShanhaiMemberWebView({super.key});

  @override
  State<ShanhaiMemberWebView> createState() => _ShanhaiMemberWebViewState();
}

class _ShanhaiMemberWebViewState extends State<ShanhaiMemberWebView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (error) {
            // Keep the WebView's native error state visible.
          },
        ),
      )
      ..loadRequest(Uri.parse('https://panel.724120.xyz'));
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
              '购买套餐、提交工单及邀请好友请在此办理。账号登录与订阅同步请使用 App 原生页面。',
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
