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

    for (final text in ['script', 'stale']) {
      test('F2160 $text published after a silent enable still waits', () async {
        final off = await unapproved();
        bodies['u'] = text;
        blocked = 'u';
        await during(action.updateModule(off), () async {
          await action.turnOnWithoutPrompt(off);
          expect(
            (await store.mitmModulesDao.get(b.id).getSingle()).enabled,
            isTrue,
          );
        });
        await expectPending(await reopenedModule(), text);
      });
    }

    test(
      'F2160 a same-source answer does not publish old risk fields',
      () async {
        final off = await unapproved();
        await action.updateModule(off);
        bodies['u'] = 'script';
        final reviewed = await store.mitmModulesDao.get(b.id).getSingle();
        await action.updateModule(reviewed);
        expect(await action.recordConsent(reviewed, agreed: true), isTrue);
        final row = await reopenedModule();
        expect(
          (row.enabled, row.accepted, row.scripts, row.asksConsent),
          (true, true, 1, false),
        );
      },
    );

    test(
      'recheck marks an unreadable file and continues with the next module',
      () async {
        final first = (await store.mitmModulesDao.query().get()).first;
        final broken = File(
          join(await appPath.mitmModulesDirPath, first.fileName),
        );
        await broken.writeAsBytes([0xff]);
        await file.writeAsStringAtomically('script');
        await action.recheckConsent();
        final row = await reopenedModule();
        final unreadable = await store.mitmModulesDao.get(first.id).getSingle();
        expect((unreadable.enabled, unreadable.asksConsent), (true, true));
        expect(row.scripts, 1);
      },
    );

    for (final entry in ['single', 'all', 'auto', 'move']) {
      test('F2170 $entry repairs a non-UTF-8 module', () async {
        await file.writeAsBytes([0xff]);
        when(() => mocks.api.updateGeo(any())).thenAnswer((_) async {});
        switch (entry) {
          case 'single':
            await action.updateModule(b);
          case 'all':
            await container.read(resourcesActionProvider.notifier).updateAll();
          case 'auto':
            await batch();
          default:
            await action.changeUrl(b, url('v'));
        }
        final key = entry == 'move' ? 'v' : 'u';
        expect(requests, contains(key));
        final saved = await reopenedModule();
        expect(saved.lastUpdateTime.isAfter(old), isTrue);
        expect((saved.url, await file.readAsString()), (url(key), bodies[key]));
      });
    }

    for (final asks in [false, true]) {
      test(
        'setup leaves a module whose read fails out of force, asks: $asks',
        () async {
          await file.writeAsStringAtomically('plain');
          final row = b.copyWith(accepted: null, asksConsent: asks);
          await store.mitmModulesDao.putAll([row.toCompanion()]);
          container.invalidate(mitmModulesProvider);
          await container.read(mitmModulesProvider.future);
          stubModuleReads(api, (_, _) => throw StateError('offline'));
          container.listen(setupStateProvider(null), (_, _) {});

          final setup = await container.read(setupStateProvider(null).future);

          expect(
            setup.mitmModules.singleWhere((m) => m.name == '2').text,
            isNull,
          );
          expect(
            (await store.mitmModulesDao.get(b.id).getSingle()).enabled,
            isTrue,
          );
        },
      );
    }

    test('a failed read is tried again, further apart each time', () async {
      await file.writeAsStringAtomically('plain');
      final clock = Stopwatch()..start();
      final reads = <Duration>[];
      stubModuleReads(api, (_, _) {
        reads.add(clock.elapsed);
        if (reads.length != 3) throw StateError('busy');
        return moduleRead();
      });
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      final recovered = Completer<void>();
      final content = mitmModuleContentProvider(b.id);
      container.listen(content, (_, next) {
        if (next is AsyncData && next.value != null && !recovered.isCompleted) {
          recovered.complete();
        }
      }, onError: (_, _) {});
      await expectLater(container.read(content.future), throwsStateError);
      expect(reads, hasLength(1));

      await recovered.future.timeout(const Duration(seconds: 15));

      expect(reads, hasLength(3));
      expect(
        reads[2] - reads[1],
        greaterThan(const Duration(milliseconds: 1500)),
      );
      expect(await container.read(content.future), isNotNull);
    });

    for (final risk in ['script', 'network', 'safe']) {
      test(
        'F2171 setup applies consent to the recovered $risk module',
        () async {
          final on = b.copyWith(accepted: null);
          await store.mitmModulesDao.putAll([on.toCompanion()]);
          stubModuleReads(api, (_, _) => throw StateError('offline'));
          await action.recheckConsent();
          final row = await reopenedModule();
          expect(
            (row.enabled, row.accepted, row.asksConsent),
            (true, null, true),
          );
          stubModuleReads(
            api,
            (_, _) => moduleRead(
              declaredScripts: risk == 'script' ? [1] : [],
              asksConsent: risk == 'network',
            ),
          );
          container.listen(setupStateProvider(null), (_, _) {});
          Future<bool> effective() async {
            final setup = await container.read(setupStateProvider(null).future);
            return setup.mitmModules.singleWhere((m) => m.name == '2').text !=
                null;
          }

          expect(await effective(), risk == 'safe');
          expect(
            (await store.mitmModulesDao.get(b.id).getSingle()).enabled,
            isTrue,
          );
          await action.recordConsent(row, agreed: true);
          expect(await effective(), isTrue);
        },
      );
    }

    for (final agreed in [true, false, null]) {
      test(
        'F2153 a late answer for U leaves V untouched (answer: $agreed)',
        () async {
          if (agreed != null) await action.updateModule(b);
          await action.turnOff(b);
          blocked = 'v';
          late MitmModule reviewed;
          final off = await store.mitmModulesDao.get(b.id).getSingle();
          await during(action.changeUrl(off, url('v')), () async {
            reviewed = await store.mitmModulesDao.get(b.id).getSingle();
            expect(
              (reviewed.url, reviewed.enabled, reviewed.asksConsent),
              (b.url, false, agreed != null),
            );
          });
          final accepted = agreed == null
              ? (await action.turnOnWithoutPrompt(reviewed))?.enabled ?? false
              : await action.recordConsent(reviewed, agreed: agreed);
          await action.clean();
          await reopen();
          final moved = await store.mitmModulesDao.get(b.id).getSingle();
          expect(
            (moved.url, moved.enabled, moved.accepted, moved.asksConsent),
            (url('v'), false, null, false),
          );
          expect(accepted, isFalse);
          container.invalidate(mitmModulesProvider);
          await container.read(mitmModulesProvider.future);
          expect((await action.turnOnWithoutPrompt(moved))?.enabled, isTrue);
          bodies['v'] = 'stale';
          await action.updateModule(moved);
          await action.clean();
          await reopen();
          final row = await store.mitmModulesDao.get(b.id).getSingle();
          expect(
            (row.url, row.enabled, row.accepted, row.awaitsConsent),
            (url('v'), false, null, true),
          );
        },
      );
    }

    test(
      'an answer still applies after a refresh of the same source',
      () async {
        await action.turnOff(b);
        final reviewed = await store.mitmModulesDao.get(b.id).getSingle();
        await action.updateModule(reviewed);
        expect(
          await action.recordConsent(
            reviewed.copyWith(asksConsent: true),
            agreed: true,
          ),
          isTrue,
        );
        await action.clean();
        await reopen();
        final row = await store.mitmModulesDao.get(b.id).getSingle();
        expect(
          (row.url, row.name, row.enabled, row.accepted, row.asksConsent),
          (b.url, 'stale', true, true, true),
        );
      },
    );

    for (final automatic in [false, true]) {
      test(
        'F2137 a disabled move clears consent before the first risky update (auto: $automatic)',
        () async {
          await action.turnOff(b);
          final off = await store.mitmModulesDao.get(b.id).getSingle();
          expect((off.enabled, off.accepted), (false, true));
          await action.changeUrl(off, url('v'));
          await action.clean();
          await reopen();
          container.invalidate(mitmModulesProvider);
          await container.read(mitmModulesProvider.future);
          final moved = await store.mitmModulesDao.get(b.id).getSingle();
          expect(
            (moved.url, moved.enabled, moved.asksConsent),
            (url('v'), false, false),
          );
          await action.turnOnWithoutPrompt(moved);
          final on = await store.mitmModulesDao.get(b.id).getSingle();
          expect(on.enabled, isTrue);
          bodies['v'] = 'stale';
          if (automatic) {
            await store.mitmModulesDao.putAll([
              on.copyWith(lastUpdateTime: old).toCompanion(),
            ]);
            await batch();
          } else {
            await action.updateModule(on);
          }
          await action.clean();
          expect(requests.where((key) => key != 'a'), ['v']);
          await reopen();
          final row = await store.mitmModulesDao.get(b.id).getSingle();
          expect(
            (
              row.url,
              await file.readAsString(),
              row.enabled,
              row.accepted,
              row.awaitsConsent,
            ),
            (url('v'), 'stale', false, null, true),
          );
          expect(moved.accepted, isNull);
          verifyNever(() => api.fetchMitmModule(name: '2'));
        },
      );
    }

  });
}
