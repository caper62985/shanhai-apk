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
  String sha256 = '',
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

  testWidgets('renders the grouped notes carried by the release', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    _serveRelease(_bodyWith(_payload));
    final shown = checkUpdate(container);
    await tester.pumpAndSettle();

    expect(find.textContaining('v0.8.96'), findsOneWidget);
    expect(find.textContaining('Re-import backups'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);
    expect(find.textContaining('Breaking changes'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('localizes the group titles but not the entries', (tester) async {
    final container = await pumpApp(tester, locale: const Locale('zh', 'CN'));

    _serveRelease(_bodyWith(_payload));
    final shown = checkUpdate(container);
    await tester.pumpAndSettle();

    // Entry copy comes from the release payload and is English only; the group
    // headings still follow the app locale.
    expect(find.textContaining('新功能'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('falls back to the bullets of a release without a payload', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    _serveRelease(_bulletsOnly);
    final shown = checkUpdate(container);
    await tester.pumpAndSettle();

    expect(find.textContaining('- Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('stops reminding when an automatic check is dismissed', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    _serveRelease(_bodyWith(_payload));
    final shown = checkUpdate(container);
    await tester.pumpAndSettle();
    await tapCancel(tester);
    await shown;

    expect(container.read(appSettingProvider).autoCheckUpdate, isFalse);
  });

  testWidgets('on a remote, the automatic prompt opens on its confirm action', (
    tester,
  ) async {
    final resolve = resolveSelfUpdateAsset;
    resolveSelfUpdateAsset = () => null;
    addTearDown(() => resolveSelfUpdateAsset = resolve);
    // English labels stack in the test font, which puts confirm first anyway.
    final container = await pumpApp(
      tester,
      locale: const Locale('zh', 'CN'),
      remote: true,
    );

    _serveRelease(_bulletsOnly);
    final shown = checkUpdate(container);
    await tester.pumpAndSettle();

    expect(focusedButtonLabel(), currentAppLocalizations.goDownload);

    await tapCancel(tester);
    await shown;
  });

  group('the update check', () {
    const title = 'New version found';
    const noLongerRemind = "Don't remind me again";

    UpdateState stateOf(ProviderContainer container) =>
        container.read(appUpdateStateProvider);

    testWidgets('moves from checking to prompted and back to idle', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final gate = Completer<void>();
      final feed = _serveRelease(_bulletsOnly, gate: gate.future);

      final shown = checkUpdate(container);

      expect(stateOf(container), isA<UpdateChecking>());

      gate.complete();
      await tester.pumpAndSettle();

      expect(stateOf(container), isA<UpdatePrompted>());
      expect(find.text(title), findsOneWidget);
      expect(
        await checkUpdate(container, user: true),
        UpdateCheckOutcome.settled,
      );
      expect(feed.requests, 1);

      await tapCancel(tester);
      await shown;

      expect(stateOf(container), isA<UpdateIdle>());
    });

    testWidgets('serves checks that overlap with one request and one prompt', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final gate = Completer<void>();
      final feed = _serveRelease(_bulletsOnly, gate: gate.future);

      final automatic = checkUpdate(container);
      final manual = checkUpdate(container, user: true);
      final again = checkUpdate(container, user: true);
      gate.complete();
      await tester.pumpAndSettle();

      expect(feed.requests, 1);
      expect(find.text(title), findsOneWidget);
      var answered = false;
      unawaited(again.then((_) => answered = true));
      await tester.pump();
      expect(answered, isTrue, reason: 'a second ask has nothing to wait for');

      await tapCancel(tester);
      expect(await automatic, UpdateCheckOutcome.settled);
      expect(await manual, UpdateCheckOutcome.settled);
    });

    testWidgets('prompts as the person asked when they join an automatic one', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final gate = Completer<void>();
      _serveRelease(_bulletsOnly, gate: gate.future);

      final shown = checkUpdate(container);
      unawaited(checkUpdate(container, user: true));
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text(title), findsOneWidget);
      expect(find.text(noLongerRemind), findsNothing);

      await tapCancel(tester);
      await shown;
      expect(container.read(appSettingProvider).autoCheckUpdate, isTrue);
    });

    testWidgets('prompts again for a check made after the prompt closed', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      _serveRelease(_bulletsOnly);

      final first = checkUpdate(container, user: true);
      await tester.pumpAndSettle();
      await tapCancel(tester);
      await first;
      final second = checkUpdate(container, user: true);
      await tester.pumpAndSettle();

      expect(find.text(title), findsOneWidget);

      await tapCancel(tester);
      await second;
    });

    testWidgets('leaves the network alone when automatic checks are off', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));
      final feed = _serveRelease(_bulletsOnly);

      expect(await checkUpdate(container), UpdateCheckOutcome.settled);
      await tester.pumpAndSettle();

      expect(feed.requests, 0);
      expect(find.text(title), findsNothing);
      expect(stateOf(container), isA<UpdateIdle>());
    });

    for (final download in <UpdateDownload>[
      const UpdateDownloading('v0.8.96'),
      const UpdateReady('v0.8.96', '/tmp/update'),
    ]) {
      testWidgets('shows a person the ${download.runtimeType} instead', (
        tester,
      ) async {
        final container = await pumpApp(tester);
        container.read(appUpdateStateProvider.notifier).value = download;
        final feed = _serveRelease(_bulletsOnly);

        expect(
          await checkUpdate(container, user: true),
          UpdateCheckOutcome.downloading,
        );
        expect(await checkUpdate(container), UpdateCheckOutcome.settled);
        await tester.pumpAndSettle();

        expect(feed.requests, 0);
        expect(find.text(title), findsNothing);
        expect(stateOf(container), same(download));
      });
    }
  });

  testWidgets(
    'a manual check of a current build says so and keeps the setting',
    (tester) async {
      final container = await pumpApp(tester);
      _serveRelease(_bulletsOnly, tag: 'v$_runningVersion');

      final shown = checkUpdate(container, user: true);
      await tester.pumpAndSettle();

      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('The app is already up to date'), findsOneWidget);

      await tapCancel(tester);
      await shown;
      expect(container.read(appSettingProvider).autoCheckUpdate, isTrue);
      expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
    },
  );

  testWidgets('a download test of a release without a tag settles', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final resolve = resolveSelfUpdateAsset;
    resolveSelfUpdateAsset = () => (
      os: ReleaseOs.android,
      arch: ReleaseArch.arm64,
      form: null,
      extension: 'apk',
    );
    addTearDown(() => resolveSelfUpdateAsset = resolve);
    _serveRelease(_bulletsOnly, tag: null);

    final test = container.read(updateActionProvider.notifier).testDownload();
    await tester.pumpAndSettle();
    await tapCancel(tester);
    await test;

    expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
    final feed = _serveRelease(_bulletsOnly);
    final shown = checkUpdate(container, user: true);
    await tester.pumpAndSettle();
    expect(feed.requests, 1);
    await tapCancel(tester);
    await shown;
  });

  testWidgets('a failed manual check reports the failure and settles', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final previous = request.dio.httpClientAdapter;
    request.dio.httpClientAdapter = _FailingAdapter();
    addTearDown(() => request.dio.httpClientAdapter = previous);

    final shown = checkUpdate(container, user: true);
    await tester.pumpAndSettle();

    expect(find.text('Check for updates'), findsOneWidget);

    await tapCancel(tester);
    await shown;
    expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
  });
}
