import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/shanhai/shanhai.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:flutter/widgets.dart' show BuildContext;

class Navigation implements NavigationPort {
  static Navigation? _instance;

  @override
  List<NavigationItem> getItems({
    bool openLogs = false,
    bool hasProxies = false,
    bool capturing = false,
    bool trafficStatistics = false,
  }) {
    return [
      NavigationItem(
        glyph: AppGlyphs.dashboard,
        label: PageLabel.dashboard,
        builder: (_) => const ShanhaiHome(),
      ),
      if (capturing)
        NavigationItem(
          glyph: AppGlyphs.requests,
          label: PageLabel.requests,
          builder: (_) => const RequestsView(),
          modes: const [NavigationItemMode.desktop, NavigationItemMode.mobile],
        ),
      NavigationItem(
        glyph: AppGlyphs.proxies,
        label: PageLabel.proxies,
        builder: (_) => const ShanhaiNodes(),
      ),
      NavigationItem(
        glyph: AppGlyphs.profiles,
        label: PageLabel.profiles,
        builder: (_) => const ShanhaiMine(),
      ),
      if (!capturing)
        NavigationItem(
          glyph: AppGlyphs.requests,
          label: PageLabel.requests,
          builder: (_) => const RequestsView(),
          modes: const [NavigationItemMode.desktop, NavigationItemMode.moreFull],
        ),
      if (openLogs)
        NavigationItem(
          glyph: AppGlyphs.logs,
          label: PageLabel.logs,
          builder: (_) => const LogsView(),
          modes: const [NavigationItemMode.desktop, NavigationItemMode.more],
        ),
      NavigationItem(
        glyph: AppGlyphs.dataUsage,
        label: PageLabel.usage,
        builder: (_) => const UsageView(),
        modes: [
          if (trafficStatistics) NavigationItemMode.desktop,
          NavigationItemMode.more,
        ],
      ),
      NavigationItem(
        glyph: AppGlyphs.tools,
        label: PageLabel.tools,
        builder: (_) => const ToolsView(),
      ),
      NavigationItem(
        glyph: AppGlyphs.resources,
        label: PageLabel.resources,
        builder: (_) => const ShanhaiRules(),
        modes: const [NavigationItemMode.more],
      ),
    ];
  }

  @override
  Future<void> editProfile(BuildContext context, Profile profile) =>
      showEditProfile(context, profile);

  Navigation._internal();

  factory Navigation() {
    _instance ??= Navigation._internal();
    return _instance!;
  }
}

final navigation = Navigation();
