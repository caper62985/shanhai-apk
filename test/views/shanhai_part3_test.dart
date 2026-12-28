import 'package:flutter_test/flutter_test.dart';
import 'shanhai_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: '山海',
      packageName: 'ci.xyz.shanhai.app',
      version: 'test',
      buildNumber: '1',
    );
  });
  testWidgets('shows proxy availability separately from entry TCP delay', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    final profile = paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'SG-01'},
    );
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [
          Proxy(name: 'SG-01', type: 'ss'),
        ], testUrl: testUrl),
      ]),
    ]);
    setProbe(container, 'SG-01', entryDelayMs: 27, available: false);

    await pump(tester, container, const ShanhaiNodes());

    expect(find.textContaining('测速失败 · 入口 27 ms'), findsNWidgets(2));
    expect(find.text('未测速'), findsNothing);
  });
  testWidgets('regional quick-pick explains when Core is not connected', (
    tester,
  ) async {
    final profile = paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'SG-01'},
    );
    final proxiesAction = RecordingProxiesAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [Proxy(name: 'SG-01', type: 'ss')]),
      ]),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);

    await pump(tester, container, const ShanhaiNodes());
    expect(find.text('请先启动核心，才能测试节点延迟'), findsOneWidget);
    expect(find.text('请先启动核心，再测速或切换节点'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '测速并选最快'))
          .onPressed,
      isNull,
    );
    final singapore = find.text('新加坡');
    final card = tester.widget<InkWell>(
      find.ancestor(of: singapore, matching: find.byType(InkWell)).first,
    );
    expect(card.onTap, isNull);
    expect(proxiesAction.tested, isEmpty);
    expect(proxiesAction.selections, isEmpty);
  });
  testWidgets('Singapore remains visible but disabled when no node matches', (
    tester,
  ) async {
    final profile = paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-01'},
    );
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [Proxy(name: 'US-01', type: 'ss')]),
      ]),
    ]);

    await pump(tester, container, const ShanhaiNodes());

    final singapore = find.text('新加坡');
    expect(singapore, findsOneWidget);
    expect(find.text('当前配置暂无匹配节点'), findsOneWidget);
    expect(find.text('无可用节点'), findsOneWidget);
    final card = tester.widget<InkWell>(
      find.ancestor(of: singapore, matching: find.byType(InkWell)).first,
    );
    expect(card.onTap, isNull);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('🇸🇬 新加坡'), findsOneWidget);
  });
  testWidgets(
    'Singapore URLTest subgroup stays selectable without direct nodes',
    (tester) async {
      const autoName = '🇸🇬 新加坡自动优选';
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'JP-01'},
      );
      final proxiesAction = RecordingProxiesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [
            Proxy(name: 'JP-01', type: 'ss'),
            Proxy(name: autoName, type: 'url-test'),
          ]),
          makeTestGroup(autoName, const [
            Proxy(name: 'SG-01', type: 'ss'),
          ], type: GroupType.URLTest),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      setProbe(container, 'SG-01', entryDelayMs: 39, available: true);
      await pump(tester, container, const ShanhaiNodes());
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🇸🇬 新加坡'));
      await tester.pumpAndSettle();

      final autoSwitch = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '自动优选'),
      );
      expect(autoSwitch.onChanged, isNotNull);
      await tester.tap(find.byType(Switch));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'Proxy', proxy: autoName),
        (group: autoName, proxy: 'SG-01'),
      ]);
    },
  );
  testWidgets('infers the current region and enables the real URLTest switch', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    const autoName = '🇺🇸 美国自动优选';
    final profile = paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-01'},
    );
    final proxiesAction = RecordingProxiesAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [
          Proxy(name: 'US-01', type: 'ss'),
          Proxy(name: autoName, type: 'url-test'),
        ], testUrl: testUrl),
        makeTestGroup(
          autoName,
          const [
            Proxy(name: 'US-01', type: 'ss'),
            Proxy(name: 'US-02', type: 'vless'),
          ],
          testUrl: testUrl,
          type: GroupType.URLTest,
        ),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    setProbe(container, 'US-01', entryDelayMs: 48, available: true);
    setProbe(container, 'US-02', entryDelayMs: 24, available: true);

    await pump(tester, container, const ShanhaiNodes());

    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '美国',
    );
    final autoSwitch = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '自动优选'),
    );
    expect(autoSwitch.value, isFalse);
    expect(autoSwitch.onChanged, isNotNull);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(proxiesAction.selections, [
      (group: 'Proxy', proxy: autoName),
      (group: autoName, proxy: 'US-02'),
    ]);
  });
  testWidgets(
    'without a URLTest group, one-shot quick-pick is a working button',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'US-Slow'},
      );
      final proxiesAction = RecordingProxiesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [
            Proxy(name: 'US-Slow', type: 'ss'),
            Proxy(name: 'US-Fast', type: 'vless'),
          ], testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      setProbe(container, 'US-Slow', entryDelayMs: 180, available: true);
      setProbe(container, 'US-Fast', entryDelayMs: 42, available: true);

      await pump(tester, container, const ShanhaiNodes());

      expect(find.widgetWithText(SwitchListTile, '自动优选'), findsNothing);
      final quickPick = find.widgetWithText(FilledButton, '测速并选最快');
      expect(tester.widget<FilledButton>(quickPick).onPressed, isNotNull);
      await tester.tap(quickPick);
      await tester.pumpAndSettle();

      expect(proxiesAction.tested, unorderedEquals(['US-Slow', 'US-Fast']));
      expect(proxiesAction.testedUrl, testUrl);
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'US-Fast')]);
    },
  );
  testWidgets('quick-pick excludes a faster node when proxy access fails', (
    tester,
  ) async {
    final profile = paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-Slow'},
    );
    final proxiesAction = RecordingProxiesAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [
          Proxy(name: 'US-Slow', type: 'ss'),
          Proxy(name: 'US-Fast-But-Broken', type: 'vless'),
        ]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    setProbe(container, 'US-Slow', entryDelayMs: 120, available: true);
    setProbe(
      container,
      'US-Fast-But-Broken',
      entryDelayMs: 8,
      available: false,
    );

    await pump(tester, container, const ShanhaiNodes());
    await tester.tap(find.text('美国'));
    await tester.pumpAndSettle();

    expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'US-Slow')]);
  });
  testWidgets('explains when only paid residential nodes match the region', (
    tester,
  ) async {
    const freeProfile = Profile(
      id: 4,
      type: ProfileType.url,
      label: 'Free plan',
      url: 'https://example.com/free.yaml',
      currentGroupName: 'Proxy',
      selectedMap: {'Proxy': 'US-Residential-01'},
      autoUpdateDuration: Duration.zero,
    );
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([freeProfile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => freeProfile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [
          Proxy(name: 'US-Residential-01', type: 'vless'),
        ]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
    ]);

    await pump(tester, container, const ShanhaiNodes());

    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '美国',
    );
    expect(find.text('该地区匹配的是付费住宅节点，当前套餐不可选择'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '测速并选最快'))
          .onPressed,
      isNull,
    );
  });
  test(
    'Android connection status uses actual VPN service state, not Core TUN',
    () {
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: true,
          androidActualVpnEnabled: false,
          androidObservationConfirmed: true,
        ),
        isFalse,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: false,
          androidActualVpnEnabled: true,
          androidObservationConfirmed: true,
        ),
        isTrue,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: true,
          androidActualVpnEnabled: true,
          androidObservationConfirmed: false,
        ),
        isFalse,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: false,
          coreTunEnabled: true,
          androidActualVpnEnabled: false,
          androidObservationConfirmed: false,
        ),
        isTrue,
      );
    },
  );
  testWidgets('home circle haptics only when manually tapped', (tester) async {
    final commonAction = RecordingCommonAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles()),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      groupsProvider.overrideWithValue(const <Group>[]),
      commonActionProvider.overrideWith(() => commonAction),
    ]);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pump(tester, container, const ShanhaiHome());
    expect(
      calls.where((call) => call.method == 'HapticFeedback.vibrate'),
      isEmpty,
    );
    await tester.tap(find.text('未连接'));
    await tester.pumpAndSettle();

    expect(commonAction.toggles, 1);
    expect(
      calls.where(
        (call) =>
            call.method == 'HapticFeedback.vibrate' &&
            call.arguments == 'HapticFeedbackType.selectionClick',
      ),
      hasLength(1),
    );
  });
}
