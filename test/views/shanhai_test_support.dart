import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/api/dto.dart' show ProxyGroupsDto;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/shanhai/shanhai.dart';
import 'package:flutter/widgets.dart' show Size, Widget;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../helpers/test_app.dart';
import '../helpers/test_database_providers.dart';
import '../helpers/test_profiles.dart';

export 'dart:convert';

export 'package:fl_clash/core/api/core_api.dart';
export 'package:fl_clash/core/api/dto.dart' hide MitmApp;
export 'package:fl_clash/core/api/proxy_worker.dart';
export 'package:fl_clash/enum/enum.dart';
export 'package:fl_clash/models/models.dart';
export 'package:fl_clash/providers/providers.dart';
export 'package:fl_clash/services/shanhai_account.dart';
export 'package:fl_clash/state.dart';
export 'package:fl_clash/views/shanhai/shanhai.dart' hide showDialog;
export 'package:flutter/widgets.dart'
    show EditableText, GestureDetector, Scrollable;
export 'package:flutter/services.dart';
export 'package:flutter_riverpod/flutter_riverpod.dart';
export 'package:flutter_test/flutter_test.dart';
export 'package:prism_ui/prism_ui.dart';
export 'package:package_info_plus/package_info_plus.dart';
export 'package:shared_preferences/shared_preferences.dart';

export '../helpers/test_app.dart' hide showDialog;
export '../helpers/shanhai_real_proxy_watch_fixture.dart';
export '../helpers/test_database_providers.dart';
export '../helpers/test_profiles.dart';

const paidProfile = Profile(
  id: 1,
  type: ProfileType.url,
  label: '山海标准版',
  url: 'https://subscription.example.com/config.yaml',
  currentGroupName: 'Secondary',
  autoUpdateDuration: Duration.zero,
);

class RecordingGlobalRules extends TestGlobalRules {
  RecordingGlobalRules(super.initial);

  final deleted = <List<int>>[];
  final added = <Rule>[];

  @override
  void delAll(Iterable<int> ruleIds) {
    deleted.add(List<int>.from(ruleIds));
  }

  @override
  void put(Rule rule) => added.add(rule);
}

class RecordingProfilesAction extends ProfilesAction {
  final updated = <int>[];
  final deleted = <int>[];
  final imported = <String>[];
  Profile? profileToImport;

  @override
  Future<void> updateProfile(Profile profile, {bool ifMissing = false}) async {
    updated.add(profile.id);
  }

  @override
  Future<List<Profile>> providerUsers(Profile profile) async => const [];

  @override
  Future<void> deleteProfile(int id) async => deleted.add(id);

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    imported.add(link);
    final profile = profileToImport;
    if (profile != null) {
      ref.read(profilesProvider.notifier).put(profile.copyWith(url: link));
    }
  }
}

class RecordingProxiesAction extends ProxiesAction {
  final tested = <String>[];
  final selections = <({String group, String proxy})>[];
  String? testedUrl;

  @override
  void updateGroupsDebounce([Duration? duration]) {}

  @override
  void changeProxyDebounce(String groupName, String proxyName) {
    ref
        .read(profilesActionProvider.notifier)
        .updateCurrentSelectedMap(groupName, proxyName);
    selections.add((group: groupName, proxy: proxyName));
  }

  @override
  Future<void> delayTest(List<Proxy> proxies, [String? testUrl]) async {
    tested.addAll(proxies.map((proxy) => proxy.name));
    testedUrl = testUrl;
  }

  @override
  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    selections.add((group: groupName, proxy: proxyName));
  }
}

class RecordingCommonAction extends CommonAction {
  int toggles = 0;

  @override
  void toggleRunning() => toggles++;
}

Group makeTestGroup(
  String name,
  List<Proxy> all, {
  String? testUrl,
  GroupType type = GroupType.Selector,
}) => Group(type: type, name: name, all: all, testUrl: testUrl);

final class TestProxiesReset extends ProxiesReset {
  const TestProxiesReset(this.groups);

  @override
  final ProxyGroupsDto groups;
}

ProviderContainer createTestContainer(dynamic overrides) {
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  globalState.container = container;
  return container;
}

void setProbe(
  ProviderContainer container,
  String name, {
  required int? entryDelayMs,
  required bool? available,
}) => container
    .read(shanhaiProbeProvider.notifier)
    .setResult(name, entryDelayMs: entryDelayMs, available: available);

Future<void> pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget child,
) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: child),
    ),
  );
  await tester.pumpAndSettle();
}
