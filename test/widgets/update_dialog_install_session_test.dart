import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/common_button.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/host_scaffold.dart';

class _ReleaseAdapter implements HttpClientAdapter {
  _ReleaseAdapter({required this.asset});

  final ResponseBody Function() asset;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.endsWith('/shanhai.apk')) {
      return asset();
    }
    return ResponseBody.fromString('', 404);
  }

  @override
  void close({bool force = false}) {}
}

const _runningVersion = '0.8.95';

const _payload =
    '{"schemaVersion":2,"versions":[{"version":"0.8.96","tag":"v0.8.96",'
    '"date":"2026-08-16","prerelease":false,"groups":['
    '{"type":"breaking","entries":[{"id":"af20769","text":'
    '"Re-import backups"}]},'
    '{"type":"feat","entries":[{"id":"1a2b3c4","text":'
    '"Override scripts"}]}]}]}';

const _bulletsOnly =
    '<!-- flclash:changelog:begin -->\n'
    '- Override scripts\n'
    '<!-- flclash:changelog:end -->\n';

String _bodyWith(String payload) =>
    '$_bulletsOnly\n<!-- flclash:changelog:json\n$payload\n-->\n';

class _FeedAdapter implements HttpClientAdapter {
  _FeedAdapter(this.release, {this.gate});

  final Map<String, dynamic> release;
  final Future<void>? gate;
  var requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    await gate;
    return ResponseBody.fromString(
      jsonEncode(release),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FailingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw DioException.connectionError(
    requestOptions: options,
    reason: 'offline',
  );

  @override
  void close({bool force = false}) {}
}

/// Answers the release check with a release of this [body]; [tag] defaults to
/// one newer than the running build.
_FeedAdapter _serveRelease(
  String? body, {
  String? tag = 'v0.8.96',
  String sha256 = 'bc4a71180870f7945155fbb02f4b0a2e3faa2a62d6d31b7039013055ed19869a',
  Future<void>? gate,
}) {
  final previous = request.dio.httpClientAdapter;
  final adapter = _FeedAdapter({
    'versionCode': tag == null
        ? null
        : tag == 'v$_runningVersion'
        ? 1
        : 2,
    'versionName': ?tag,
    'apkUrl': 'https://shanhai.xyz.ci/shanhai/shanhai.apk',
    'sha256': sha256,
    'body': body,
  }, gate: gate);
  request.dio.httpClientAdapter = adapter;
  addTearDown(() => request.dio.httpClientAdapter = previous);
  return adapter;
}

Future<UpdateCheckOutcome> checkUpdate(
  ProviderContainer container, {
  bool user = false,
}) => container.read(updateActionProvider.notifier).checkUpdate(user: user);

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  Locale? locale,
  bool remote = false,
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  // appSettingProvider is autoDispose; in the app `configProvider` keeps it
  // alive, so the test has to hold a listener or edits are dropped.
  container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
  container
      .read(viewSizeProvider.notifier)
      .update((_) => const Size(1200, 800));

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        remoteFocus: remote,
        child: const HostScaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

String? focusedButtonLabel() {
  final button = FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<TextButton>();
  if (button == null) return null;
  final label = find.descendant(
    of: find.byWidget(button),
    matching: find.byType(Text),
  );
  return (label.evaluate().single.widget as Text).data;
}

/// The dialog blocks until the user answers, so tests must close it before
/// awaiting the call that opened it.
Future<void> tapCancel(WidgetTester tester) async {
  await tester.tap(find.byType(TextButton).first);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: _runningVersion,
      buildNumber: '1',
    );
  });

  group('a build that updates itself', () {
    const asset = 'shanhai.apk';
    final package = utf8.encode('package');
    final digest = sha256.convert(package).toString();
    late Directory home;
    late SelfUpdateAsset? Function() resolveAsset;
    late HttpClientAdapter adapter;
    late Future<bool> Function(Uri) launch;
    late List<Uri> launched;

    setUp(() async {
      home = await Directory.systemTemp.createTemp('self_update');
      await useAppPaths(home);
      resolveAsset = resolveSelfUpdateAsset;
      adapter = request.releaseDio.httpClientAdapter;
      launch = launchReleasePage;
      launched = [];
      launchReleasePage = (uri) async {
        launched.add(uri);
        return true;
      };
      resolveSelfUpdateAsset = () => (
        os: ReleaseOs.android,
        arch: ReleaseArch.arm64,
        form: null,
        extension: 'apk',
      );
    });

    tearDown(() async {
      resolveSelfUpdateAsset = resolveAsset;
      request.releaseDio.httpClientAdapter = adapter;
      launchReleasePage = launch;
      await home.delete(recursive: true);
    });

    /// Downloading touches the disk and an isolate, which only make progress
    /// outside the fake-async zone.
    Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 50 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    bool shows(String text) => find.text(text).evaluate().isNotEmpty;

    Future<ProviderContainer> startUpdate(
      WidgetTester tester, {
      String sha256 = 'bc4a71180870f7945155fbb02f4b0a2e3faa2a62d6d31b7039013055ed19869a',
    }) async {
      final container = await pumpApp(tester);
      _serveRelease(_bulletsOnly, sha256: sha256);
      final shown = checkUpdate(container, user: true);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Update'));
      await tester.pump();
      await shown;
      return container;
    }
    group('installing the APK', () {
      const channel = MethodChannel('$packageName/app');
      const title = 'Permission needed';
      late App? Function() resolveInstaller;
      late List<String> calls;
      late bool allowed;
      late bool settingsOpen;
      late int status;
      Completer<int>? session;
      String? throwing;

      setUp(() {
        calls = [];
        session = null;
        throwing = null;
        allowed = true;
        settingsOpen = true;
        status = 0;
        resolveInstaller = resolveApkInstaller;
        resolveApkInstaller = App.new;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              if (call.method == throwing) {
                throw PlatformException(code: 'PLATFORM_ERROR');
              }
              return switch (call.method) {
                'canRequestPackageInstalls' => allowed,
                'openInstallPermissionSettings' => settingsOpen,
                'installPackage' => await session?.future ?? status,
                _ => null,
              };
            });
      });

      tearDown(() {
        resolveApkInstaller = resolveInstaller;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      Future<(ProviderContainer, UpdateReady)> downloaded(
        WidgetTester tester, {
        Locale? locale,
        bool remote = false,
      }) async {
        final container = await pumpApp(tester, locale: locale, remote: remote);
        final file = File('${home.path}/update/$asset')
          ..createSync(recursive: true)
          ..writeAsBytesSync(package);
        final ready = UpdateReady('v0.8.96', file.path);
        container.read(appUpdateStateProvider.notifier).value = ready;
        return (container, ready);
      }

      Future<void> install(
        WidgetTester tester,
        ProviderContainer container,
        bool Function() until,
      ) async {
        unawaited(container.read(updateActionProvider.notifier).install());
        await settleUntil(tester, until);
        await tester.pumpAndSettle();
      }

      testWidgets('asks for the permission before opening a session', (
        tester,
      ) async {
        allowed = false;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows(title));

        expect(find.text(title), findsOneWidget);
        expect(calls, isNot(contains('installPackage')));
        expect(calls, isNot(contains('openInstallPermissionSettings')));

        await tester.tap(find.widgetWithText(TextButton, 'Open settings'));
        await tester.pumpAndSettle();

        expect(calls, contains('openInstallPermissionSettings'));
        expect(calls, isNot(contains('installPackage')));
        expect(container.read(appUpdateStateProvider), same(ready));
        expect(File(ready.path).existsSync(), isTrue);
      });

      testWidgets('a declined prompt changes nothing', (tester) async {
        allowed = false;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows(title));

        await tapCancel(tester);

        expect(calls, isNot(contains('openInstallPermissionSettings')));
        expect(calls, isNot(contains('installPackage')));
        expect(container.read(appUpdateStateProvider), same(ready));
        expect(File(ready.path).existsSync(), isTrue);
      });

      testWidgets('settings that do not open offer the release page', (
        tester,
      ) async {
        allowed = false;
        settingsOpen = false;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows(title));

        await tester.tap(find.widgetWithText(TextButton, 'Open settings'));
        await tester.pumpAndSettle();

        expect(find.text('Update failed'), findsOneWidget);
        expect(container.read(appUpdateStateProvider), same(ready));
        expect(File(ready.path).existsSync(), isTrue);
        await tapCancel(tester);
      });

      testWidgets('on a remote, both prompts open on their confirm action', (
        tester,
      ) async {
        allowed = false;
        settingsOpen = false;
        final (container, _) = await downloaded(
          tester,
          locale: const Locale('zh', 'CN'),
          remote: true,
        );
        final l = currentAppLocalizations;
        await install(
          tester,
          container,
          () => shows(l.updateInstallPermissionRequired),
        );

        expect(focusedButtonLabel(), l.openSettings);

        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();

        expect(calls, contains('openInstallPermissionSettings'));
        expect(find.text(l.updateFailed), findsOneWidget);
        expect(focusedButtonLabel(), l.goDownload);
        await tapCancel(tester);
      });

      testWidgets('an aborted session keeps the package ready to install', (
        tester,
      ) async {
        status = 3;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => false);

        expect(calls, contains('installPackage'));
        expect(container.read(appUpdateStateProvider), same(ready));
        expect(File(ready.path).existsSync(), isTrue);
        expect(shows('Update failed'), isFalse);
      });

      testWidgets('a failed session drops the package and says so', (
        tester,
      ) async {
        status = 1;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows('Update failed'));

        expect(find.text('Update failed'), findsOneWidget);
        expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
        expect(File(ready.path).existsSync(), isFalse);
        await tapCancel(tester);
      });

      Future<(ProviderContainer, UpdateReady)> installing(
        WidgetTester tester,
      ) async {
        session = Completer<int>();
        final (container, ready) = await downloaded(tester);
        unawaited(container.read(updateActionProvider.notifier).install());
        await settleUntil(tester, () => calls.contains('installPackage'));
        expect(calls, contains('installPackage'));
        return (container, ready);
      }

      Future<void> abort(WidgetTester tester) async {
        session!.complete(3);
        await settleUntil(tester, () => false);
      }

      for (final user in [true, false]) {
        final kind = user ? 'a manual' : 'an automatic';
        testWidgets('$kind check during the session cannot take the package', (
          tester,
        ) async {
          final (container, ready) = await installing(tester);
          final gate = Completer<void>();
          final feed = _serveRelease(
            _bulletsOnly,
            tag: 'v$_runningVersion',
            gate: gate.future,
          );

          final check = checkUpdate(container, user: user);
          await tester.pump();
          await abort(tester);
          gate.complete();
          await tester.pumpAndSettle();
          await check;

          expect(feed.requests, 0);
          expect(container.read(appUpdateStateProvider), same(ready));
          expect(File(ready.path).existsSync(), isTrue);
        });
      }

      testWidgets('a download test during the session does not start', (
        tester,
      ) async {
        final (container, ready) = await installing(tester);
        final feed = _serveRelease(_bulletsOnly, tag: null);

        unawaited(container.read(updateActionProvider.notifier).testDownload());
        await tester.pumpAndSettle();

        expect(feed.requests, 0);
        await abort(tester);
        expect(container.read(appUpdateStateProvider), same(ready));
      });

      testWidgets('a discard during the session leaves the package', (
        tester,
      ) async {
        final (container, ready) = await installing(tester);

        await tester.runAsync(
          container.read(updateActionProvider.notifier).discard,
        );

        expect(File(ready.path).existsSync(), isTrue);
        await abort(tester);
        expect(container.read(appUpdateStateProvider), same(ready));
      });

      testWidgets('a second install during the session opens nothing', (
        tester,
      ) async {
        final (container, ready) = await installing(tester);

        unawaited(container.read(updateActionProvider.notifier).install());
        await settleUntil(tester, () => false);

        expect(calls.where((call) => call == 'installPackage'), hasLength(1));
        await abort(tester);
        expect(container.read(appUpdateStateProvider), same(ready));
      });

      testWidgets('a discard during the permission prompt leaves the package', (
        tester,
      ) async {
        allowed = false;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows(title));

        await tester.runAsync(
          container.read(updateActionProvider.notifier).discard,
        );

        expect(File(ready.path).existsSync(), isTrue);
        await tapCancel(tester);
        expect(container.read(appUpdateStateProvider), same(ready));
      });

      testWidgets('a second install during the permission prompt asks once', (
        tester,
      ) async {
        allowed = false;
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows(title));

        unawaited(container.read(updateActionProvider.notifier).install());
        await tester.pumpAndSettle();

        expect(
          calls.where((call) => call == 'canRequestPackageInstalls'),
          hasLength(1),
        );
        expect(find.text(title), findsOneWidget);
        await tapCancel(tester);
        expect(container.read(appUpdateStateProvider), same(ready));
      });

      for (final (name, code) in [('finished', 0), ('failed', 1)]) {
        testWidgets('a $name session drops the package before it lets go', (
          tester,
        ) async {
          status = code;
          final (container, ready) = await downloaded(tester);
          bool? presentAtIdle;
          container.listen(appUpdateStateProvider, (_, next) {
            if (next is UpdateIdle) {
              presentAtIdle ??= File(ready.path).existsSync();
            }
          });

          await install(tester, container, () => presentAtIdle != null);

          expect(presentAtIdle, isFalse);
          if (code != 0) await tapCancel(tester);
        });
      }

      testWidgets('a session that throws drops the package and says so', (
        tester,
      ) async {
        throwing = 'installPackage';
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows('Update failed'));

        expect(find.text('Update failed'), findsOneWidget);
        expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
        expect(File(ready.path).existsSync(), isFalse);
        await tapCancel(tester);
      });

      testWidgets('a permission query that throws keeps the package', (
        tester,
      ) async {
        throwing = 'canRequestPackageInstalls';
        final (container, ready) = await downloaded(tester);
        await install(tester, container, () => shows('Update failed'));

        expect(find.text('Update failed'), findsOneWidget);
        expect(calls, isNot(contains('installPackage')));
        expect(container.read(appUpdateStateProvider), same(ready));
        expect(File(ready.path).existsSync(), isTrue);
        await tapCancel(tester);
      });
    });
  });
}
