part of 'shanhai.dart';

class ShanhaiNodes extends ConsumerStatefulWidget {
  const ShanhaiNodes({super.key});

  @override
  ConsumerState<ShanhaiNodes> createState() => _ShanhaiNodesState();
}

class _ShanhaiNodesState extends ConsumerState<ShanhaiNodes> {
  String? _autoRegion;
  String? _autoPickedRegion;
  bool _autoTestedOnOpen = false;
  bool _refreshingSubscription = false;
  bool _testingSpeed = false;
  bool _autoEnabled = false;
  Timer? _autoTimer;
  Timer? _healthTimer;
  Future<void> Function(bool force, bool quiet)? _autoTick;
  Future<void> Function()? _healthTick;

  @override
  void dispose() {
    _autoTimer?.cancel();
    _healthTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshSubscription() async {
    if (_refreshingSubscription) return;
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.url.trim().isEmpty) return;
    setState(() => _refreshingSubscription = true);
    try {
      await globalState.safeRun(() async {
        final account = ref.read(shanhaiAccountProvider);
        if (account.hasStoredAuth) {
          await ref.read(shanhaiAccountProvider.notifier).refresh();
          final refreshed = ref.read(shanhaiAccountProvider);
          if (refreshed.error == null &&
              refreshed.subscriptionImportStatus == '订阅已同步。') {
            return;
          }
        }
        await ref.read(profilesActionProvider.notifier).updateProfile(profile);
      }, silence: false);
    } finally {
      if (mounted) setState(() => _refreshingSubscription = false);
    }
  }

  void _setAutoEnabled(bool enabled, {required bool paidMode}) {
    if (_autoEnabled != enabled) setState(() => _autoEnabled = enabled);
    _autoTimer?.cancel();
    _healthTimer?.cancel();
    _autoTimer = null;
    _healthTimer = null;
    if (enabled) {
      _autoTimer = Timer.periodic(const Duration(minutes: 10), (_) {
        _autoTick?.call(false, true);
      });
      if (paidMode) {
        _healthTimer = Timer.periodic(const Duration(seconds: 15), (_) {
          _healthTick?.call();
        });
      }
    }
  }

  String? _countryOf(Proxy proxy) {
    final residential = _isHomeProxy(proxy);
    for (final region in _nodeRegions) {
      if (RegExp(region.$3, caseSensitive: false).hasMatch(proxy.name)) {
        if (residential && region.$2 == '日本') return '日本家宽';
        if (residential && region.$2 == '韩国') return '韩国家宽';
        return region.$2;
      }
    }
    return null;
  }

  Future<void> _runAutoSelection(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid, {
    bool force = false,
    bool quiet = false,
  }) async {
    if (!_autoEnabled && !force) return;
    final country = isPaid
        ? (_autoRegion ?? selection.selectedRegion?.$2)
        : null;
    if (isPaid && country == null) {
      if (!quiet) _showNotice(context, '请先选择优选地区');
      return;
    }

    Group? nestedGroup;
    List<Proxy> targets;
    if (isPaid) {
      final autoGroupProxy = candidates.autoGroups
          .where((proxy) => _countryOf(proxy) == country)
          .firstOrNull;
      nestedGroup = autoGroupProxy == null
          ? null
          : candidates.groups
                .where((group) => group.name == autoGroupProxy.name)
                .firstOrNull;
      targets = (nestedGroup?.all ?? candidates.selectableAllNodes)
          .where((proxy) =>
              _isSpeedTestable(proxy) && _countryOf(proxy) == country)
          .toList();
    } else {
      targets = candidates.selectableAllNodes
          .where(_isSpeedTestable)
          .toList();
    }

    if (targets.isEmpty) {
      if (!quiet) {
        _showNotice(context, isPaid ? '$country 暂无可优选节点' : '当前没有可优选节点');
      }
      return;
    }
    await _chooseRegion(
      candidates.group,
      targets,
      nestedGroup: nestedGroup,
      groupForNode: nestedGroup == null ? candidates.viaGroup : null,
      currentNodeName: candidates.currentLeaf,
      force: force,
      quiet: quiet,
    );
  }

  Future<void> _checkCurrentNodeHealth(
    _ShanhaiNodeCandidates candidates,
    bool isPaid,
  ) async {
    if (!isPaid || !_autoEnabled || _testingSpeed) return;
    final currentName = candidates.currentLeaf;
    if (currentName.isEmpty) {
      await _autoTick?.call(true, true);
      return;
    }
    final current = candidates.selectableAllNodes
        .where((proxy) => proxy.name == currentName)
        .firstOrNull;
    if (current == null) {
      await _autoTick?.call(true, true);
      return;
    }
    setState(() => _testingSpeed = true);
    try {
      await ref.read(proxiesActionProvider.notifier).delayTest(
            [current],
            candidates.group.testUrl,
          );
    } catch (_) {
      // A failed probe is handled by the forced fallback below.
    } finally {
      if (mounted) setState(() => _testingSpeed = false);
    }
    if (!mounted) return;
    final realName =
        ref.read(realSelectedProxyStateProvider(current.name)).proxyName;
    final probe = ref.read(shanhaiProbeProvider)[realName];
    if (probe?.available != true || (probe?.entryDelayMs ?? 0) <= 0) {
      await _autoTick?.call(true, true);
    }
  }

  Future<void> _runSpeedTest(List<Proxy> nodes, String testUrl) async {
    if (_testingSpeed) return;
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      _showNotice(context, '请先启动核心，再测速节点');
      return;
    }
    if (nodes.isEmpty) {
      _showNotice(context, '当前没有可测速节点');
      return;
    }
    setState(() => _testingSpeed = true);
    try {
      await ref.read(proxiesActionProvider.notifier).delayTest(nodes, testUrl);
      if (mounted) _showNotice(context, '测速完成，节点可用性和入口 TCP 延迟已更新');
    } catch (error) {
      if (mounted) _showNotice(context, '测速失败：${error.toString()}');
    } finally {
      if (mounted) setState(() => _testingSpeed = false);
    }
  }

  Widget _toolbar(Profile? profile, {VoidCallback? onRetest, bool testing = false}) {
    final canRefresh = profile?.url.trim().isNotEmpty ?? false;
    return SizedBox(
      width: 276,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            children: [
              if (onRetest != null)
                Expanded(
                  child: FilledButton.icon(
                    style: const ButtonStyle(
                      minimumSize: MaterialStatePropertyAll(Size(0, 44)),
                      padding: MaterialStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
                    ),
                    onPressed: testing ? null : onRetest,
                    icon: testing
                        ? const SizedBox.square(
                            dimension: 16,
                            child: ActivityIndicator(size: 16),
                          )
                        : const GlyphIcon(AppGlyphs.speed, size: 18),
                    label: Text(testing ? '测速中…' : '测速',
                        style: _t(context, 14, _green, true)),
                  ),
                ),
              if (onRetest != null) const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  style: const ButtonStyle(
                      minimumSize: MaterialStatePropertyAll(Size(0, 44)),
                      padding: MaterialStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
                    ),
                  onPressed: canRefresh && !_refreshingSubscription
                      ? () => unawaited(_refreshSubscription())
                      : null,
                  icon: _refreshingSubscription
                      ? const SizedBox.square(
                          dimension: 16,
                          child: ActivityIndicator(size: 16),
                        )
                      : const GlyphIcon(AppGlyphs.refresh, size: 18),
                  label: Text('刷新订阅',
                      style: _t(context, 14, _green, true)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          SizedBox(
            width: 276,
            child: Text(
              '每日更新最快节点；测速失败或超时可刷新订阅',
              textAlign: TextAlign.right,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: _t(context, 10, _sub),
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchProfiles(List<Profile> profiles) {
    if (profiles.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Text('其他已导入订阅', style: _t(context, 15, _green, true)),
        const SizedBox(height: 8),
        for (final profile in profiles)
          _box(
            Row(
              children: [
                Expanded(
                  child: Text(profile.realLabel, style: _t(context, 15, _ink)),
                ),
                TextButton(
                  onPressed: () => unawaited(
                    _confirmAndSwitchProfile(context, ref, profile),
                  ),
                  child: const Text('切换并应用'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<bool> _chooseRegion(
    Group group,
    List<Proxy> candidates, {
    Group? nestedGroup,
    Group? Function(String name)? groupForNode,
    String? currentNodeName,
    bool force = true,
    bool quiet = false,
  }) async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      if (!quiet) _showNotice(context, '请先启动核心，再测速或切换节点');
      return false;
    }
    final action = ref.read(proxiesActionProvider.notifier);
    final testable = candidates.where(_isSpeedTestable).toList();
    if (testable.isEmpty) {
      if (!quiet) _showNotice(context, '当前地区没有可测速节点');
      return false;
    }
    if (_testingSpeed) return false;
    setState(() => _testingSpeed = true);
    try {
      await action.delayTest(testable, nestedGroup?.testUrl ?? group.testUrl);
      if (!mounted) return false;
      ShanhaiProbeResult? probeOf(Proxy proxy) {
        final realName = ref
            .read(realSelectedProxyStateProvider(proxy.name))
            .proxyName;
        return ref.read(shanhaiProbeProvider)[realName];
      }

      final ranked = testable
          .where((proxy) {
            final probe = probeOf(proxy);
            return probe?.available == true && (probe?.entryDelayMs ?? 0) > 0;
          })
          .toList()
        ..sort(
          (a, b) => _probeRank(probeOf(a)).compareTo(_probeRank(probeOf(b))),
        );
      if (ranked.isEmpty) {
        if (!quiet) _showNotice(context, '没有代理可用且入口延迟可测的节点');
        return false;
      }

      final best = ranked.first;
      final bestDelay = probeOf(best)?.entryDelayMs ?? 0;
      final current = currentNodeName == null
          ? null
          : testable.where((proxy) => proxy.name == currentNodeName).firstOrNull;
      final currentProbe = current == null ? null : probeOf(current);
      final currentDelay = currentProbe?.entryDelayMs;
      final shouldSwitch = force ||
          current == null ||
          currentProbe?.available != true ||
          currentDelay == null ||
          currentDelay <= 0 ||
          currentDelay - bestDelay >= 100;
      if (!shouldSwitch) {
        if (!quiet) {
          _showNotice(
            context,
            '当前节点已足够快（当前 $currentDelay ms，最快 $bestDelay ms），无需切换',
          );
        }
        return false;
      }
      if (best.name == currentNodeName) return true;

      if (nestedGroup != null) {
        final rootSelection =
            ref.read(selectedProxyNameProvider(group.name)) ?? '';
        if (rootSelection != nestedGroup.name) {
          await action.changeProxy(
            groupName: group.name,
            proxyName: nestedGroup.name,
          );
        }
        await action.changeProxy(
          groupName: nestedGroup.name,
          proxyName: best.name,
        );
      } else {
        final nodeGroup = groupForNode?.call(best.name);
        if (nodeGroup == null) {
          await action.changeProxy(
            groupName: group.name,
            proxyName: best.name,
          );
        } else {
          await action.changeProxy(
            groupName: nodeGroup.name,
            proxyName: best.name,
          );
          await action.changeProxy(
            groupName: group.name,
            proxyName: nodeGroup.name,
          );
        }
      }
      if (!quiet) _showNotice(context, '已切换最快节点：${best.name}（${bestDelay} ms）');
      return true;
    } catch (error) {
      if (!quiet) _showNotice(context, '测速或切换失败：${error.toString()}');
      return false;
    } finally {
      if (mounted) setState(() => _testingSpeed = false);
    }
  }

  Widget _emptyNodePage(
    BuildContext context,
    Profile? profile,
    List<Profile> otherSubscriptions,
  ) => _page(context, [
    Text('选节点', style: _t(context, 22, _ink, true)),
    Text(
      profile == null ? '还没有节点，请先导入订阅。' : '当前配置没有可显示节点。可刷新当前订阅，或切换到其他已导入订阅。',
      style: _t(context, 15, _sub),
    ),
    _switchProfiles(otherSubscriptions),
  ], headerActions: _toolbar(profile));

  _ShanhaiNodeCandidates _collectNodeCandidates(
    List<Group> groups,
    Group group,
    String now,
    bool isPaid,
  ) {
    final autoNames = {
      for (final candidate in groups)
        if (candidate.type == GroupType.URLTest) candidate.name,
    };
    final autoGroups = group.all.where((proxy) {
      if (!autoNames.contains(proxy.name)) return false;
      final candidates = groups.getGroup(proxy.name)?.all;
      return candidates?.any(
            (candidate) =>
                _isSpeedTestable(candidate) &&
                (isPaid || !_isHomeProxy(candidate)),
          ) ??
          false;
    }).toList();
    final groupNames = {for (final candidate in groups) candidate.name};
    final allByName = <String, Proxy>{};
    for (final candidateGroup in [group, ...groups]) {
      for (final proxy in candidateGroup.all) {
        if (!groupNames.contains(proxy.name) && _isSpeedTestable(proxy)) {
          allByName.putIfAbsent(proxy.name, () => proxy);
        }
      }
    }
    final allNodes = allByName.values.toList()..sort(_compareNodesByRegion);
    final currentLeaf = groupNames.contains(now)
        ? ref.watch(selectedProxyNameProvider(now)) ?? ''
        : now;
    Group? viaGroup(String name) => groups
        .where(
          (candidateGroup) =>
              candidateGroup.type == GroupType.Selector &&
              candidateGroup.hidden != true &&
              group.all.any((proxy) => proxy.name == candidateGroup.name) &&
              candidateGroup.all.any((proxy) => proxy.name == name),
        )
        .firstOrNull;
    final accessibleNodes = allNodes
        .where(
          (proxy) =>
              group.all.any((member) => member.name == proxy.name) ||
              viaGroup(proxy.name) != null,
        )
        .toList();
    final selectableAllNodes = accessibleNodes
        .where((proxy) => isPaid || !_isHomeProxy(proxy))
        .toList();
    final availableRegions = _regions.where((region) {
      final matcher = RegExp(region.$3, caseSensitive: false);
      return accessibleNodes.any((proxy) => matcher.hasMatch(proxy.name)) ||
          autoGroups.any((proxy) => matcher.hasMatch(proxy.name)) ||
          region.$2 == '新加坡';
    }).toList();
    return _ShanhaiNodeCandidates(
      groups: groups,
      group: group,
      now: now,
      autoGroups: autoGroups,
      allNodes: allNodes,
      accessibleNodes: accessibleNodes,
      selectableAllNodes: selectableAllNodes,
      availableRegions: availableRegions,
      currentLeaf: currentLeaf,
      viaGroup: viaGroup,
    );
  }

  _ShanhaiNodeSelection _deriveNodeSelection(
    _ShanhaiNodeCandidates candidates,
    bool isPaid,
  ) {
    final availableRegions = candidates.availableRegions;
    final selectedRegion =
        availableRegions
            .where((region) => region.$2 == _autoRegion)
            .firstOrNull ??
        availableRegions
            .where(
              (region) => RegExp(
                region.$3,
                caseSensitive: false,
              ).hasMatch(candidates.currentLeaf),
            )
            .firstOrNull ??
        availableRegions.firstOrNull;
    final allMatchedRegionNodes = selectedRegion == null
        ? <Proxy>[]
        : candidates.selectableAllNodes
              .where(
                (proxy) => RegExp(
                  selectedRegion.$3,
                  caseSensitive: false,
                ).hasMatch(proxy.name),
              )
              .toList();
    final regionNodes = allMatchedRegionNodes.where(_isSpeedTestable).toList();
    final auto = selectedRegion == null
        ? null
        : candidates.autoGroups
              .where(
                (proxy) => RegExp(
                  selectedRegion.$3,
                  caseSensitive: false,
                ).hasMatch(proxy.name),
              )
              .firstOrNull;
    ShanhaiProbeResult? probeOf(Proxy proxy) {
      final realName = ref
          .watch(realSelectedProxyStateProvider(proxy.name))
          .proxyName;
      return ref.watch(shanhaiProbeProvider.select((state) => state[realName]));
    }

    final coreReady = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final autoSelected = _autoPickedRegion == selectedRegion?.$2;
    final hasLockedHomeNodes =
        !isPaid &&
        selectedRegion != null &&
        candidates.accessibleNodes.any(
          (proxy) =>
              RegExp(
                selectedRegion.$3,
                caseSensitive: false,
              ).hasMatch(proxy.name) &&
              _isHomeProxy(proxy),
        );
    final autoHint = !coreReady
        ? '请先启动核心，再测速或切换节点'
        : auto != null
        ? '代理访问仅判断可用，再按入口 TCP 延迟选最快节点；不会后台持续重排'
        : regionNodes.isNotEmpty
        ? '代理访问仅判断可用；入口延迟只计 TCP 建连时间'
        : hasLockedHomeNodes
        ? '该地区匹配的是付费住宅节点，当前套餐不可选择'
        : '当前配置没有该地区可测速节点，请检查订阅节点';
    final speedTestNodes = candidates.selectableAllNodes
        .where(_isSpeedTestable)
        .toList();
    final canRetest = coreReady && speedTestNodes.isNotEmpty;
    if (!_autoTestedOnOpen &&
        coreReady &&
        speedTestNodes.any((proxy) => probeOf(proxy) == null)) {
      _autoTestedOnOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          ref
              .read(proxiesActionProvider.notifier)
              .delayTest(speedTestNodes, candidates.group.testUrl),
        );
      });
    }
    return _ShanhaiNodeSelection(
      selectedRegion: selectedRegion,
      regionNodes: regionNodes,
      auto: auto,
      probeOf: probeOf,
      coreReady: coreReady,
      autoSelected: autoSelected,
      autoHint: autoHint,
      speedTestNodes: speedTestNodes,
      canRetest: canRetest,
    );
  }

  List<Widget> _buildRegionCards(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) {
    final cards = <Widget>[];
    for (final region in _regions) {
      final card = _buildRegionCard(region, candidates, selection, isPaid);
      if (card != null) cards.add(card);
    }
    return cards;
  }

  Widget? _buildRegionCard(
    (String, String, String) region,
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) {
    final (flag, label, pattern) = region;
    final matcher = RegExp(pattern, caseSensitive: false);
    final list = candidates.selectableAllNodes
        .where((proxy) => matcher.hasMatch(proxy.name))
        .toList();
    final autoGroup = candidates.autoGroups
        .where((proxy) => matcher.hasMatch(proxy.name))
        .firstOrNull;
    final options = autoGroup == null
        ? list.where(_isSpeedTestable).toList()
        : (candidates.groups.getGroup(autoGroup.name)?.all ?? const <Proxy>[])
              .where(
                (proxy) =>
                    _isSpeedTestable(proxy) &&
                    (isPaid || !_isHomeProxy(proxy)) &&
                    matcher.hasMatch(proxy.name),
              )
              .toList();
    final hasChoices = options.isNotEmpty;
    if (!hasChoices && label != '新加坡') return null;
    options.sort(
      (a, b) => _probeRank(
        selection.probeOf(a),
      ).compareTo(_probeRank(selection.probeOf(b))),
    );
    final current =
        list.any((proxy) => proxy.name == candidates.currentLeaf) ||
        autoGroup?.name == candidates.now;
    final bestProbe = options
        .map(selection.probeOf)
        .where(
          (probe) => probe?.available == true && (probe?.entryDelayMs ?? 0) > 0,
        )
        .firstOrNull;
    final failedProbe = options
        .map(selection.probeOf)
        .where((probe) => probe?.available == false)
        .firstOrNull;
    final allProbed =
        options.isNotEmpty &&
        options.every((proxy) => selection.probeOf(proxy) != null);
    final statusText = !hasChoices
        ? '无可用节点'
        : bestProbe != null
        ? _probeLabel(bestProbe)
        : allProbed
        ? _probeLabel(failedProbe)
        : '未测速';
    return _box(
      Row(
        children: [
          Text(flag, style: _t(context, 28)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: _t(context, 17, _ink, true)),
                Text(
                  !hasChoices
                      ? '当前配置暂无匹配节点'
                      : current
                      ? '当前使用'
                      : '测速后按入口延迟优选',
                  style: _t(context, 12, _sub),
                ),
              ],
            ),
          ),
          Text(
            statusText,
            style: _t(context, 13, _probeColor(bestProbe ?? failedProbe), true),
          ),
        ],
      ),
      active: current,
      onTap: hasChoices && selection.coreReady
          ? () => _chooseRegion(
              candidates.group,
              options,
              nestedGroup: autoGroup == null
                  ? null
                  : candidates.groups.getGroup(autoGroup.name),
              groupForNode: autoGroup == null ? candidates.viaGroup : null,
            )
          : null,
    );
  }

  Widget _buildAutoControl(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) {
    final hint = isPaid
        ? '仅测试所选地区；每10分钟复测，快100ms以上才切换，当前节点失效时自动切换'
        : '在全部可用节点中测速并切换最快节点；每10分钟自动复测';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _switch(
          context,
          isPaid ? '每10分钟自动优选' : '自动优选最快节点',
          hint,
          _autoEnabled,
          _testingSpeed
              ? null
              : (value) {
                  _setAutoEnabled(value, paidMode: isPaid);
                  if (value) {
                    unawaited(
                      _runAutoSelection(
                        candidates,
                        selection,
                        isPaid,
                        force: true,
                      ),
                    );
                  }
                },
        ),
        if (isPaid) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _testingSpeed
                ? null
                : () {
                    if (!_autoEnabled) {
                      _setAutoEnabled(true, paidMode: true);
                    }
                    unawaited(
                      _runAutoSelection(
                        candidates,
                        selection,
                        true,
                        force: true,
                      ),
                    );
                  },
            icon: const GlyphIcon(AppGlyphs.speed),
            label: const Text('立即测速并启用自动优选'),
          ),
        ],
      ],
    );
  }

  Widget _buildRegionPicker(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) {
    final choices = <(String, String)>[];
    if (isPaid) {
      for (final region in candidates.availableRegions) {
        if (candidates.selectableAllNodes.any(
          (proxy) => _countryOf(proxy) == region.$2,
        )) {
          choices.add((region.$1, region.$2));
        }
      }
      if (candidates.selectableAllNodes.any(
        (proxy) => _countryOf(proxy) == '韩国',
      )) {
        choices.add(('🇰🇷', '韩国'));
      }
      if (candidates.selectableAllNodes.any(
        (proxy) => _countryOf(proxy) == '日本家宽',
      )) {
        choices.add(('🇯🇵', '日本家宽'));
      }
      if (candidates.selectableAllNodes.any(
        (proxy) => _countryOf(proxy) == '韩国家宽',
      )) {
        choices.add(('🇰🇷', '韩国家宽'));
      }
    }
    final selected = _autoRegion ?? selection.selectedRegion?.$2;
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isPaid) ...[
            Text('优选地区', style: _t(context, 15, _ink, true)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final choice in choices)
                  Chip(
                    label: '${choice.$1} ${choice.$2}',
                    selected: selected == choice.$2,
                    onPressed: () {
                      setState(() => _autoRegion = choice.$2);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _autoTick?.call(true, false);
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          _buildAutoControl(candidates, selection, isPaid),
        ],
      ),
    );
  }

  List<Widget> _buildAllNodeWidgets(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) {
    if (candidates.allNodes.isEmpty) return const [];
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
          '全部节点（${candidates.allNodes.length}）',
          style: _t(context, 17, _ink, true),
        ),
      ),
      const SizedBox(height: 8),
      for (final proxy in candidates.allNodes)
        _buildNodeRow(proxy, candidates, selection, isPaid),
    ];
  }

  Widget _buildNodeRow(
    Proxy proxy,
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    bool isPaid,
  ) => Builder(
    builder: (context) {
      final probe = selection.probeOf(proxy);
      final region = _nodeRegions
          .where(
            (entry) =>
                RegExp(entry.$3, caseSensitive: false).hasMatch(proxy.name),
          )
          .firstOrNull;
      final locked = !isPaid && _isHomeProxy(proxy);
      final direct = candidates.group.all.any(
        (member) => member.name == proxy.name,
      );
      final via = direct ? null : candidates.viaGroup(proxy.name);
      final unreachable = !direct && via == null;
      final current = proxy.name == candidates.currentLeaf;
      return Opacity(
        opacity: locked ? 0.48 : 1,
        child: _box(
          Row(
            children: [
              Text(region?.$1 ?? '🌐', style: _t(context, 30)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _nodeDisplayName(proxy.name, region?.$1),
                      style: _t(context, 17, _ink, true),
                    ),
                    Text(
                      locked
                          ? '付费版专享 · 暂不可选'
                          : current
                          ? '当前使用'
                          : unreachable
                          ? '由其他策略组管理'
                          : '点一下切换',
                      style: _t(context, 12, _sub),
                    ),
                  ],
                ),
              ),
              Text(
                _probeLabel(probe),
                style: _t(context, 13, _probeColor(probe), true),
              ),
              if (locked)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: GlyphIcon(AppGlyphs.lock, color: _sub, size: 18),
                )
              else if (current)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: GlyphIcon(
                    AppGlyphs.checkCircle,
                    color: _green,
                    size: 20,
                  ),
                ),
            ],
          ),
          active: current,
          onTap: locked || unreachable
              ? null
              : () async {
                  if (via == null) {
                    ref
                        .read(proxiesActionProvider.notifier)
                        .changeProxyDebounce(candidates.group.name, proxy.name);
                    return;
                  }
                  final action = ref.read(proxiesActionProvider.notifier);
                  await action.changeProxy(
                    groupName: via.name,
                    proxyName: proxy.name,
                  );
                  await action.changeProxy(
                    groupName: candidates.group.name,
                    proxyName: via.name,
                  );
                },
        ),
      );
    },
  );

  List<Widget> _buildNodePageBody(
    _ShanhaiNodeCandidates candidates,
    _ShanhaiNodeSelection selection,
    List<Profile> otherSubscriptions,
    bool isPaid,
  ) => [
    Text('选节点', style: _t(context, 22, _ink, true)),
    Text(
      selection.coreReady ? '入口延迟只计 TCP 建连时间；代理访问测试仅判断可用性' : '请先启动核心，才能测试节点延迟',
      style: _t(context, 12, _sub),
    ),
    const SizedBox(height: 14),
    _buildRegionPicker(candidates, selection, isPaid),
    if (candidates.allNodes.isEmpty) _switchProfiles(otherSubscriptions),
    ..._buildAllNodeWidgets(candidates, selection, isPaid),
    if (candidates.allNodes.isEmpty)
      Text('当前配置没有可直接选择的节点', style: _t(context, 14, _sub)),
  ];

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(groupsProvider);
    final profile = ref.watch(currentProfileProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);
    final otherSubscriptions = ref
        .watch(profilesProvider)
        .where(
          (candidate) =>
              candidate.id != currentProfileId &&
              candidate.url.trim().isNotEmpty,
        )
        .toList();
    final group = _mainGroup(groups, preferredName: profile?.currentGroupName);
    final isPaid = _isPaid(profile);
    if (group == null) {
      return _emptyNodePage(context, profile, otherSubscriptions);
    }
    final now = ref.watch(selectedProxyNameProvider(group.name)) ?? '';
    final candidates = _collectNodeCandidates(groups, group, now, isPaid);
    final selection = _deriveNodeSelection(candidates, isPaid);
    _autoTick = (force, quiet) => _runAutoSelection(
          candidates,
          selection,
          isPaid,
          force: force,
          quiet: quiet,
        );
    _healthTick = () => _checkCurrentNodeHealth(candidates, isPaid);
    if (candidates.currentLeaf.isNotEmpty) {
      final currentRealName =
          ref.watch(realSelectedProxyStateProvider(candidates.currentLeaf)).proxyName;
      ref.listen<ShanhaiProbeResult?>(
        shanhaiProbeProvider.select((state) => state[currentRealName]),
        (previous, next) {
          if (isPaid && _autoEnabled && next?.available == false) {
            _autoTick?.call(true, true);
          }
        },
      );
    }
    return _page(
      context,
      _buildNodePageBody(
        candidates,
        selection,
        otherSubscriptions,
        isPaid,
      ),
      headerActions: _toolbar(
        profile,
        testing: _testingSpeed,
        onRetest: selection.canRetest
            ? () => unawaited(_runSpeedTest(
                selection.speedTestNodes,
                group.testUrl ?? 'https://www.gstatic.com/generate_204',
              ))
            : null,
      ),
    );
  }
}
