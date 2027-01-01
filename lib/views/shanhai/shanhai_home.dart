part of 'shanhai.dart';

final _shanhaiHomeRegionProvider =
    NotifierProvider<_ShanhaiHomeRegionNotifier, String?>(
      _ShanhaiHomeRegionNotifier.new,
    );

class _ShanhaiHomeRegionNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? region) => state = region;
}

class ShanhaiHome extends ConsumerWidget {
  const ShanhaiHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRunning = ref.watch(isStartProvider);
    final coreConnected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final tunEnabled = ref.watch(
      updateParamsProvider.select((patch) => patch.tun?.enable ?? false),
    );
    final isAndroid = system.isAndroid;
    final serviceView = ref.watch(androidServiceViewProvider);
    final observation = serviceView.last;
    final vpnSetting = ref.watch(vpnSettingProvider);
    final vpnStateKnown =
        !isAndroid ||
        (serviceView.known && observation != null && observation.settled);
    final androidObservationConfirmed =
        vpnStateKnown &&
        observation?.wanted == true &&
        observation?.paused != true;
    final vpnActive = shanhaiVpnActive(
      isAndroid: isAndroid,
      coreTunEnabled: tunEnabled,
      androidActualVpnEnabled: observation?.actual?.options.enable == true,
      androidObservationConfirmed: androidObservationConfirmed,
    );
    final on = isRunning && coreConnected && vpnActive;
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final profile = ref.watch(currentProfileProvider);
    final group = _mainGroup(
      ref.watch(groupsProvider),
      preferredName: profile?.currentGroupName,
    );
    final node = group == null
        ? null
        : ref.watch(selectedProxyNameProvider(group.name));
    final actualNode = node == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(node)).proxyName;
    final probe = actualNode == null
        ? null
        : ref.watch(shanhaiProbeProvider.select((state) => state[actualNode]));
    final info = profile?.subscriptionInfo;
    final account = ref.watch(shanhaiAccountProvider).account;
    final isPaid = _isPaid(profile, account);
    final connectionLabel = !isRunning
        ? '未连接'
        : !coreConnected
        ? '连接中'
        : !vpnStateKnown
        ? 'VPN 状态确认中'
        : vpnActive
        ? '已连接'
        : '未启用 VPN';
    final connectionHint = !isRunning
        ? isAndroid
              ? '点击大圆圈启动 VPN；未授权时会请求系统许可'
              : '当前节点已准备好，连接状态由你控制'
        : !coreConnected
        ? '正在启动核心与 VPN 服务'
        : !vpnStateKnown
        ? '正在等待 Android VPN 服务报告实际状态'
        : vpnActive
        ? isAndroid
              ? 'Core 与 Android VPN 服务已启动'
              : 'Core 与 VPN/TUN 已启动'
        : isAndroid && vpnSetting.enable
        ? 'Core 已启动，但 Android VPN 隧道未运行。点击大圆圈重试并授权。'
        : isAndroid
        ? 'VPN 开关已关闭。点击大圆圈启用；需要时会请求系统授权。'
        : 'Core 已启动，但 TUN 未启用，系统流量不会进入代理';

    return _page(context, [
      _connectionStatus(
        context,
        on: on,
        isRunning: isRunning,
        connectionLabel: connectionLabel,
        connectionHint: connectionHint,
        onTap: () => unawaited(
          _onConnectionTap(
            context,
            ref,
            isAndroid: isAndroid,
            isRunning: isRunning,
            coreConnected: coreConnected,
            vpnStateKnown: vpnStateKnown,
            vpnActive: vpnActive,
          ),
        ),
      ),
      _nodeModeCard(
        context,
        ref,
        node: actualNode ?? node,
        delayLabel: _probeLabel(probe),
        delayColor: _probeColor(probe),
        mode: mode,
        isPaid: isPaid,
        selectedRegion: ref.watch(_shanhaiHomeRegionProvider),
      ),
      if (info != null && info.total > 0) _traffic(context, info),
    ]);
  }

  Future<void> _onConnectionTap(
    BuildContext context,
    WidgetRef ref, {
    required bool isAndroid,
    required bool isRunning,
    required bool coreConnected,
    required bool vpnStateKnown,
    required bool vpnActive,
  }) async {
    unawaited(HapticFeedback.selectionClick());
    if (isAndroid && !isRunning) {
      if (!ref.read(vpnSettingProvider).enable) {
        ref
            .read(vpnSettingProvider.notifier)
            .update((state) => state.copyWith(enable: true));
      }
      ref.read(commonActionProvider.notifier).toggleRunning();
      return;
    }
    if (isAndroid && isRunning && coreConnected && !vpnStateKnown) return;
    if (isAndroid && isRunning && coreConnected && !vpnActive) {
      if (!ref.read(vpnSettingProvider).enable) {
        ref
            .read(vpnSettingProvider.notifier)
            .update((state) => state.copyWith(enable: true));
      }
      final current = ref.read(androidServiceViewProvider).last;
      final setup = ref.read(setupActionProvider.notifier);
      try {
        if (current != null &&
            current.run != null &&
            current.actual != null &&
            current.settled &&
            current.wanted &&
            !current.paused) {
          final options = await ref.read(vpnOptionsProvider.future);
          await setup.restartVpn((id: current.run!, options: options));
        } else {
          final stopped = await setup.setRunning(false);
          if (!stopped || !context.mounted) return;
          await setup.setRunning(true, initialize: !ref.read(initProvider));
        }
      } catch (_) {
        if (context.mounted) {
          _showNotice(context, 'VPN 启动失败，请检查系统授权后重试');
        }
      }
      return;
    }
    ref.read(commonActionProvider.notifier).toggleRunning();
  }

  Widget _connectionStatus(
    BuildContext context, {
    required bool on,
    required bool isRunning,
    required String connectionLabel,
    required String connectionHint,
    required VoidCallback onTap,
  }) => Column(
    children: [
      const SizedBox(height: 8),
      Center(
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 168,
            height: 168,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on
                  ? _green
                  : isRunning
                  ? _amber
                  : const Color(0xFF2A2E2A),
              border: Border.all(color: _card, width: 10),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: _green.withValues(alpha: 0.20),
                        blurRadius: 28,
                        offset: const Offset(0, 10),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              connectionLabel,
              style: _t(context, 22, on ? _bg : _sub, true),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Center(
        child: Column(
          children: [
            Text(
              on
                  ? '已连接'
                  : isRunning
                  ? connectionLabel
                  : '点上面的大圆圈开始',
              style: _t(context, 18, _ink, true),
            ),
            const SizedBox(height: 4),
            Text(connectionHint, style: _t(context, 13, _sub)),
          ],
        ),
      ),
    ],
  );

  Widget _nodeModeCard(
    BuildContext context,
    WidgetRef ref, {
    required String? node,
    required String delayLabel,
    required Color delayColor,
    required Mode mode,
    required bool isPaid,
    required String? selectedRegion,
  }) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: _box(
      Column(
        children: [
          Row(
            children: [
              Text('当前节点', style: _t(context, 13, _sub)),
              const Spacer(),
              Flexible(
                child: Text(
                  node ?? '请先导入订阅',
                  style: _t(context, 15, _ink, true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('延迟', style: _t(context, 13, _sub)),
              const Spacer(),
              Text(delayLabel, style: _t(context, 15, delayColor, true)),
            ],
          ),
          if (isPaid) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('优选国家', style: _t(context, 13, _sub)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final region in _regions)
                  GestureDetector(
                    onTap: () => ref
                        .read(_shanhaiHomeRegionProvider.notifier)
                        .select(region.$2),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selectedRegion == region.$2 ? _green : _card,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${region.$1} ${region.$2}',
                        style: _t(
                          context,
                          13,
                          selectedRegion == region.$2 ? _bg : _ink,
                          true,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: _bg),
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                _modeButton(context, ref, mode, Mode.rule, '规则模式'),
                _modeButton(context, ref, mode, Mode.global, '全局模式'),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              mode == Mode.rule ? '规则模式：按分流规则决定连接方式' : '全局模式：所有流量都通过当前代理组',
              style: _t(context, 12, _sub),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _modeButton(
    BuildContext context,
    WidgetRef ref,
    Mode mode,
    Mode value,
    String label,
  ) => Expanded(
    child: Container(
      height: 44,
      decoration: BoxDecoration(
        border: Border.all(
          color: mode == value ? _error : const Color(0xFF3A3D39),
          width: mode == value ? 1.8 : 1,
        ),
        borderRadius: BorderRadius.circular(12),
        color: mode == value ? _card : const Color(0x00000000),
      ),
      child: TextButton(
        style: ButtonStyle(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          foregroundColor: WidgetStatePropertyAll<Color?>(
            mode == value ? _error : _sub,
          ),
        ),
        onPressed: () => ref.read(setupActionProvider.notifier).changeMode(value),
        child: Text(
          label,
          style: _t(context, 16, mode == value ? _error : _sub, true),
        ),
      ),
    ),
  );

  String _formatTraffic(int bytes) {
    const mb = 1024 * 1024;
    const gb = 1024 * mb;
    if (bytes < gb) return '${(bytes / mb).toStringAsFixed(2)} MB';
    return '${(bytes / gb).toStringAsFixed(2)} GB';
  }

  Widget _traffic(BuildContext context, SubscriptionInfo info) {
    final usedBytes = info.upload + info.download;
    final remainingBytes = (info.total - usedBytes).clamp(0, info.total);
    final expire = info.expire > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            info.expire * 1000,
          ).toString().substring(0, 10)
        : '长期';
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '已用流量 ${_formatTraffic(usedBytes)} / ${_formatTraffic(info.total)}',
            style: _t(context, 16, _ink, true),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: info.total > 0
                ? (usedBytes / info.total).clamp(0.0, 1.0)
                : 0,
            backgroundColor: _card,
            minHeight: 10,
          ),
          const SizedBox(height: 10),
          Text(
            '剩余 ${_formatTraffic(remainingBytes)}　到期：$expire',
            style: _t(context, 12, _sub),
          ),
        ],
      ),
    );
  }
}

const _regions = [
  ('🇯🇵', '日本', r'日本|🇯🇵|\bJP|Japan'),
  ('🇸🇬', '新加坡', r'新加坡|狮城|獅城|🇸🇬|\bSG|Singapore'),
  ('🇺🇸', '美国', r'美国|🇺🇸|\bUS|United States'),
  ('🇭🇰', '香港', r'香港|中国香港|🇭🇰|\bHK|Hong ?Kong'),
];

const _koreaRegionPattern =
    r'韩国|韓國|🇰🇷|\bKR\b|\bKR[-_][A-Z]|\bKOR\b|\bKOR[-_][A-Z]|Korea|South\s*Korea|Seoul|首尔|首爾';

const _nodeRegions = [
  ..._regions,
  ('🇰🇷', '韩国', _koreaRegionPattern),
  ('🇹🇼', '中国台湾', r'台湾|🇹🇼|\bTW|Taiwan'),
];
