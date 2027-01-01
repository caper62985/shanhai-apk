import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/widgets/live_status.dart';
import 'package:fl_clash/views/dashboard/widgets/live_status_builtin.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AboutView extends ConsumerWidget {
  const AboutView({super.key});

  Future<void> _checkUpdate(BuildContext context, WidgetRef ref) async {
    const manifests = <String, String>{
      'android': 'https://724120.xyz/yunji/update-android.json',
      'macos': 'https://724120.xyz/yunji/update-mac.json',
      'windows': 'https://724120.xyz/yunji/update-windows.json',
    };
    final platform = Platform.isAndroid
        ? 'android'
        : Platform.isMacOS
        ? 'macos'
        : Platform.isWindows
        ? 'windows'
        : null;
    if (platform == null) {
      dialogs.showBanner('当前平台暂不支持官网更新检查。', level: BannerLevel.warning);
      return;
    }
    try {
      final response = await Dio().get<Map<String, dynamic>>(
        manifests[platform]!,
        options: Options(responseType: ResponseType.json),
      );
      final data = response.data;
      if (data == null) throw const FormatException('更新清单为空');
      final versionCode = int.tryParse(data['versionCode'].toString());
      final versionName = data['versionName']?.toString() ?? '';
      final downloadUrl = data['downloadUrl']?.toString() ?? '';
      final sha256 = data['sha256']?.toString() ?? '';
      final currentBuild = int.tryParse(globalState.packageInfo.buildNumber) ?? 0;
      final parsedDownloadUrl = Uri.tryParse(downloadUrl);
      if (versionCode == null || versionName.isEmpty ||
          parsedDownloadUrl == null ||
          (parsedDownloadUrl.scheme != 'https') || sha256.isEmpty) {
        throw const FormatException('更新清单字段不完整');
      }
      if (versionCode <= currentBuild) {
        if (context.mounted) {
          dialogs.showBanner('当前已是最新版本（${globalState.packageInfo.version}）。',
              level: BannerLevel.success);
        }
        return;
      }
      if (!context.mounted) return;
      final confirmed = await showFloatingDialog<bool>(
        context: context,
        child: AlertDialog(
          title: '发现云际新版本',
          child: Text('版本：$versionName\\nBuild：$versionCode\\nSHA-256：$sha256'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('稍后更新'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('前往下载'),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        await launchUrl(parsedDownloadUrl, mode: LaunchMode.externalApplication);
      }
    } catch (error) {
      if (context.mounted) {
        dialogs.showBanner('官网更新检查失败：$error', level: BannerLevel.error);
      }
    }
  }

  Widget _buildShanhaiStatement(BuildContext context) {
    final colorScheme = context.colorScheme;
    final paragraphStyle = AppTextStyle.subheadline
        .of(context)
        .copyWith(color: colorScheme.onSurfaceVariant, height: 1.6);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colorScheme),
        shape: AppShape.xl,
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '关于云际',
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
            const SizedBox(height: 16),
            for (final (title, content) in [
              (
                '软件说明',
                '云际是一款网络连接工具，提供配置管理、规则分流与流量转发等功能。节点及订阅服务由云际提供，具体服务内容以套餐说明为准。',
              ),
              ('使用须知', '请遵守所在国家或地区的法律法规。因违规使用本软件产生的相关后果，由使用者自行承担。'),
              ('开源声明', '本软件基于开源项目进行二次开发，并遵循 GPL-3.0 许可证。'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      style: AppTextStyle.headline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(content, style: paragraphStyle),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final isLoading = ref.watch(
      appUpdateStateProvider.select((state) => state is UpdateChecking),
    );
    final filledPrefixIcons = ListLeadingStyle.maybeOf(context)?.toneOf != null;
    final badgeRowHeight = filledPrefixIcons
        ? null
        : MeasureScope.of(
            context,
          ).listTwoLineRowHeight(ListTextScope.of(context));

    Widget buildLeading(Glyph glyph) {
      if (filledPrefixIcons) return GlyphIcon(glyph);
      return Builder(
        builder: (context) {
          final colorScheme = context.colorScheme;
          return DecoratedBox(
            decoration: ShapeDecoration(
              color: context.raisedSurfaceLevel.colorOf(colorScheme),
              shape: AppShape.md,
            ),
            child: SizedBox.square(
              dimension: 40,
              child: Center(
                child: GlyphIcon(
                  glyph,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      isLoading: isLoading,
      title: appLocalizations.about,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          _AboutHero(
            onCheckUpdate: () {
              _checkUpdate(context, ref);
            },
            onEnterDeveloperMode: () {
              ref
                  .read(appSettingProvider.notifier)
                  .update((state) => state.copyWith(developerMode: true));
              dialogs.showBanner(
                appLocalizations.developerModeEnableTip,
                level: BannerLevel.success,
              );
            },
          ),
          const SizedBox(height: 16),
          _buildShanhaiStatement(context),
          const SizedBox(height: 8),
          generateSection(
            title: appLocalizations.update,
            items: [
              ConfigToggleItem(
                leading: buildLeading(AppGlyphs.autoCheckUpdate),
                minHeight: badgeRowHeight,
                title: (l) => l.autoCheckUpdate,
                selector: appSettingProvider.select(
                  (state) => state.autoCheckUpdate,
                ),
                onChanged: (ref, value) => ref
                    .read(appSettingProvider.notifier)
                    .update((state) => state.copyWith(autoCheckUpdate: value)),
              ),
              ConfigOptionsItem<UpdateChannel>(
                leading: buildLeading(AppGlyphs.updateChannel),
                minHeight: badgeRowHeight,
                title: (l) => l.updateChannel,
                options: UpdateChannel.values,
                textBuilder: (channel) => channel.label,
                selector: appSettingProvider.select(
                  (state) => state.updateChannel,
                ),
                onChanged: (ref, value) => ref
                    .read(appSettingProvider.notifier)
                    .update((state) => state.copyWith(updateChannel: value)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AboutHero extends StatelessWidget {
  final VoidCallback onCheckUpdate;
  final VoidCallback onEnterDeveloperMode;

  const _AboutHero({
    required this.onCheckUpdate,
    required this.onEnterDeveloperMode,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final appLocalizations = context.appLocalizations;
    return Padding(
      padding: context.listInsets.page(top: infoSectionSpacing),
      child: Column(
        children: [
          _DeveloperModeDetector(
            onEnterDeveloperMode: onEnterDeveloperMode,
            child: Text(
              '云际',
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _Pill(
                label: installedVersionLabel(globalState.packageInfo.version),
                color: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
              ),
              _Pill(
                label: 'GPL-3.0',
                color: context.raisedSurfaceLevel.colorOf(colorScheme),
                foregroundColor: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              '云际提供配置管理、规则分流与流量转发等功能。',
              textAlign: TextAlign.center,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: colorScheme.onSurfaceVariant, height: 1.5),
            ),
          ),
          const SizedBox(height: 20),
          TonalButton(
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.sync,
            label: appLocalizations.checkUpdate,
            onPressed: onCheckUpdate,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final Color foregroundColor;

  const _Pill({
    required this.label,
    required this.color,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(color: color, shape: AppShape.full),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Text(
          label,
          style: AppTextStyle.caption1
              .of(context, emphasized: true)
              .copyWith(color: foregroundColor),
        ),
      ),
    );
  }
}

class _DeveloperModeDetector extends StatefulWidget {
  final Widget child;
  final VoidCallback onEnterDeveloperMode;

  const _DeveloperModeDetector({
    required this.child,
    required this.onEnterDeveloperMode,
  });

  @override
  State<_DeveloperModeDetector> createState() => _DeveloperModeDetectorState();
}

class _DeveloperModeDetectorState extends State<_DeveloperModeDetector> {
  int _counter = 0;
  Timer? _timer;

  void _handleTap() {
    _counter++;
    if (_counter >= 5) {
      widget.onEnterDeveloperMode();
      _resetCounter();
    } else {
      _timer?.cancel();
      _timer = Timer(const Duration(seconds: 1), _resetCounter);
    }
  }

  void _resetCounter() {
    _counter = 0;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(onTap: _handleTap, child: widget.child);
  }
}
