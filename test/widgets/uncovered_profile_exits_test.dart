import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/l10n_labels.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/config/rules.dart';
import 'package:fl_clash/views/config/scripts.dart';
import 'package:fl_clash/views/profiles/extend/added_rules.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/context_menu.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/module_reads.dart';
import '../helpers/test_app.dart';
import '../helpers/test_database_providers.dart';
import '../plugins/code_forge/support.dart';
import '../helpers/host_scaffold.dart';

class _PendingAdapter implements HttpClientAdapter {
  final response = Completer<ResponseBody>();
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests++;
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

class _TestScripts extends Scripts {
  _TestScripts(this.initial);

  final List<Script> initial;
  final orders = <(int, int)>[];

  @override
  Stream<List<Script>> build() => Stream.value(initial);

  @override
  void order(int oldIndex, int newIndex) {
    orders.add((oldIndex, newIndex));
  }
}

class _RecordingScriptsAction extends ScriptsAction {
  final updated = <Script>[];
  final attempts = <String>[];
  bool accept = false;

  @override
  Future<bool> save(String label, String text, {int? id, String? url}) async {
    attempts.add(label);
    return accept;
  }

  @override
  Future<void> updateScript(Script script) async {
    updated.add(script);
  }
}

Override _moduleNaming(String policy) =>
    enabledMitmModulesProvider.overrideWith(
      (_) async => [
        (
          module: MitmModule(
            id: 1,
            name: 'Sample',
            lastUpdateTime: DateTime(2026),
            order: 0,
          ),
          details: moduleDetails(
            '',
            moduleRead(
              rules: [
                moduleRule(1, 'DOMAIN,a.example', policy, builtin: false),
              ],
            ),
          ),
        ),
      ],
    );

void main() {
  setUpAll(() {
    // AboutView reads globalState.packageInfo, which only the real app bootstrap
    // populates.
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '0.0.0',
      buildNumber: '1',
    );
  });

  Future<void> openProxiesMenu(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byGlyph(AppGlyphs.more),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inMenu(Finder finder) =>
      find.descendant(of: find.byType(PopupMenu), matching: finder);

  group('the exits of a profile', () {
    Future<ProviderContainer> pumpExits(
      WidgetTester tester, {
      required Profile profile,
      List<Rule> own = const [],
      List<Rule> global = const [],
      List<int> disabled = const [],
      AsyncValue<ClashConfig> config = const AsyncData(addedRulesOutbounds),
      List<Override> overrides = const [],
    }) => pumpAddedRulesPage(
      tester,
      profile: profile,
      own: TestProfileRules(own),
      global: global,
      disabled: disabled,
      config: config,
      overrides: overrides,
    );

    Finder exitRow(String exit) => find
        .ancestor(of: find.text(exit), matching: find.byType(ListItem<dynamic>))
        .first;

    Finder inRow(String exit, String text) =>
        find.descendant(of: exitRow(exit), matching: find.text(text));

    testWidgets('lists each exit the rules in force go to, once, on default '
        'and where that goes', (tester) async {
      final l10n = currentAppLocalizations;
      await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [
          exitRule(1, 'Media'),
          exitRule(2, 'AI'),
          exitRule(3, 'Media'),
          Rule.parse('DOMAIN,plain.example,Final', id: 4),
        ],
        global: [exitRule(5, 'Media'), exitRule(6, 'Off')],
        disabled: [6],
      );

      expect(find.text(l10n.outboundExit), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ExitsSection),
          matching: find.byType(ListItem<dynamic>),
        ),
        findsNWidgets(2),
      );
      for (final exit in ['Media', 'AI']) {
        expect(inRow(exit, l10n.exitDefault), findsOneWidget);
        expect(inRow(exit, 'Final'), findsOneWidget);
      }
      expect(find.text('Off'), findsNothing);
      expect(tester.takeException(), null);
    });

    testWidgets('the TAILSCALE policy is valid only while Tailscale is on', (
      tester,
    ) async {
      final container = await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [Rule.parse('DOMAIN-SUFFIX,ts.net,TAILSCALE', id: 1)],
      );
      final invalid = find.byTooltip(currentAppLocalizations.tip);
      expect(invalid, findsOneWidget);

      container.read(tailscaleSettingProvider.notifier).value = const Tailscale(
        enable: true,
      );
      await tester.pump();
      expect(invalid, findsNothing);
    });

    testWidgets('an exit only a MITM module names is not listed', (
      tester,
    ) async {
      await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [exitRule(1, 'Media')],
        overrides: [_moduleNaming('Streaming')],
      );
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(ExitsSection),
          matching: find.byType(ListItem<dynamic>),
        ),
        findsOneWidget,
      );
      expect(find.text('Streaming'), findsNothing);
    });

    testWidgets('a profile with no exit shows no section', (tester) async {
      await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [Rule.parse('DOMAIN,plain.example,DIRECT', id: 1)],
      );

      expect(find.text(currentAppLocalizations.outboundExit), findsNothing);
    });

    testWidgets('the exits line up with the rows above them', (tester) async {
      await pumpExits(
        tester,
        profile: Profile.normal(),
        global: [exitRule(1, 'Media')],
      );

      final global = tester.getRect(
        exitRow(currentAppLocalizations.controlGlobalAddedRules),
      );
      final exit = tester.getRect(exitRow('Media'));
      expect(exit.left, global.left);
      expect(exit.right, global.right);
    });

    testWidgets('the global added rules row ends its count in a chevron at '
        'the margin, as an open row does', (tester) async {
      final global = currentAppLocalizations.controlGlobalAddedRules;
      await pumpExits(
        tester,
        profile: Profile.normal(),
        global: [exitRule(1, 'Media')],
      );

      final row = tester.getRect(exitRow(global));
      final chevron = tester.getRect(
        find.descendant(
          of: exitRow(global),
          matching: find.byGlyph(AppGlyphs.chevronForward),
        ),
      );
      final insets = tester.element(exitRow(global)).listInsets;
      expect(
        chevron.right,
        row.right - insets.trailing + ListItem.chevronInset,
      );
      expect(tester.getRect(find.text('1/1')).right, lessThan(chevron.left));
    });

    testWidgets('the global added rules row sits under the header as a first '
        'row does, and a section gap apart from the profile own rules', (
      tester,
    ) async {
      final global = currentAppLocalizations.controlGlobalAddedRules;
      await pumpExits(tester, profile: Profile.normal());

      expect(
        tester.getRect(exitRow(global)).top,
        tester.getRect(find.byType(ListHeader)).bottom,
      );

      await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [Rule.parse('DOMAIN,plain.example,DIRECT', id: 1)],
      );

      expect(
        tester.getRect(exitRow(global)).top,
        tester.getRect(find.byType(RuleItem)).bottom +
            tester.getSize(find.byType(ListSectionGap)).height,
      );
    });

    testWidgets('a group of its name is where a default exit goes, while a '
        'picked target holds until it is put back on default', (tester) async {
      final l10n = currentAppLocalizations;
      final container = await pumpExits(
        tester,
        profile: Profile.normal().copyWith(exitTargets: {'AI': 'HK'}),
        own: [exitRule(1, 'Media'), exitRule(2, 'AI')],
        config: const AsyncData(
          ClashConfig(
            proxies: [Proxy(name: 'HK', type: 'ss')],
            proxyGroups: [
              ProxyGroup(id: 1, name: 'Media', type: GroupType.Selector),
              ProxyGroup(id: 2, name: 'AI', type: GroupType.Selector),
            ],
          ),
        ),
      );

      expect(inRow('Media', l10n.exitDefault), findsOneWidget);
      expect(inRow('Media', 'Media'), findsNWidgets(2));
      expect(inRow('AI', 'HK'), findsOneWidget);
      expect(inRow('AI', l10n.exitDefault), findsNothing);

      await tester.tap(exitRow('AI'));
      await tester.pumpAndSettle();
      final sheet = find.byType(SelectionSheet<OutboundPick>);
      expect(
        find.descendant(of: sheet, matching: find.text(l10n.exitDefault)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: sheet, matching: find.text(l10n.exitDefault)),
      );
      await tester.pumpAndSettle();

      expect(container.read(profilesProvider).first.exitTargets, isEmpty);
      expect(inRow('AI', l10n.exitDefault), findsOneWidget);
      expect(inRow('AI', 'AI'), findsNWidgets(2));
      expect(tester.takeException(), null);
    });

    testWidgets('a picked target that is gone shows red and no fallback', (
      tester,
    ) async {
      await pumpExits(
        tester,
        profile: Profile.normal().copyWith(exitTargets: {'Media': 'Gone'}),
        own: [exitRule(1, 'Media')],
      );

      final gone = tester.element(find.text('Gone'));
      expect(
        tester.widget<Text>(find.text('Gone')).style?.color,
        gone.colorScheme.error,
      );
      expect(inRow('Media', 'Final'), findsNothing);
    });

    testWidgets('picks a target for an exit into the mapping', (tester) async {
      final container = await pumpExits(
        tester,
        profile: Profile.normal(),
        own: [exitRule(1, 'Media')],
      );

      await tester.tap(exitRow('Media'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectionSheet<OutboundPick>), findsOneWidget);
      await tester.tap(find.text('HK'));
      await tester.pumpAndSettle();

      expect(find.byType(SelectionSheet<OutboundPick>), findsNothing);
      expect(container.read(profilesProvider).first.exitTargets, {
        'Media': 'HK',
      });
      expect(inRow('Media', 'HK'), findsOneWidget);
      expect(tester.takeException(), null);
    });

    testWidgets('a script profile picks from the groups its script leaves', (
      tester,
    ) async {
      await pumpExits(
        tester,
        profile: Profile.normal().copyWith(scriptId: 7),
        own: [exitRule(1, 'Media')],
        config: const AsyncData(
          ClashConfig(
            proxyGroups: [
              ProxyGroup(id: 2, name: 'After', type: GroupType.URLTest),
            ],
          ),
        ),
      );
      await tester.tap(exitRow('Media'));
      await tester.pumpAndSettle();

      final sheet = find.byType(SelectionSheet<OutboundPick>);
      expect(
        find.descendant(of: sheet, matching: find.text('After')),
        findsOneWidget,
      );
      expect(tester.takeException(), null);
    });

    testWidgets('a script that fails leaves only default', (tester) async {
      final container = await pumpExits(
        tester,
        profile: Profile.normal().copyWith(
          scriptId: 7,
          exitTargets: {'Media': 'HK'},
        ),
        own: [exitRule(1, 'Media')],
        config: const AsyncError(
          MessageException('main is not a function'),
          StackTrace.empty,
        ),
      );
      final l10n = currentAppLocalizations;
      await tester.tap(exitRow('Media'));
      await tester.pumpAndSettle();

      expect(find.byType(SelectionSheet<OutboundPick>), findsNothing);
      expect(find.text(l10n.scriptFailed), findsOneWidget);
      await tester.tap(find.text(l10n.exitDefault).last);
      await tester.pumpAndSettle();
      expect(container.read(profilesProvider).first.exitTargets, isEmpty);
      expect(tester.takeException(), null);
    });
  });
}
