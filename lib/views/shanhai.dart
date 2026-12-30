import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ShanhaiView extends ConsumerStatefulWidget {
  const ShanhaiView({super.key});

  @override
  ConsumerState<ShanhaiView> createState() => _ShanhaiViewState();
}

class _ShanhaiViewState extends ConsumerState<ShanhaiView> {
  late final TextEditingController _emailController;
  late final TextEditingController _passwordController;
  var _hidePassword = true;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _formError = '请填写网站邮箱和密码。');
      return;
    }
    setState(() => _formError = null);
    await ref.read(shanhaiAccountProvider.notifier).login(email, password);
    _passwordController.clear();
    if (!mounted) return;
    final state = ref.read(shanhaiAccountProvider);
    if (state.account != null && state.error == null) {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
    }
  }

  Widget _row(String title, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 88, child: Text(title)),
        const SizedBox(width: 8),
        Expanded(child: Text(value)),
      ],
    ),
  );

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 1 : 2)} ${units[unit]}';
  }

  String _formatExpiry(int seconds) {
    if (seconds <= 0) return '不限时';
    final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}-$month-$day $hour:$minute';
  }

  Widget _loginForm(ShanhaiAccountState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('网站账号登录', style: AppTextStyle.title2.of(context)),
        const SizedBox(height: 8),
        Text(
          '使用你在云际网站注册的邮箱和密码登录。密码仅用于本次认证，不会保存到本机。',
          style: AppTextStyle.body.of(context),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          autofillHints: [AutofillHints.username, AutofillHints.email],
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            hintText: '邮箱',
            border: AppShape.input,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: _hidePassword,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _login(),
          decoration: InputDecoration(
            hintText: '密码',
            border: AppShape.input,
            suffixIcon: IconButton(
              tooltip: _hidePassword ? '显示密码' : '隐藏密码',
              onPressed: () => setState(() => _hidePassword = !_hidePassword),
              icon: GlyphIcon(_hidePassword ? AppGlyphs.eye : AppGlyphs.eyeOff),
            ),
          ),
        ),
        if (_formError != null) ...[
          const SizedBox(height: 8),
          Text(_formError!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        if (state.error != null) ...[
          const SizedBox(height: 8),
          Text(state.error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: state.loading ? null : _login,
            icon: state.loading
                ? const SizedBox.square(
                    dimension: 18,
                    child: ActivityIndicator(size: 18),
                  )
                : const GlyphIcon(AppGlyphs.account, fill: 1),
            label: Text(state.loading ? '正在登录…' : '登录并同步订阅'),
          ),
        ),
      ],
    );
  }

  Widget _savedSession(ShanhaiAccountState state) {
    if (state.account == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('云际网站账号', style: AppTextStyle.title2.of(context)),
          const SizedBox(height: 10),
          if (state.loading)
            const Center(child: ActivityIndicator())
          else ...[
            if (state.error != null) Text(state.error!),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: state.loading
                      ? null
                      : () =>
                            ref.read(shanhaiAccountProvider.notifier).refresh(),
                  child: const Text('重新读取'),
                ),
                TextButton(
                  onPressed: () =>
                      ref.read(shanhaiAccountProvider.notifier).logout(),
                  child: const Text('退出登录'),
                ),
              ],
            ),
          ],
        ],
      );
    }

    final account = state.account!;
    final used = account.upload + account.download;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('云际网站账号', style: AppTextStyle.title2.of(context)),
        const SizedBox(height: 12),
        _row('邮箱', account.email.isEmpty ? '服务器未返回' : account.email),
        _row('当前套餐', account.subscriptionLabel),
        _row('到期时间', _formatExpiry(account.expire)),
        _row('已用流量', account.total > 0 ? _formatBytes(used) : '服务器未提供总流量'),
        _row('总流量', account.total > 0 ? _formatBytes(account.total) : '服务器未提供'),
        if (account.total > 0) ...[
          const SizedBox(height: 8),
          SubscriptionInfoView(subscriptionInfo: account.subscriptionInfo),
        ],
        if (state.subscriptionImportStatus != null) ...[
          const SizedBox(height: 12),
          Text(state.subscriptionImportStatus!),
        ],
        if (state.error != null) ...[
          const SizedBox(height: 8),
          Text(state.error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        const SizedBox(height: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: ButtonStyle(
                  minimumSize: Size.fromHeight(48),
                  textStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                onPressed: state.loading
                    ? null
                    : () => ref.read(shanhaiAccountProvider.notifier).refresh(),
                icon: state.loading
                    ? const SizedBox.square(
                        dimension: 18,
                        child: ActivityIndicator(size: 18),
                      )
                    : const GlyphIcon(AppGlyphs.refresh, fill: 1),
                label: const Text('刷新套餐与流量'),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: state.loading
                    ? null
                    : () => ref.read(shanhaiAccountProvider.notifier).logout(),
                child: const Text('退出登录'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(shanhaiAccountProvider);
    return Scaffold(
      title: '云际账号登录',
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('云际', style: AppTextStyle.title1.of(context)),
          const SizedBox(height: 4),
          Text('全天候连接，始终多一点', style: AppTextStyle.callout.of(context)),
          const SizedBox(height: 24),
          if (state.hasStoredAuth) _savedSession(state) else _loginForm(state),
          const SizedBox(height: 24),
          Text(
            '订阅链接由登录后的账号接口返回，并自动导入到本机配置；已有相同链接时不会重复添加。',
            style: AppTextStyle.footnote.of(context),
          ),
          const SizedBox(height: 24),
          Text(
            '开源声明：本应用遵循 GNU GPL-3.0 许可证，相关源代码与许可证随项目提供。',
            style: AppTextStyle.subheadline.of(context),
          ),
        ],
      ),
    );
  }
}
