part of 'shanhai.dart';

class ShanhaiRules extends ConsumerStatefulWidget {
  const ShanhaiRules({super.key});

  @override
  ConsumerState<ShanhaiRules> createState() => _ShanhaiRulesState();
}

class _ShanhaiRulesState extends ConsumerState<ShanhaiRules> {
  static const _key = 'shanhai_sets', _customKey = 'shanhai_custom';
  List<_Set> _sets = [];
  bool _custom = true, _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (!mounted) return;
    setState(() {
      _custom = prefs.getBool(_customKey) ?? true;
      if (raw != null) {
        _sets = [
          for (final j in jsonDecode(raw) as List)
            _Set.fromJson(j as Map<String, dynamic>),
        ];
      }
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([for (final s in _sets) s.toJson()]),
    );
    await prefs.setBool(_customKey, _custom);
  }

  String? _target(String region) {
    final normalized = _normalizeRuleRegion(region);
    if (normalized == '直连') return 'DIRECT';
    final groups = ref.read(groupsProvider);
    final autoRegion = _autoRuleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull;
    if (autoRegion != null) {
      final re = RegExp(autoRegion.$3, caseSensitive: false);
      return groups
          .where(
            (group) =>
                group.type == GroupType.URLTest &&
                re.hasMatch(group.name) &&
                group.all.any(_isSpeedTestable),
          )
          .firstOrNull
          ?.name;
    }
    final main = _mainGroup(
      groups,
      preferredName: ref.read(currentProfileProvider)?.currentGroupName,
    );
    if (main == null) return null;
    if (normalized == '自动优选') return main.name;
    final residential = _residentialRuleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull;
    if (residential != null) {
      final re = RegExp(residential.$3, caseSensitive: false);
      return main.all
          .where((proxy) => re.hasMatch(proxy.name) && _isHomeProxy(proxy))
          .firstOrNull
          ?.name;
    }
    final pattern = _ruleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull
        ?.$3;
    if (pattern == null) return null;
    final re = RegExp(pattern, caseSensitive: false);
    return main.all.where((p) => re.hasMatch(p.name)).firstOrNull?.name;
  }

  List<String> _availableRuleChoices() => [
    for (final choice in _ruleChoices())
      if (_target(choice) != null) choice,
  ];

  List<_Set> _decodeImportedRules(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('内容无法读取，请检查是否完整。');
    }
    final List<dynamic> groups;
    if (decoded is List) {
      groups = decoded;
    } else if (decoded is Map<String, dynamic> && decoded['groups'] is List) {
      groups = decoded['groups'] as List<dynamic>;
    } else if (decoded is Map<String, dynamic> &&
        (decoded.containsKey('name') || decoded.containsKey('n'))) {
      groups = [decoded];
    } else {
      throw const FormatException('内容中没有找到分组，请检查后重试。');
    }
    if (groups.isEmpty) throw const FormatException('请至少添加一个分组。');

    final imported = <_Set>[];
    final allowedRegions = _ruleChoices().toSet();
    for (var i = 0; i < groups.length; i++) {
      final item = groups[i];
      if (item is! Map<String, dynamic>) {
        throw FormatException('第 ${i + 1} 组内容无法读取，请检查后重试。');
      }
      final rawName = item['name'] ?? item['n'];
      final rawDomains = item['domains'] ?? item['d'];
      final rawRegion = item['region'] ?? item['r'];
      if (rawName is! String || rawName.trim().isEmpty) {
        throw FormatException('第 ${i + 1} 组缺少分组名称。');
      }
      if (rawDomains is! List || rawDomains.any((value) => value is! String)) {
        throw FormatException('第 ${i + 1} 组的域名内容无法读取。');
      }
      if (rawRegion is! String || rawRegion.trim().isEmpty) {
        throw FormatException('第 ${i + 1} 组缺少出口选择。');
      }
      final parsed = _parseDomains(rawDomains.cast<String>().join('\n'));
      if (parsed.invalid.isNotEmpty) {
        throw FormatException(
          '第 ${i + 1} 组含无法识别的域名：${parsed.invalid.join('、')}',
        );
      }
      if (parsed.domains.isEmpty) {
        throw FormatException('第 ${i + 1} 组至少需要一个域名或网址。');
      }
      final regionText = rawRegion.trim();
      final region = _normalizeRuleRegion(
        regionText.toUpperCase() == 'DIRECT' ? '直连' : regionText,
      );
      if (!allowedRegions.contains(region)) {
        throw FormatException('第 ${i + 1} 组的出口“$regionText”暂不可用，请选择直连或可用地区。');
      }
      imported.add(_Set(rawName.trim(), parsed.domains, region));
    }
    return imported;
  }

  /// If the current config lacks a destination, preserve that set's existing
  /// rules rather than deleting them before discovering that nothing can replace them.
  void _apply(_Set set) {
    final target = _custom ? _target(set.region) : null;
    if (_custom && target == null) return;
    final rules = ref.read(globalRulesProvider.notifier);
    if (set.ids.isNotEmpty) rules.delAll([...set.ids]);
    set.ids = [];
    if (target == null) return;
    for (final domain in set.domains) {
      final id = snowflake.id;
      set.ids.add(id);
      rules.put(
        Rule(
          id: id,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: domain,
          ruleTarget: target,
        ),
      );
    }
  }

  Future<void> _importCustomRules() async {
    final content = TextEditingController();
    try {
      final imported = await _showImportDialog(content);
      if (imported == null || !mounted) return;
      setState(() {
        _sets.addAll(imported);
        for (final set in imported) {
          _apply(set);
        }
      });
      await _save();
    } finally {
      content.dispose();
    }
  }

  Widget _importFileActions(
    TextEditingController content,
    String sample,
    StateSetter setLocal,
    void Function(String?, String) update,
  ) => Row(
    children: [
      TextButton.icon(
        onPressed: () async {
          try {
            final file = await picker.pickerFile();
            if (file == null) return;
            if (!file.name.toLowerCase().endsWith('.json')) {
              update(null, '所选文件格式不支持，请选择有效的规则文件。');
              return;
            }
            final text = utf8.decode(await file.readBytes());
            update(text, '');
          } catch (_) {
            update(null, '文件无法读取，请检查文件后重试。');
          }
        },
        icon: const GlyphIcon(AppGlyphs.importFile),
        label: const Text('选择文件'),
      ),
      TextButton.icon(
        onPressed: () => update(sample, ''),
        icon: const GlyphIcon(AppGlyphs.sparkle),
        label: const Text('填入示例'),
      ),
    ],
  );

  Widget _importPreview(BuildContext context, List<_Set>? preview) =>
      preview == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: ShapeDecoration(
              color: _green.withValues(alpha: 0.08),
              shape: RoundedSuperellipseBorder(),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '预览：${preview.length} 个分组',
                  style: _t(context, 13, _ink, true),
                ),
                for (final set in preview) ...[
                  const SizedBox(height: 8),
                  Text(set.name, style: _t(context, 13, _ink, true)),
                  Text(
                    '域名：${set.domains.join('、')}',
                    style: _t(context, 12, _sub),
                  ),
                  Text('出口：${set.region}', style: _t(context, 12, _sub)),
                ],
              ],
            ),
          ),
        );

  Future<List<_Set>?> _showImportDialog(TextEditingController content) async {
    const sample =
        '{"groups":[{"name":"AI","domains":["openai.com","chatgpt.com"],"region":"美国"}]}';
    ModalRoute<List<_Set>>? dialogRoute;
    final imported = await showDialog<List<_Set>>(
      context: context,
      builder: (context) {
        dialogRoute = ModalRoute.of<List<_Set>>(context);
        var error = '';
        List<_Set>? preview;
        return _material(
          StatefulBuilder(
            builder: (context, setLocal) => AlertDialog(
              title: '高级导入',
              child: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('粘贴已有的分组内容。先预览名称、域名和出口，确认无误后再导入。'),
                      const SizedBox(height: 8),
                      Text(
                        '示例：AI 分组包含 openai.com 和 chatgpt.com，并使用美国出口。',
                        style: _t(context, 12, _sub),
                      ),
                      const SizedBox(height: 4),
                      _importFileActions(
                        content,
                        sample,
                        setLocal,
                        (text, message) => setLocal(() {
                          if (text != null) content.text = text;
                          preview = null;
                          error = message;
                        }),
                      ),
                      TextField(
                        controller: content,
                        minLines: 5,
                        maxLines: 9,
                        decoration: const InputDecoration(
                          hintText: '在这里粘贴需要导入的内容',
                        ),
                        onChanged: (_) => setLocal(() {
                          error = '';
                          preview = null;
                        }),
                      ),
                      if (error.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(error, style: _t(context, 12, _error)),
                      ],
                      _importPreview(context, preview),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () {
                    if (content.text.trim().isEmpty) {
                      setLocal(() {
                        error = '请先粘贴需要导入的内容。';
                        preview = null;
                      });
                      return;
                    }
                    try {
                      final decoded = _decodeImportedRules(content.text);
                      setLocal(() {
                        preview = decoded;
                        error = '';
                      });
                    } on FormatException catch (e) {
                      setLocal(() {
                        preview = null;
                        error = e.message.toString();
                      });
                    } catch (_) {
                      setLocal(() {
                        preview = null;
                        error = '内容无法检查，请确认复制完整后再试。';
                      });
                    }
                  },
                  child: const Text('预览内容'),
                ),
                FilledButton(
                  onPressed: preview == null
                      ? null
                      : () => Navigator.pop(context, List<_Set>.of(preview!)),
                  child: const Text('确认导入'),
                ),
              ],
            ),
          ),
        );
      },
    );
    await dialogRoute?.completed;
    return imported;
  }

  Future<void> _edit([_Set? old]) async {
    final name = TextEditingController(text: old?.name);
    final sites = TextEditingController(text: old?.domains.join('\n'));
    final choices = _availableRuleChoices();
    var region = _normalizeRuleRegion(old?.region ?? '直连');
    var error = '';
    try {
      ModalRoute<bool>? dialogRoute;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) {
          dialogRoute = ModalRoute.of<bool>(context);
          return _material(
            StatefulBuilder(
              builder: (context, setLocal) => AlertDialog(
                title: old == null ? '新建分组' : '修改分组',
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(hintText: '分组名称'),
                        onChanged: (_) => setLocal(() => error = ''),
                      ),
                      TextField(
                        controller: sites,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          hintText: '例如：openai.com（每行一个，可留空）',
                        ),
                        onChanged: (_) => setLocal(() => error = ''),
                      ),
                      if (error.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(error, style: _t(context, 12, _error)),
                        ),
                      if (old != null && !choices.contains(region))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '已保存目标“$region”当前不可选；未选择新目标时会保留。',
                            style: _t(context, 12, _amber),
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text('选择出口', style: _t(context, 12, _sub)),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final choice in choices)
                            Chip(
                              label: choice,
                              selected: region == choice,
                              onPressed: () => setLocal(() => region = choice),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: () {
                      if (name.text.trim().isEmpty) {
                        setLocal(() => error = '请填写分组名称');
                        return;
                      }
                      final parsed = _parseDomains(sites.text);
                      if (parsed.invalid.isNotEmpty) {
                        setLocal(
                          () => error = '无法识别域名：${parsed.invalid.join('、')}',
                        );
                        return;
                      }
                      Navigator.pop(context, true);
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          );
        },
      );
      await dialogRoute?.completed;
      if (ok != true || !mounted) return;
      final parsed = _parseDomains(sites.text);
      if (name.text.trim().isEmpty || parsed.invalid.isNotEmpty) return;
      setState(() {
        final set = old ?? _Set('', [], region);
        if (old == null) _sets.add(set);
        set
          ..name = name.text.trim()
          ..domains = parsed.domains
          ..region = region;
        _apply(set);
      });
      await _save();
    } finally {
      name.dispose();
      sites.dispose();
    }
  }

  void _addAi() {
    setState(() {
      final set = _Set('🤖 AI 组', [
        'openai.com',
        'chatgpt.com',
        'claude.ai',
        'anthropic.com',
        'gemini.google.com',
      ], '美国');
      _sets.add(set);
      _apply(set);
    });
    _save();
  }

  Widget _settingsSection(
    BuildContext context,
    Mode mode,
    bool lan,
    bool paid,
  ) => _box(
    Column(
      children: [
        _switch(
          context,
          '规则模式',
          '国内网站直连，国外网站走节点',
          mode == Mode.rule,
          (v) => ref
              .read(setupActionProvider.notifier)
              .changeMode(v ? Mode.rule : Mode.global),
        ),
        _switch(
          context,
          '自定义规则',
          paid ? '使用下面的分组和网站' : '付费版功能预览 · 免费版不可操作',
          _custom,
          paid
              ? (v) {
                  if (!_loaded) return;
                  setState(() {
                    _custom = v;
                    _sets.forEach(_apply);
                  });
                  _save();
                }
              : null,
        ),
        _switch(
          context,
          '局域网直连',
          '打印机、路由器等不走节点（重新连接后生效）',
          lan,
          (v) => ref
              .read(networkSettingProvider.notifier)
              .update((s) => s.copyWith(bypassPrivateRoute: v)),
        ),
      ],
    ),
  );

  Widget _emptyRulePreview(BuildContext context, List<String> ruleChoices) =>
      Opacity(
        opacity: 0.48,
        child: _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('按网站分组选择出口地区', style: _t(context, 16, _ink, true)),
              const SizedBox(height: 4),
              Text('免费版可查看功能；分组和出口选项不可操作', style: _t(context, 12, _sub)),
              Wrap(
                spacing: 8,
                children: [for (final r in ruleChoices) Chip(label: r)],
              ),
            ],
          ),
        ),
      );

  Widget _ruleSetCard(
    BuildContext context,
    bool paid,
    List<String> ruleChoices,
    _Set set,
  ) => Opacity(
    opacity: paid ? 1 : 0.48,
    child: _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(set.name, style: _t(context, 16, _ink, true)),
              ),
              if (!paid)
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: GlyphIcon(AppGlyphs.lock, color: _sub, size: 16),
                ),
              TextButton(
                onPressed: paid ? () => _edit(set) : null,
                child: const Text('修改'),
              ),
              TextButton(
                onPressed: paid
                    ? () {
                        if (set.ids.isNotEmpty) {
                          ref.read(globalRulesProvider.notifier).delAll([
                            ...set.ids,
                          ]);
                        }
                        setState(() => _sets.remove(set));
                        _save();
                      }
                    : null,
                child: const Text('删除'),
              ),
            ],
          ),
          Text(
            set.domains.isEmpty ? '尚未添加域名' : set.domains.join('、'),
            style: _t(context, 12, _sub),
          ),
          if (set.domains.isNotEmpty && _target(set.region) == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '当前配置没有“${set.region}”目标，已保存规则会保留。',
                style: _t(context, 12, _amber),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              for (final r in ruleChoices)
                Chip(
                  label: r,
                  selected: _normalizeRuleRegion(set.region) == r,
                  onPressed: paid
                      ? () {
                          setState(() {
                            set.region = r;
                            _apply(set);
                          });
                          _save();
                        }
                      : null,
                ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _advancedRulesSection(BuildContext context, bool paid) =>
      _AdvancedRulesSection(
        title: '高级操作',
        titleStyle: _t(context, 14, _sub, true),
        children: [
          if (!_sets.any((s) => s.name.contains('AI')))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: paid ? _addAi : null,
                child: const Text('添加 AI 分组预设'),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: paid ? _importCustomRules : null,
              icon: const GlyphIcon(AppGlyphs.importFile),
              label: const Text('导入规则'),
            ),
          ),
        ],
      );

  List<Widget> _loadedSections(
    BuildContext context,
    bool paid,
    List<String> ruleChoices,
  ) => [
    Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '常用分组 · 出口 IP 分流',
              style: _t(context, 15, _green, true),
            ),
          ),
          Text(paid ? '付费功能' : '付费功能预览', style: _t(context, 12, _sub)),
          if (!paid) ...[
            const SizedBox(width: 6),
            const GlyphIcon(AppGlyphs.lock, color: _sub, size: 16),
          ],
        ],
      ),
    ),
    if (!paid && _sets.isEmpty) _emptyRulePreview(context, ruleChoices),
    SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: paid ? () => _edit() : null,
        icon: const GlyphIcon(AppGlyphs.add, fill: 1),
        label: const Text('新建分组'),
      ),
    ),
    Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Text('按名称、域名和出口设置；每行填写一个域名。', style: _t(context, 12, _sub)),
    ),
    for (final set in _sets) _ruleSetCard(context, paid, ruleChoices, set),
    _advancedRulesSection(context, paid),
  ];

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final lan = ref.watch(
      networkSettingProvider.select((s) => s.bypassPrivateRoute),
    );
    ref.watch(groupsProvider);
    ref.watch(globalRulesProvider);
    final profile = ref.watch(currentProfileProvider);
    final paid = _isPaid(profile);
    final ruleChoices = _availableRuleChoices();
    return _page(context, [
      _title(context, '分流规则', '一般不用改；有特殊网站再填'),
      _settingsSection(context, mode, lan, paid),
      if (_loaded) ..._loadedSections(context, paid, ruleChoices),
    ]);
  }
}

/// Placeholder until a server reports the plan: 云际 subscriptions count as paid.

class _AdvancedRulesSection extends StatefulWidget {
  const _AdvancedRulesSection({
    required this.title,
    required this.titleStyle,
    required this.children,
  });
  final String title;
  final TextStyle titleStyle;
  final List<Widget> children;
  @override
  State<_AdvancedRulesSection> createState() => _AdvancedRulesSectionState();
}

class _AdvancedRulesSectionState extends State<_AdvancedRulesSection> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(child: Text(widget.title, style: widget.titleStyle)),
              GlyphIcon(
                _expanded ? AppGlyphs.chevronDown : AppGlyphs.chevronForward,
                color: _sub,
                size: 18,
              ),
            ],
          ),
        ),
      ),
      if (_expanded) ...widget.children,
    ],
  );
}
