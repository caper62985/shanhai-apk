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
  testWidgets('regional quick-pick tests delays on the full Proxy selector', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    final profile = paidProfile.copyWith(
      selectedMap: const {'Proxy': 'US-01', 'Secondary': 'JP-Slow'},
    );
    final proxiesAction = RecordingProxiesAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [
          Proxy(name: 'US-01', type: 'ss'),
          Proxy(name: 'JP-Slow', type: 'ss'),
          Proxy(name: 'JP-Fast', type: 'vmess'),
        ], testUrl: testUrl),
        makeTestGroup('Secondary', const [Proxy(name: 'Other-01', type: 'ss')]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    setProbe(container, 'JP-Slow', entryDelayMs: 240, available: true);
    setProbe(container, 'JP-Fast', entryDelayMs: 30, available: true);
    setProbe(container, 'US-01', entryDelayMs: 50, available: true);

    await pump(tester, container, const ShanhaiNodes());
    expect(find.text('未测速'), findsNothing);
    await tester.tap(find.text('日本'));
    await tester.pumpAndSettle();

    expect(proxiesAction.tested, unorderedEquals(['JP-Slow', 'JP-Fast']));
    expect(proxiesAction.testedUrl, testUrl);
    expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'JP-Fast')]);
  });
  testWidgets(
    'Singapore quick-pick recognizes the traditional Lion City alias',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': '獅城-01'},
      );
      final proxiesAction = RecordingProxiesAction();
      final commonAction = RecordingCommonAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [
            Proxy(name: '獅城-01', type: 'ss'),
          ], testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
        commonActionProvider.overrideWith(() => commonAction),
      ]);
      setProbe(container, '獅城-01', entryDelayMs: 28, available: true);

      await pump(tester, container, const ShanhaiNodes());
      expect(find.text('新加坡'), findsOneWidget);
      await tester.tap(find.text('新加坡'));
      await tester.pumpAndSettle();

      expect(proxiesAction.selections, [(group: 'Proxy', proxy: '獅城-01')]);
      expect(commonAction.toggles, 0);
    },
  );
  testWidgets(
    'Singapore quick-pick finds all matching nodes in a 16-node group',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'SG-01'},
      );
      final proxiesAction = RecordingProxiesAction();
      final all = <Proxy>[
        const Proxy(name: 'SG-01', type: 'ss'),
        for (var i = 0; i < 7; i++) Proxy(name: 'Node-${i + 1}', type: 'ss'),
        const Proxy(name: '新加坡-02', type: 'vless'),
        for (var i = 0; i < 6; i++) Proxy(name: 'Node-${i + 8}', type: 'ss'),
        const Proxy(name: '獅城-03', type: 'vless'),
      ];
      expect(all, hasLength(16));
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', all, testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      setProbe(container, 'SG-01', entryDelayMs: 70, available: true);
      setProbe(container, '新加坡-02', entryDelayMs: 44, available: true);
      setProbe(container, '獅城-03', entryDelayMs: 55, available: true);

      await pump(tester, container, const ShanhaiNodes());
      proxiesAction
        ..tested.clear()
        ..selections.clear();
      proxiesAction.testedUrl = null;
      await tester.tap(find.text('新加坡'));
      await tester.pumpAndSettle();

      expect(
        proxiesAction.tested,
        unorderedEquals(['SG-01', '新加坡-02', '獅城-03']),
      );
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: '新加坡-02')]);
    },
  );
  testWidgets(
    'all-node list aggregates groups while Shanhai prefers the full Proxy selector',
    (tester) async {
      final profile = paidProfile.copyWith(currentGroupName: 'Secondary');
      final mainNodes = <Proxy>[
        for (var i = 1; i <= 10; i++) Proxy(name: 'Node-$i', type: 'ss'),
        const Proxy(name: 'SG-11', type: 'ss'),
        const Proxy(name: 'Node-12', type: 'ss'),
        const Proxy(name: 'Node-13', type: 'ss'),
        const Proxy(name: '新加坡-14', type: 'ss'),
        const Proxy(name: 'Node-15', type: 'ss'),
        const Proxy(name: '獅城-16', type: 'ss'),
      ];
      final secondaryNodes = [
        for (var i = 1; i <= 10; i++) Proxy(name: 'Secondary-$i', type: 'ss'),
      ];
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Secondary', secondaryNodes),
          makeTestGroup('Proxy', mainNodes),
        ]),
      ]);

      await pump(tester, container, const ShanhaiNodes());

      expect(find.text('全部节点（26）'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('SG-11'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('SG-11'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('新加坡-14'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('新加坡-14'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('獅城-16'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('獅城-16'), findsOneWidget);
      expect(find.text('全部节点（10）'), findsNothing);
    },
  );
  testWidgets(
    'only nodes reachable from the main selector or its visible child selector can be chosen',
    (tester) async {
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'JP-01'},
      );
      final proxiesAction = RecordingProxiesAction();
      final hidden = Group(
        type: GroupType.Selector,
        name: 'HiddenGroup',
        hidden: true,
        all: const [Proxy(name: 'US-01', type: 'ss')],
      );
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [
            Proxy(name: 'JP-01', type: 'ss'),
            Proxy(name: 'SingaporeGroup', type: 'Selector'),
          ]),
          makeTestGroup('SingaporeGroup', const [Proxy(name: 'SG-01', type: 'ss')]),
          makeTestGroup('OrphanGroup', const [Proxy(name: 'HK-01', type: 'ss')]),
          hidden,
        ]),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      await pump(tester, container, const ShanhaiNodes());
      expect(find.text('全部节点（4）'), findsOneWidget);
      expect(find.text('SG-01'), findsOneWidget);
      for (final node in ['HK-01', 'US-01']) {
        final tile = find
            .ancestor(of: find.text(node), matching: find.byType(InkWell))
            .first;
        expect(tester.widget<InkWell>(tile).onTap, isNull);
        await tester.tap(find.text(node));
        await tester.pumpAndSettle();
      }
      expect(proxiesAction.selections, isEmpty);

      final reachableTile = find
          .ancestor(of: find.text('SG-01'), matching: find.byType(InkWell))
          .first;
      expect(tester.widget<InkWell>(reachableTile).onTap, isNotNull);
      await tester.tap(find.text('SG-01'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: 'SG-01'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);
    },
  );
  testWidgets(
    'shows and selects child-selector Singapore nodes and sorts individual residential nodes by region',
    (tester) async {
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'Main-1', 'SingaporeGroup': 'SG-01'},
      );
      final proxiesAction = RecordingProxiesAction();
      final mainNodes = <Proxy>[
        for (var i = 1; i <= 10; i++) Proxy(name: 'Main-$i', type: 'ss'),
        const Proxy(name: 'SingaporeGroup', type: 'Selector'),
      ];
      const singaporeNodes = <Proxy>[
        Proxy(name: '日本住宅-01', type: 'ss'),
        Proxy(name: 'SG-01', type: 'ss'),
        Proxy(name: '新加坡-02', type: 'vless'),
        Proxy(name: '獅城-03', type: 'ss'),
      ];
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', mainNodes),
          makeTestGroup('SingaporeGroup', singaporeNodes),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      setProbe(container, 'SG-01', entryDelayMs: 35, available: true);
      setProbe(container, '新加坡-02', entryDelayMs: 18, available: true);
      setProbe(container, '獅城-03', entryDelayMs: 26, available: true);

      await pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();

      expect(find.text('全部节点（14）'), findsOneWidget);
      expect(find.text('住宅组'), findsNothing);
      expect(find.text('日本住宅-01'), findsOneWidget);
      expect(find.text('当前配置暂无匹配节点'), findsNothing);
      expect(
        tester.getTopLeft(find.text('优选地区')).dy,
        lessThan(tester.getTopLeft(find.text('地区快速切换')).dy),
      );
      expect(
        tester.getTopLeft(find.text('地区快速切换')).dy,
        lessThan(tester.getTopLeft(find.text('全部节点（14）')).dy),
      );
      expect(
        tester.getTopLeft(find.text('日本住宅-01')).dy,
        lessThan(tester.getTopLeft(find.text('SG-01')).dy),
      );
      expect(
        tester.getTopLeft(find.text('SG-01')).dy,
        lessThan(tester.getTopLeft(find.text('Main-1')).dy),
      );
      final singaporeCard = find.ancestor(
        of: find.text('新加坡'),
        matching: find.byType(InkWell),
      );
      expect(singaporeCard, findsOneWidget);
      await tester.tap(singaporeCard);
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: '新加坡-02'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);

      proxiesAction.selections.clear();
      await tester.scrollUntilVisible(
        find.text('獅城-03'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('獅城-03'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: '獅城-03'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);
    },
  );
  testWidgets(
    'real GLOBAL-only proxy.watch snapshot exposes 16 nodes and selects Singapore in GLOBAL',
    (tester) async {
      final dto = ProxyGroupsDto.fromJson(
        Map<String, Object?>.from(
          jsonDecode(shanhaiRealProxyWatchSnapshot) as Map,
        ),
      );
      final worker = ProxyWorker();
      addTearDown(worker.close);
      worker.apply(TestProxiesReset(dto));
      final groups =
          await tester.runAsync(
            () => worker.build(
              sortType: ProxiesSortType.none,
              delayMap: const {},
              selectedMap: const {},
              defaultTestUrl: '',
            ),
          ) ??
          (throw StateError('ProxyWorker did not return GLOBAL groups'));
      expect(groups, hasLength(1));
      expect(groups.single.name, 'GLOBAL');
      expect(
        groups.single.all.where(
          (proxy) => proxy.name != 'DIRECT' && proxy.name != 'REJECT',
        ),
        hasLength(16),
      );

      final profile = paidProfile.copyWith(
        currentGroupName: 'MissingProxy',
        selectedMap: const {'GLOBAL': 'DIRECT'},
      );
      final proxiesAction = RecordingProxiesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue(groups),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      setProbe(container, '🇸🇬 新加坡 A', entryDelayMs: 55, available: true);
      setProbe(container, '🇸🇬 新加坡 B', entryDelayMs: 24, available: true);
      setProbe(container, '🇸🇬 新加坡 C', entryDelayMs: 37, available: true);

      await pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pumpAndSettle();

      expect(find.text('全部节点（16）'), findsOneWidget);
      expect(find.text('住宅组'), findsNothing);
      expect(find.text('日本住宅 A'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('优选地区')).dy,
        lessThan(tester.getTopLeft(find.text('地区快速切换')).dy),
      );
      expect(
        tester.getTopLeft(find.text('地区快速切换')).dy,
        lessThan(tester.getTopLeft(find.text('全部节点（16）')).dy),
      );
      expect(
        tester.getTopLeft(find.text('日本')).dy,
        lessThan(tester.getTopLeft(find.text('新加坡')).dy),
      );
      expect(
        tester.getTopLeft(find.text('新加坡')).dy,
        lessThan(tester.getTopLeft(find.text('美国')).dy),
      );
      expect(
        tester.getTopLeft(find.text('美国')).dy,
        lessThan(tester.getTopLeft(find.text('香港')).dy),
      );

      proxiesAction
        ..tested.clear()
        ..selections.clear();
      await tester.tap(
        find
            .ancestor(of: find.text('新加坡'), matching: find.byType(InkWell))
            .first,
      );
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'GLOBAL', proxy: '🇸🇬 新加坡 B'),
      ]);

      await tester.scrollUntilVisible(
        find.text('韩国住宅 A'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('韩国住宅 A'), findsOneWidget);
      for (final node in const ['新加坡 A', '新加坡 B', '新加坡 C']) {
        await tester.ensureVisible(find.text(node));
        expect(find.text(node), findsOneWidget);
      }
    },
  );
  testWidgets(
    'Korea residential A/B flags map once without changing proxy names',
    (tester) async {
      const koreaNodes = <Proxy>[
        Proxy(name: '🇰🇷 韩国住宅 A', type: 'ss'),
        Proxy(name: '🇰🇷 韩国住宅 B', type: 'ss'),
        Proxy(name: 'KR_HOME_A', type: 'ss'),
        Proxy(name: 'KR_HOME_B', type: 'ss'),
      ];
      final profile = paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': '🇰🇷 韩国住宅 A'},
      );
      final proxiesAction = RecordingProxiesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([makeTestGroup('Proxy', koreaNodes)]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      await pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();

      for (final label in ['韩国住宅 A', '韩国住宅 B', 'KR_HOME_A', 'KR_HOME_B']) {
        final nodeName = find.text(label);
        expect(nodeName, findsOneWidget);
        final nodeRow = find
            .ancestor(of: nodeName, matching: find.byType(Row))
            .first;
        expect(
          find.descendant(of: nodeRow, matching: find.text('🇰🇷')),
          findsOneWidget,
        );
      }
      expect(find.text('🇰🇷 韩国住宅 A'), findsNothing);
      expect(find.text('🇰🇷 韩国住宅 B'), findsNothing);

      await tester.tap(find.text('KR_HOME_B'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'KR_HOME_B')]);
    },
  );
}
