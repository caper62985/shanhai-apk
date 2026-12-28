import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart' show Locale, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' show join;
import 'package:riverpod/riverpod.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/module_reads.dart';
import '../helpers/test_profiles.dart';

class _Setup extends SetupAction {
  int applies = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applies++;
  }
}

void main() {
  late Directory home;
  late File sqlite;
  late db.Database store;
  late ProviderContainer container;
  late _Setup setup;
  late CoreMocks mocks;
  late HttpServer server;
  final holds =
      <String, ({Completer<void> arrived, Completer<void> release})>{};
  ({Completer<void> arrived, Completer<void> release}) hold(String key) =>
      holds[key] = (arrived: Completer(), release: Completer());
  final requests = <String>[];
  final bodies = <String, String>{};
  final old = DateTime.utc(2000);
  String url(String key) => 'http://127.0.0.1:${server.port}/$key';
  late String blocked;

  setUpAll(() {
    loadAppLocalizations(const Locale('en'));
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  setUp(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    home = await Directory.systemTemp.createTemp('resources');
    addTearDown(() => home.delete(recursive: true));
    await useAppPaths(home);
    final previous = db.database;
    sqlite = File('${home.path}/resources.sqlite');
    store = db.database = db.Database.onFile(sqlite);
    addTearDown(() async {
      db.database = previous;
      await store.close();
    });
    setup = _Setup();
    mocks = coreMocks();
    final profile = Profile.normal().copyWith(scriptId: 2);
    container = ProviderContainer(
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        profilesProvider.overrideWith(
          () => TestProfiles([profile, Profile.normal().copyWith(scriptId: 2)]),
        ),
        coreHandlerProvider.overrideWith((_) => mocks.controller),
        setupActionProvider.overrideWith(() => setup),
      ],
    );
    container.listen(currentProfileIdProvider, (_, _) {});
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(patchClashConfigProvider, (_, _) {});
    requests.clear();
    bodies
      ..clear()
      ..addAll({'a': 'first', 'u': 'stale', 'v': 'new'});
    blocked = 'a';
    holds.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      for (final gate in holds.values) {
        if (!gate.release.isCompleted) gate.release.complete();
      }
      await server.close(force: true);
    });
    server.listen((request) async {
      final key = request.uri.pathSegments.single;
      requests.add(key);
      final gate = holds[key];
      if (gate != null && !gate.arrived.isCompleted) {
        gate.arrived.complete();
        await gate.release.future;
      }
      if (!bodies.containsKey(key)) {
        request.response.statusCode = HttpStatus.notFound;
      }
      request.response.write(bodies[key]);
      await request.response.close();
    });
  });

  Future<void> during(Future<void> work, Future<void> Function() edit) async {
    final (:arrived, :release) = hold(blocked);
    try {
      await Future.any([arrived.future, work]);
      expect(arrived.isCompleted, isTrue, reason: 'no request for $blocked');
      await edit();
    } finally {
      release.complete();
      await work;
    }
  }

  Future<void> reopen() async {
    await store.close();
    store = db.database = db.Database.onFile(sqlite);
    requests.clear();
  }

  Future<void> batch() =>
      container.read(resourcesActionProvider.notifier).autoUpdate();

  group('WSF03', () {
    late MitmModulesAction action;
    late MitmModule b;
    late File file;
    late MockCoreApi api;

    setUp(() async {
      api = mocks.api;
      when(
        () => api.fetchMitmModule(name: any(named: 'name')),
      ).thenAnswer((_) async {});
      stubModuleReads(
        api,
        (text, arguments) => moduleRead(
          meta: {'name': text},
          rules: [moduleRule(1, 'FINAL', 'DIRECT')],
          declaredScripts: text == 'script' ? [1] : [],
          asksConsent: text == 'stale',
        ),
      );
      container.read(patchClashConfigProvider.notifier).value =
          const PatchClashConfig(mitm: Mitm(enable: true));
      b = MitmModule(
        id: 2,
        name: 'B',
        url: url('u'),
        order: 1,
        lastUpdateTime: old,
        accepted: true,
      );
      await store.mitmModulesDao.putAll([
        b.copyWith(id: 1, name: 'A', url: url('a'), order: 0).toCompanion(),
        b.toCompanion(),
      ]);
      container.listen(mitmModulesProvider, (_, _) {});
      await container.read(mitmModulesProvider.future);
      action = container.read(mitmModulesActionProvider.notifier);
      file = File(join(await appPath.mitmModulesDirPath, b.fileName));
      await file.writeAsStringAtomically('old');
    });

    Future<void> verifyMove({bool first = false}) async {
      await action.clean();
      await reopen();
      final rows = await store.mitmModulesDao.query().get();
      if (first) expect(rows.first.name, 'first');
      final row = rows.last;
      expect(
        (
          row.url,
          await file.readAsString(),
          row.name,
          row.enabled,
          row.accepted,
          row.awaitsConsent,
        ),
        (url('v'), 'new', 'new', true, null, false),
      );
      verifyNever(() => api.fetchMitmModule(name: '2'));
    }

    Future<MitmModule> unapproved({bool enabled = false}) async {
      final row = b.copyWith(enabled: enabled, accepted: null);
      await store.mitmModulesDao.putAll([row.toCompanion()]);
      return row;
    }

    Future<MitmModule> reopenedModule() async {
      await action.clean();
      await reopen();
      container.invalidate(mitmModulesProvider);
      await container.read(mitmModulesProvider.future);
      return store.mitmModulesDao.get(b.id).getSingle();
    }

    Future<void> expectPending(MitmModule row, String text) async {
      expect(await file.readAsString(), text);
      expect(
        (
          row.enabled,
          row.accepted,
          row.scripts,
          row.asksConsent,
          row.awaitsConsent,
        ),
        (false, null, text == 'script' ? 1 : 0, text == 'stale', true),
      );
      final active = await container.read(enabledMitmModulesProvider.future);
      expect(active.map((entry) => entry.module.id), isNot(contains(row.id)));
    }

    test('a disabled same-source refresh keeps the previous consent', () async {
      await action.turnOff(b);
      await action.updateModule(b);
      await action.clean();
      await reopen();
      final row = await store.mitmModulesDao.get(b.id).getSingle();
      expect(
        (row.url, row.enabled, row.accepted, row.asksConsent),
        (b.url, false, true, true),
      );
    });

    test('queued module uses the current due time and URL', () async {
      await during(batch(), () => action.changeUrl(b, url('v')));
      final trace = List.of(requests);
      await verifyMove(first: true);
      expect(trace, ['a', 'v']);
    });

    test(
      'a stale manual update cannot migrate the source or content',
      () async {
        await action.changeUrl(b, url('v'));
        final result = await action.updateModule(b);
        await verifyMove();
        expect(result, isNull);
      },
    );

    test('an in-flight update cannot overwrite a completed move', () async {
      blocked = 'u';
      final refresh = action.updateModule(b);
      await during(refresh, () => action.changeUrl(b, url('v')));
      await verifyMove();
      expect(await refresh, isNull);
    });

    test('deletion during download keeps module file and row absent', () async {
      blocked = 'u';
      final refresh = action.updateModule(b);
      await during(refresh, () => action.deleteModule(b));
      expect(await file.exists(), isFalse);
      expect(await refresh, isNull);
      await action.clean();
      await reopen();
      expect(
        (await store.mitmModulesDao.query().get()).map((item) => item.id),
        [1],
      );
    });

    test('a refresh landing first leaves the migration its result', () async {
      blocked = 'v';
      await during(action.changeUrl(b, url('v')), () async {
        await batch();
        expect(await file.readAsString(), 'stale');
      });
      await action.clean();
      await reopen();
      final row = (await store.mitmModulesDao.query().get()).last;
      expect(
        (row.url, await file.readAsString(), row.enabled, row.accepted),
        (url('v'), 'new', true, null),
      );
    });

    test('a failed move leaves a refresh of the kept source to land', () async {
      blocked = 'u';
      final refresh = action.updateModule(b);
      await during(refresh, () async {
        await expectLater(action.changeUrl(b, url('bad')), throwsA(anything));
      });
      expect(await file.readAsString(), 'stale');
      expect((await refresh)?.url, b.url);
    });

    test('a file that cannot be written leaves the row as it was', () async {
      await file.delete();
      await Directory(join(file.path, 'kept')).create(recursive: true);
      await expectLater(action.changeUrl(b, url('v')), throwsA(anything));
      expect(
        (await container.read(mitmModulesProvider.future)).last.url,
        b.url,
      );
      await reopen();
      expect((await store.mitmModulesDao.get(b.id).getSingle()).url, b.url);
    });

    for (final first in ['fails', 'lands']) {
      test('F2193 of two moves the one that lands holds; the first '
          '$first', () async {
        bodies['w'] = 'new';
        if (first == 'fails') bodies.remove('v');
        blocked = 'v';
        final early = action.changeUrl(b, url('v'));
        MitmModule? later;
        await during(early.then((_) {}, onError: (_) {}), () async {
          later = await action.changeUrl(b, url('w'));
        });
        expect(later?.url, url('w'));
        if (first == 'fails') {
          await expectLater(early, throwsA(anything));
        } else {
          expect(await early, isNull);
        }
        await action.clean();
        await reopen();
        final row = await store.mitmModulesDao.get(b.id).getSingle();
        expect((row.url, await file.readAsString()), (url('w'), 'new'));
      });
    }

    test('a failed module write restores the old file before retry', () async {
      await store.customStatement(
        "CREATE TRIGGER stop_move BEFORE UPDATE ON mitm_modules BEGIN SELECT RAISE(ABORT, 'blocked'); END",
      );
      await expectLater(action.changeUrl(b, url('v')), throwsA(anything));
      expect(await file.readAsString(), 'old');
      expect((await store.mitmModulesDao.query().get()).last.url, b.url);
      await store.customStatement('DROP TRIGGER stop_move');
      await action.changeUrl(b, url('v'));
      await verifyMove();
    });

    test('a queued module deleted before its turn stays absent', () async {
      await during(batch(), () => action.deleteModule(b));
      expect(requests, ['a']);
      await action.clean();
      await reopen();
      final rows = await store.mitmModulesDao.query().get();
      expect(rows.single.name, 'first');
      expect(await file.exists(), isFalse);
    });

    test('a refresh keeps current arguments', () async {
      blocked = 'u';
      final refresh = action.updateModule(b);
      await during(refresh, () => action.setArguments(b, {'line': 'new'}));
      await action.clean();
      await reopen();
      expect(await file.readAsString(), 'stale');
      expect((await store.mitmModulesDao.query().get()).last.arguments, {
        'line': 'new',
      });
    });

    test('a local edit keeps current attachments', () async {
      final local = b.copyWith(url: null);
      await store.mitmModulesDao.putAll([local.toCompanion()]);
      await action.attach(local, 'own.js', [1, 2, 3]);
      await action.edit(local, 'stale');
      await action.clean();
      await reopen();
      expect(await file.readAsString(), 'stale');
      expect((await store.mitmModulesDao.query().get()).last.resources.keys, [
        'own.js',
      ]);
    });
  });
  });
}
