part of 'shanhai.dart';

bool _isPaid(Profile? p, [ShanhaiAccount? account]) {
  if (account != null) return account.isPaidPlan;
  final label = p?.realLabel.trim() ?? '';
  // Never infer a paid tier from the SHANHAI brand name alone.
  if (RegExp(r'免费|free|trial|试用', caseSensitive: false).hasMatch(label)) {
    return false;
  }
  return RegExp(
    r'轻量|标准|大流量|premium|standard|paid|lite|light|large',
    caseSensitive: false,
  ).hasMatch(label);
}

class ShanhaiMine extends ConsumerStatefulWidget {
  const ShanhaiMine({super.key});

  @override
  ConsumerState<ShanhaiMine> createState() => _ShanhaiMineState();
}

class _ShanhaiMineState extends ConsumerState<ShanhaiMine> {
  final _link = TextEditingController();
  final Set<int> _refreshingProfiles = {};
  bool _isScanning = false;
  Profile? _pendingSwitchProfile;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _importLink(String? link) async {
    final value = link?.trim();
    if (value == null || value.isEmpty) return;
    _link.clear();
    final previousProfileIds = ref
        .read(profilesProvider)
        .map((profile) => profile.id)
        .toSet();
    final activeProfileId = ref.read(currentProfileIdProvider);
    await ref.read(profilesActionProvider.notifier).addProfileFromLink(value);
    if (!mounted) return;
    final importedProfile = ref
        .read(profilesProvider)
        .where(
          (profile) =>
              profile.url == value && !previousProfileIds.contains(profile.id),
        )
        .lastOrNull;
    if (importedProfile == null ||
        activeProfileId == null ||
        activeProfileId == importedProfile.id) {
      return;
    }
    setState(() => _pendingSwitchProfile = importedProfile);
  }

  Future<void> _switchImportedProfile(Profile profile) async {
    await _confirmAndSwitchProfile(context, ref, profile);
    if (!mounted) return;
    if (ref.read(currentProfileIdProvider) == profile.id) {
      setState(() => _pendingSwitchProfile = null);
    }
  }

  Future<void> _refreshProfile(Profile profile) async {
    if (!_refreshingProfiles.add(profile.id)) return;
    setState(() {});
    try {
      await globalState.safeRun(
        () => ref.read(profilesActionProvider.notifier).updateProfile(profile),
        silence: false,
      );
    } finally {
      if (mounted) setState(() => _refreshingProfiles.remove(profile.id));
    }
  }

  Future<void> _deleteProfile(Profile profile) async {
    final action = ref.read(profilesActionProvider.notifier);
    final users = await action.providerUsers(profile);
    if (!mounted) return;
    final isSubscription = profile.url.trim().isNotEmpty;
    final message = users.isEmpty
        ? isSubscription
              ? '将从本机移除此订阅记录及已下载配置。服务器上的订阅和账号不会改变。'
              : '将从本机移除此配置文件。'
        : isSubscription
        ? '此订阅还被以下本机配置引用：${users.map((item) => item.realLabel).join('、')}。删除只移除本机订阅记录和配置，服务器上的订阅和账号不会改变。'
        : '此配置还被以下本机配置引用：${users.map((item) => item.realLabel).join('、')}。删除只移除本机配置。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _material(
        AlertDialog(
          title: isSubscription ? '删除本机订阅？' : '删除本机配置？',
          child: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await action.deleteProfile(profile.id);
  }

  Future<void> _scanAndImport() async {
    if (_isScanning) return;
    _isScanning = true;
    try {
      final url = await ui.BaseNavigator.push<String>(
        context,
        const ScanPage(),
      );
      if (url == null || !mounted) return;
      await ui.whenRouteSettled(context);
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_importLink(url));
      });
    } finally {
      _isScanning = false;
    }
  }

  Widget _subscriptionSummary(int? currentId) {
    final currentProfile = ref.watch(currentProfileProvider);
    final account = ref.watch(shanhaiAccountProvider).account;
    final info = currentProfile?.subscriptionInfo;
    return Column(
      children: [
        _box(
          Row(
            children: [
              Expanded(
                child: Text(
                  '当前套餐 · ${account?.subscriptionLabel ?? (_isPaid(currentProfile, account) ? '付费版' : '免费版')}',
                  style: _t(context, 16, _ink, true),
                ),
              ),
              if (currentId != null)
                Text('使用中', style: _t(context, 12, _green, true)),
            ],
          ),
        ),
        if (info != null && info.total > 0)
          const ShanhaiHome()._traffic(context, info),
      ],
    );
  }

  Widget _profileCard(Profile profile, int? currentId) => _box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                profile.realLabel,
                style: _t(context, 16, _ink, true),
              ),
            ),
            if (profile.id == currentId)
              const GlyphIcon(AppGlyphs.checkCircle, color: _green),
          ],
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 4,
            children: [
              Tooltip(
                message: profile.url.trim().isNotEmpty
                    ? '重新获取订阅配置'
                    : '本地配置不支持刷新',
                child: TextButton.icon(
                  onPressed:
                      profile.url.trim().isEmpty ||
                          _refreshingProfiles.contains(profile.id)
                      ? null
                      : () => _refreshProfile(profile),
                  icon: _refreshingProfiles.contains(profile.id)
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: ActivityIndicator(size: 16),
                        )
                      : const GlyphIcon(AppGlyphs.refresh),
                  label: const Text('刷新'),
                ),
              ),
              TextButton.icon(
                onPressed: () => _deleteProfile(profile),
                icon: const GlyphIcon(AppGlyphs.delete),
                label: const Text('删除'),
              ),
            ],
          ),
        ),
      ],
    ),
    active: profile.id == currentId,
    onTap: () => ref.read(currentProfileIdProvider.notifier).value = profile.id,
  );

  Widget _pendingSwitchCard(int? currentId) {
    final pending = _pendingSwitchProfile;
    if (pending == null || pending.id == currentId)
      return const SizedBox.shrink();
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '已导入“${pending.realLabel}”；当前配置未更改。切换会替换当前核心配置。',
            style: _t(context, 13, _sub),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () => unawaited(_switchImportedProfile(pending)),
              child: const Text('切换并应用'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _importCard() => _box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('导入订阅', style: _t(context, 16, _ink, true)),
        TextField(
          controller: _link,
          style: _t(context, 16),
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: '粘贴订阅链接或节点链接',
            filled: true,
            fillColor: _bg,
            contentPadding: const EdgeInsets.all(14),
            border: AppShape.input.copyWith(
              borderSide: const BorderSide(color: Color(0xFF333833)),
            ),
            enabledBorder: AppShape.input.copyWith(
              borderSide: const BorderSide(color: Color(0xFF333833)),
            ),
            focusedBorder: AppShape.input.copyWith(
              borderSide: const BorderSide(color: _green, width: 2),
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _isScanning ? null : _scanAndImport,
          icon: const GlyphIcon(AppGlyphs.qrCode),
          label: const Text('扫描二维码'),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => _importLink(_link.text),
          child: const Text('导入订阅'),
        ),
      ],
    ),
  );

  Future<void> _openMemberCenter() async {
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (_, __, ___) => const ShanhaiMemberWebView(),
      ),
    );
  }

  Future<void> _syncSubscription() async {
    final notifier = ref.read(shanhaiAccountProvider.notifier);
    final accountState = ref.read(shanhaiAccountProvider);
    if (accountState.hasStoredAuth) {
      await notifier.refresh();
      return;
    }
    final loggedIn = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        pageBuilder: (_, __, ___) => const account_view.ShanhaiView(),
      ),
    );
    if (!mounted || loggedIn != true) return;
    // Native login saves auth_data and imports the returned subscribe_url.
  }

  Widget _accountCard() {
    final accountState = ref.watch(shanhaiAccountProvider);
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const GlyphIcon(AppGlyphs.star, color: _green),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      accountState.hasStoredAuth ? '会员中心' : '会员中心 / 登录',
                      style: _t(context, 16, _ink, true),
                    ),
                    Text(
                      accountState.account?.email ??
                          (accountState.hasStoredAuth
                              ? '已登录，查看套餐并同步订阅'
                              : '登录云际账号，查看套餐并同步订阅'),
                      style: _t(context, 12, _sub),
                    ),
                  ],
                ),
              ),
              const GlyphIcon(AppGlyphs.chevronForward, color: _sub),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: ButtonStyle(
                minimumSize: const Size.fromHeight(56),
                textStyle: _t(context, 17, _ink, true),
              ),
              onPressed: _openMemberCenter,
              icon: const GlyphIcon(AppGlyphs.star, fill: 1, size: 22),
              label: const Text('打开会员中心'),
            ),
          ),
          if (accountState.hasStoredAuth)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: accountState.loading
                    ? null
                    : () => ref.read(shanhaiAccountProvider.notifier).logout(),
                icon: const GlyphIcon(AppGlyphs.account),
                label: const Text('退出登录'),
              ),
            ),
        ],
      ),
      onTap: _openMemberCenter,
    );
  }

  Widget _aboutCard() => _box(
    Row(
      children: [
        const GlyphIcon(AppGlyphs.info, color: _green),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('关于', style: _t(context, 16, _ink, true)),
              Text('软件说明、使用须知与开源声明', style: _t(context, 12, _sub)),
            ],
          ),
        ),
        const GlyphIcon(AppGlyphs.chevronForward, color: _sub),
      ],
    ),
    onTap: () => Navigator.of(context).push(
      PageRouteBuilder<void>(pageBuilder: (_, __, ___) => const AboutView()),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);
    return _page(context, [
      _title(context, '我的订阅', '通过云际原生账号登录同步订阅配置'),
      _box(
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: ref.watch(shanhaiAccountProvider).loading
                ? null
                : _syncSubscription,
            icon: ref.watch(shanhaiAccountProvider).loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: ActivityIndicator(size: 18),
                  )
                : const GlyphIcon(AppGlyphs.refresh, fill: 1),
            label: const Text('同步订阅'),
          ),
        ),
      ),
      if (ref.watch(shanhaiAccountProvider).subscriptionImportStatus != null)
        Text(
          ref.watch(shanhaiAccountProvider).subscriptionImportStatus!,
          style: _t(context, 12, _sub),
        ),
      if (ref.watch(shanhaiAccountProvider).error != null)
        Text(
          ref.watch(shanhaiAccountProvider).error!,
          style: _t(context, 12, const Color(0xFFB3261E)),
        ),
      _subscriptionSummary(currentId),
      for (final profile in profiles) _profileCard(profile, currentId),
      _pendingSwitchCard(currentId),
      _accountCard(),
      _aboutCard(),
    ]);
  }
}
