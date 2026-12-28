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
  testWidgets(
    'creates an empty rule group without auto or unavailable targets',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
        ]),
        globalRulesProvider.overrideWith(() => TestGlobalRules()),
      ]);

      await pump(tester, container, const ShanhaiRules());
      expect(find.text('原有规则管理'), findsNothing);
      final add = find.widgetWithText(FilledButton, '新建分组');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '空域名分组');
      await tester.enterText(find.byType(TextField).last, 'not-a-domain');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('无法识别域名：not-a-domain'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('空域名分组'), findsOneWidget);
      expect(find.text('尚未添加域名'), findsOneWidget);
      expect(find.text('自动优选'), findsNothing);
      expect(find.textContaining('自动优选'), findsNothing);
      expect(find.textContaining('无当前节点'), findsNothing);
      expect(find.text('直连'), findsOneWidget);
      expect(find.text('美国'), findsOneWidget);
    },
  );
  testWidgets(
    'advanced import previews valid groups and preserves existing ones',
    (tester) async {
      const existing = Rule(
        id: 73,
        ruleAction: RuleAction.DOMAIN_SUFFIX,
        content: 'old.example.com',
        ruleTarget: 'US-LA',
        order: '1',
      );
      SharedPreferences.setMockInitialValues({
        'shanhai_custom': true,
        'shanhai_sets': jsonEncode([
          {
            'n': '旧规则组',
            'd': ['old.example.com'],
            'r': '美国',
            'i': [73],
          },
        ]),
      });
      final rules = RecordingGlobalRules([existing]);
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
        ]),
        globalRulesProvider.overrideWith(() => rules),
      ]);

      await pump(tester, container, const ShanhaiRules());
      await tester.tap(find.text('高级操作'));
      await tester.pumpAndSettle();
      final importButton = find.widgetWithText(OutlinedButton, '导入规则');
      await tester.ensureVisible(importButton);
      await tester.tap(importButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('DOMAIN-SUFFIX'), findsNothing);
      expect(find.textContaining('Clash YAML'), findsNothing);
      expect(find.textContaining('JSON'), findsNothing);
      expect(find.text('填入示例'), findsOneWidget);
      final confirmImport = find.widgetWithText(FilledButton, '确认导入');
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('请先粘贴需要导入的内容。'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);

      await tester.enterText(
        find.byType(TextField).first,
        'not a rules document',
      );
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('内容无法读取，请检查是否完整。'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);

      await tester.enterText(
        find.byType(TextField).first,
        jsonEncode({
          'groups': [
            {
              'name': '导入组',
              'domains': ['https://new.example.com/path', 'chat.example.com'],
              'region': '美国',
            },
          ],
        }),
      );
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('预览：1 个分组'), findsOneWidget);
      expect(find.text('导入组'), findsOneWidget);
      expect(find.text('出口：美国'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNotNull);
      await tester.tap(confirmImport);
      await tester.pumpAndSettle();

      expect(find.text('导入组'), findsOneWidget);
      expect(find.text('new.example.com、chat.example.com'), findsOneWidget);
      expect(rules.deleted, isEmpty);
      expect(rules.added, hasLength(2));
      expect(rules.added.map((rule) => rule.content), [
        'new.example.com',
        'chat.example.com',
      ]);
      expect(rules.added.every((rule) => rule.ruleTarget == 'US-LA'), isTrue);
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('shanhai_sets')!) as List;
      expect(saved, hasLength(2));
      expect(saved.first['n'], '旧规则组');
      expect(saved.first['i'], [73]);
      expect(saved.last['n'], '导入组');
    },
  );
  testWidgets('editing a rule with no available target preserves old rules', (
    tester,
  ) async {
    const existing = Rule(
      id: 73,
      ruleAction: RuleAction.DOMAIN_SUFFIX,
      content: 'old.example.com',
      ruleTarget: 'Japan-Residential',
      order: '1',
    );
    SharedPreferences.setMockInitialValues({
      'shanhai_custom': true,
      'shanhai_sets': jsonEncode([
        {
          'n': '旧规则组',
          'd': ['old.example.com'],
          'r': '日本',
          'i': [73],
        },
      ]),
    });
    final rules = RecordingGlobalRules([existing]);
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([paidProfile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
      ]),
      globalRulesProvider.overrideWith(() => rules),
    ]);

    await pump(tester, container, const ShanhaiRules());
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'new.example.com');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(rules.deleted, isEmpty);
    expect(rules.added, isEmpty);
    expect(find.text('当前配置没有“日本”目标，已保存规则会保留。'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('shanhai_sets')!) as List;
    expect(saved.single['r'], '日本');
    expect(saved.single['i'], [73]);
  });
  testWidgets('free users can preview rule content but cannot edit it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const free = Profile(
      id: 2,
      type: ProfileType.url,
      label: 'Free subscription',
      url: 'https://example.com/free.yaml',
      autoUpdateDuration: Duration.zero,
    );
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles([free])),
      currentProfileIdProvider.overrideWithBuild((_, _) => free.id),
      groupsProvider.overrideWithValue([
        makeTestGroup('Proxy', const [Proxy(name: 'JP-01', type: 'ss')]),
      ]),
      globalRulesProvider.overrideWith(() => TestGlobalRules()),
    ]);

    await pump(tester, container, const ShanhaiRules());
    expect(find.text('日本'), findsWidgets);
    expect(find.textContaining('自动优选'), findsNothing);
    expect(find.textContaining('无当前节点'), findsNothing);
    expect(find.text('日本住宅'), findsNothing);
    expect(find.text('韩国住宅'), findsNothing);
    final createFinder = find.widgetWithText(FilledButton, '新建分组');
    await tester.scrollUntilVisible(
      createFinder,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final create = tester.widget<FilledButton>(createFinder);
    expect(create.onPressed, isNull);
    final advanced = find.text('高级操作');
    await tester.scrollUntilVisible(
      advanced,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    final import = find.widgetWithText(OutlinedButton, '导入规则');
    expect(tester.widget<OutlinedButton>(import).onPressed, isNull);
  });
  testWidgets(
    'subscription cards refresh and delete only through local actions',
    (tester) async {
      const localProfile = Profile(
        id: 2,
        type: ProfileType.file,
        label: '本地配置',
        autoUpdateDuration: Duration.zero,
      );
      const legacyFileSubscription = Profile(
        id: 3,
        type: ProfileType.file,
        label: '旧链接订阅',
        url: 'https://legacy.example.com/sub.yaml',
        autoUpdateDuration: Duration.zero,
      );
      final profilesAction = RecordingProfilesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(
          () =>
              TestProfiles([paidProfile, legacyFileSubscription, localProfile]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
        profilesActionProvider.overrideWith(() => profilesAction),
        shanhaiAccountProvider.overrideWithBuild(
          (_, _) => const ShanhaiAccountState(hasStoredAuth: true),
        ),
      ]);

      await pump(tester, container, const ShanhaiMine());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();
      expect(find.text('会员中心'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '退出登录'))
            .onPressed,
        isNotNull,
      );
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('语言'), findsNothing);
      expect(find.text('字体'), findsNothing);
      expect(find.text('高级设置'), findsNothing);
      expect(
        tester.getTopLeft(find.text('会员中心')).dy,
        lessThan(tester.getTopLeft(find.text('关于')).dy),
      );
      final memberEntries = find.ancestor(
        of: find.text('会员中心'),
        matching: find.byType(GestureDetector),
      );
      expect(
        tester
            .widgetList<GestureDetector>(memberEntries)
            .any((entry) => entry.onTap != null),
        isTrue,
      );

      final refreshButtons = find.widgetWithText(TextButton, '刷新');
      expect(refreshButtons, findsNWidgets(3));
      expect(
        tester.widget<TextButton>(refreshButtons.at(0)).onPressed,
        isNotNull,
      );
      expect(
        tester.widget<TextButton>(refreshButtons.at(1)).onPressed,
        isNotNull,
      );
      expect(tester.widget<TextButton>(refreshButtons.at(2)).onPressed, isNull);
      expect(find.widgetWithText(TextButton, '删除'), findsNWidgets(3));

      await tester.tap(refreshButtons.at(1));
      await tester.pumpAndSettle();
      expect(profilesAction.updated, [legacyFileSubscription.id]);

      await tester.tap(find.widgetWithText(TextButton, '删除').first);
      await tester.pumpAndSettle();
      expect(find.text('将从本机移除此订阅记录及已下载配置。服务器上的订阅和账号不会改变。'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, '删除'),
        ),
      );
      await tester.pumpAndSettle();
      expect(profilesAction.deleted, [paidProfile.id]);

      await tester.tap(find.text('关于'));
      await tester.pumpAndSettle();
      expect(find.text('关于山海'), findsOneWidget);
      expect(find.text('语言'), findsNothing);
      expect(find.text('字体'), findsNothing);
    },
  );
  testWidgets('subscription input keeps long-press selection and import flow', (
    tester,
  ) async {
    final profilesAction = RecordingProfilesAction();
    final container = createTestContainer([
      profilesProvider.overrideWith(() => TestProfiles()),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      profilesActionProvider.overrideWith(() => profilesAction),
      shanhaiAccountProvider.overrideWithBuild(
        (_, _) => const ShanhaiAccountState(),
      ),
    ]);

    await pump(tester, container, const ShanhaiMine());
    expect(find.text('扫描二维码'), findsOneWidget);
    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'https://sub.example.com/config.yaml');
    await tester.longPress(field);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.byType(TextField).first,
      'https://sub.example.com/config.yaml',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入订阅'));
    await tester.pumpAndSettle();
    expect(profilesAction.imported, ['https://sub.example.com/config.yaml']);
  });
  testWidgets(
    'node page refreshes the active URL profile from its top toolbar',
    (tester) async {
      final profile = paidProfile.copyWith(currentGroupName: 'Proxy');
      final profilesAction = RecordingProfilesAction();
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          makeTestGroup('Proxy', const [Proxy(name: 'SG-01', type: 'ss')]),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        profilesActionProvider.overrideWith(() => profilesAction),
      ]);
      setProbe(container, 'SG-01', entryDelayMs: 28, available: true);

      await pump(tester, container, const ShanhaiNodes());
      final refresh = find.widgetWithText(TextButton, '刷新订阅');
      expect(refresh, findsOneWidget);
      expect(find.text('测速'), findsOneWidget);
      expect(find.text('每日更新最快节点；测速失败或超时可刷新订阅'), findsOneWidget);
      expect(
        tester.getTopLeft(refresh).dy,
        lessThan(tester.getTopLeft(find.text('选节点')).dy),
      );
      expect(tester.getTopLeft(refresh).dx, greaterThan(180));

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(profilesAction.updated, [profile.id]);
    },
  );
  testWidgets(
    'URL import leaves another active profile in place until confirmed switch',
    (tester) async {
      const link = 'https://sub.example.com/config.yaml';
      final imported = Profile.normal(label: '新加坡订阅', url: link);
      final profilesAction = RecordingProfilesAction()
        ..profileToImport = imported;
      final container = createTestContainer([
        profilesProvider.overrideWith(() => TestProfiles([paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
        profilesActionProvider.overrideWith(() => profilesAction),
        shanhaiAccountProvider.overrideWithBuild(
          (_, _) => const ShanhaiAccountState(),
        ),
      ]);

      await pump(tester, container, const ShanhaiMine());
      await tester.enterText(find.byType(TextField).first, link);
      await tester.tap(find.widgetWithText(FilledButton, '导入订阅'));
      await tester.pumpAndSettle();

      expect(profilesAction.imported, [link]);
      expect(container.read(currentProfileIdProvider), paidProfile.id);
      expect(find.textContaining('已导入“新加坡订阅”'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '切换并应用').first);
      await tester.pumpAndSettle();

      expect(container.read(currentProfileIdProvider), paidProfile.id);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('切换会用“新加坡订阅”替换当前核心配置，可能中断当前连接。是否继续？'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, '切换并应用'),
        ),
      );
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), imported.id);
    },
  );
  testWidgets(
    'empty node page keeps an explicit switch path to another imported subscription',
    (tester) async {
      final imported = Profile.normal(
        label: '备用订阅',
        url: 'https://backup.example.com/sub.yaml',
      );
      final container = createTestContainer([
        profilesProvider.overrideWith(
          () => TestProfiles([paidProfile, imported]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => paidProfile.id),
        groupsProvider.overrideWithValue(const []),
      ]);

      await pump(tester, container, const ShanhaiNodes());
      expect(find.text('刷新订阅'), findsOneWidget);
      final switchButton = find.widgetWithText(TextButton, '切换并应用');
      expect(switchButton, findsOneWidget);
      await tester.tap(switchButton);
      await tester.pumpAndSettle();

      expect(container.read(currentProfileIdProvider), paidProfile.id);
      expect(find.text('切换会用“备用订阅”替换当前核心配置，可能中断当前连接。是否继续？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '保留当前配置'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), paidProfile.id);

      await tester.tap(switchButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '切换并应用'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), imported.id);
    },
  );
}
