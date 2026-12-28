import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/shanhai/shanhai.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('navigation entries build the intended Shanhai and upstream pages', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );
    final items = navigation.getItems(
      openLogs: true,
      hasProxies: false,
      capturing: true,
      trafficStatistics: true,
    );
    final pages = {for (final item in items) item.label: item.builder(context)};
    expect(pages[PageLabel.dashboard], isA<ShanhaiHome>());
    expect(pages[PageLabel.proxies], isA<ShanhaiNodes>());
    expect(pages[PageLabel.profiles], isA<ShanhaiMine>());
    expect(pages[PageLabel.requests], isA<RequestsView>());
    expect(pages[PageLabel.logs], isA<LogsView>());
    expect(pages[PageLabel.usage], isA<UsageView>());
    expect(pages[PageLabel.tools], isA<ToolsView>());
    expect(pages[PageLabel.resources], isA<ShanhaiRules>());
    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
  });

  List<NavigationItem> itemsFor({
    bool openLogs = true,
    bool capturing = false,
    bool trafficStatistics = true,
  }) => navigation.getItems(
    openLogs: openLogs,
    hasProxies: false,
    capturing: capturing,
    trafficStatistics: trafficStatistics,
  );

  List<PageLabel> labelsFor(NavigationItemMode mode, {bool capturing = false}) => [
    for (final item in itemsFor(capturing: capturing))
      if (item.modes.contains(mode)) item.label,
  ];

  test('desktop and mobile entries use their actual navigation modes', () {
    expect(labelsFor(NavigationItemMode.desktop), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.requests,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.mobile), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.desktop, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
  });

  test('More and MoreFull flags describe More eligibility, not device bars', () {
    NavigationItem item(PageLabel label, {bool capturing = false}) =>
        itemsFor(capturing: capturing).singleWhere((item) => item.label == label);

    expect(item(PageLabel.requests).modes, [
      NavigationItemMode.desktop,
      NavigationItemMode.moreFull,
    ]);
    expect(item(PageLabel.requests, capturing: true).modes, [
      NavigationItemMode.desktop,
      NavigationItemMode.mobile,
    ]);
    expect(item(PageLabel.logs).modes, [
      NavigationItemMode.desktop,
      NavigationItemMode.more,
    ]);
    expect(item(PageLabel.resources).modes, [NavigationItemMode.more]);
    expect(item(PageLabel.proxies).modes, [
      NavigationItemMode.mobile,
      NavigationItemMode.desktop,
    ]);
    expect(item(PageLabel.proxies).modes, isNotEmpty);
  });

  test('logs and usage honor their settings without losing More eligibility', () {
    expect(itemsFor(openLogs: false).map((item) => item.label),
        isNot(contains(PageLabel.logs)));
    expect(
      itemsFor(trafficStatistics: false)
          .singleWhere((item) => item.label == PageLabel.usage)
          .modes,
      [NavigationItemMode.more],
    );
    expect(
      itemsFor(trafficStatistics: true)
          .singleWhere((item) => item.label == PageLabel.usage)
          .modes,
      [NavigationItemMode.desktop, NavigationItemMode.more],
    );
  });
}
