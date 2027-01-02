part of '../action.dart';

@Riverpod(keepAlive: true)
class UpdateAction extends _$UpdateAction with WidgetsBindingObserver {
  var _waitingForInstallPermission = false;
  CancelToken? _cancelToken;

  @override
  void build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_waitingForInstallPermission) {
      return;
    }
    _waitingForInstallPermission = false;
    final download = _state;
    final android = apkInstaller;
    if (download is UpdateReady && android != null) {
      unawaited(_resumeApkInstall(android, download));
    }
  }

  Future<void> _resumeApkInstall(App android, UpdateReady download) async {
    try {
      if (await android.canRequestPackageInstalls()) {
        await _installApk(android, download);
        return;
      }
    } catch (error) {
      _logInstallFailure(error);
    }
    _state = download;
    await _showUpdateFailure(
      download.tag,
      '尚未开启允许安装未知应用权限。开启权限后返回云际，会自动继续安装。',
      sourceUri: download.sourceUri,
      onRetry: () async {
        if (await android.canRequestPackageInstalls()) {
          await _installApk(android, download);
        } else {
          await install();
        }
      },
    );
  }

  UpdateState get _state => ref.read(appUpdateStateProvider);

  set _state(UpdateState value) =>
      ref.read(appUpdateStateProvider.notifier).value = value;

  /// The only way in: whatever is already going on answers it, so there is
  /// never a second request, prompt or download.
  Future<UpdateCheckOutcome> checkUpdate({bool user = false}) {
    switch (_state) {
      case UpdateChecking(user: final asked):
        if (user && !asked) {
          _state = const UpdateChecking(user: true);
        }
        return Future.value(UpdateCheckOutcome.settled);
      case UpdatePrompted():
        return Future.value(UpdateCheckOutcome.settled);
      case UpdateDownload():
        return Future.value(
          user ? UpdateCheckOutcome.downloading : UpdateCheckOutcome.settled,
        );
      case UpdateIdle():
        break;
    }
    if (!user && !ref.read(appSettingProvider).autoCheckUpdate) {
      return Future.value(UpdateCheckOutcome.settled);
    }
    _state = UpdateChecking(user: user);
    return _check();
  }

  Future<UpdateCheckOutcome> _check() async {
    UpdateManifest? manifest;
    try {
      manifest = await request.checkForUpdate(
        installedVersionCode:
            int.tryParse(globalState.packageInfo.buildNumber) ?? 0,
      );
    } catch (error) {
      commonPrint.log(
        'checkForUpdate failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      if (_askedByUser) {
        _report(currentAppLocalizations.checkUpdate, error);
      }
      _state = const UpdateIdle();
      return UpdateCheckOutcome.settled;
    }
    if (manifest == null) {
      if (_askedByUser) {
        unawaited(
          dialogs.showAlert(
            title: currentAppLocalizations.checkUpdate,
            message: const TextSpan(text: '已是最新版'),
          ),
        );
      }
      _state = const UpdateIdle();
      return UpdateCheckOutcome.settled;
    }
    return _prompt(manifest);
  }

  bool get _askedByUser => switch (_state) {
    UpdateChecking(:final user) => user,
    _ => false,
  };

  Future<UpdateCheckOutcome> _prompt(UpdateManifest manifest) async {
    final user = _askedByUser;
    final tag = manifest.versionName;
    final asset = selfUpdateAsset;
    final canInstall = switch (asset?.os) {
      ReleaseOs.android => true,
      ReleaseOs.macos => macosAppUpdate?.canReplace == true,
      ReleaseOs.windows => manifest.apkUrl.path.toLowerCase().endsWith('.exe'),
      _ => false,
    };
    _state = const UpdatePrompted();
    bool? accepted;
    try {
      accepted = await _ask(
        title: '发现云际新版本',
        message: _releaseSpan(
          globalState.navigatorKey.currentContext!,
          tag,
          manifest.body,
        ),
        confirmText: canInstall ? '立即更新' : currentAppLocalizations.goDownload,
        cancelText: user ? null : currentAppLocalizations.noLongerRemind,
      );
    } finally {
      _state = const UpdateIdle();
    }
    if (accepted == true) {
      if (!canInstall) {
        _openUpdateUrl(manifest.apkUrl);
      } else {
        unawaited(_download(manifest));
      }
    } else if (!user && accepted == false) {
      ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));
    }
    return UpdateCheckOutcome.settled;
  }

  String _updateErrorMessage(Object error) {
    if (error is DioException) {
      if (error.error is HandshakeException ||
          error.error?.toString().toLowerCase().contains('handshake') == true) {
        return 'TLS 握手中断，请检查网络连接后重试。';
      }
      final status = error.response?.statusCode;
      if (status != null) return '服务器请求失败（HTTP $status），请稍后重试。';
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '连接超时，请检查网络后重试。',
        DioExceptionType.badCertificate => '服务器 TLS 证书验证失败，请检查系统时间或网络环境。',
        DioExceptionType.connectionError => '网络连接失败，请检查直连网络或代理后重试。',
        _ => '更新请求失败，请检查网络后重试。',
      };
    }
    if (error is HandshakeException) {
      return 'TLS 握手失败，请检查网络连接后重试。';
    }
    if (error is SocketException) {
      return '网络连接失败，请检查网络后重试。';
    }
    return userFacingErrorMessage(error, currentAppLocalizations);
  }

  void _report(String title, Object error) {
    unawaited(
      dialogs.showAlert(
        title: title,
        message: TextSpan(text: _updateErrorMessage(error)),
      ),
    );
  }

  /// Downloads the hosted APK even when it is not newer.
  Future<void> testDownload() async {
    final asset = selfUpdateAsset;
    if (asset?.os != ReleaseOs.android || _state is! UpdateIdle) return;
    _state = const UpdateChecking(user: true);
    late final UpdateManifest manifest;
    try {
      manifest = await request.fetchUpdateManifest();
    } catch (error) {
      commonPrint.log(
        'update download test failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      _report(currentAppLocalizations.updateDownloadTest, error);
      _state = const UpdateIdle();
      return;
    }
    unawaited(_download(manifest));
  }

  TextSpan _releaseSpan(BuildContext context, String tagName, String? body) {
    final version = parseReleaseChangelog(body);
    return TextSpan(
      text: '$tagName \n',
      style: AppTextStyle.title2.of(context),
      children: version == null
          ? [
              TextSpan(text: '\n', style: AppTextStyle.subheadline.of(context)),
              for (final submit in parseReleaseBody(body))
                TextSpan(
                  text: '- $submit \n',
                  style: AppTextStyle.subheadline.of(context),
                ),
            ]
          : _changelogSpans(context, version),
    );
  }

  List<TextSpan> _changelogSpans(
    BuildContext context,
    ChangelogVersion version,
  ) {
    return [
      for (final group in version.visibleGroups) ...[
        TextSpan(
          text:
              '\n${changelogGroupTitle(currentAppLocalizations, group.type)}\n',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .copyWith(
                color: group.type == ChangelogType.breaking
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
              ),
        ),
        for (final entry in group.entries)
          TextSpan(
            text: '• ${entry.text}\n',
            style: AppTextStyle.subheadline.of(context),
          ),
      ],
    ];
  }

  Future<void> _openHostedUpdate() async {
    try {
      _openUpdateUrl((await request.fetchUpdateManifest()).apkUrl);
    } catch (error) {
      commonPrint.log(
        'update manifest fallback failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      _openUpdateUrl(Uri.parse(shanhaiUpdateManifestUrl));
    }
  }

  /// Called only from `Idle`, or from the test fetch that holds `Checking`.
  Future<void> _download(UpdateManifest manifest) async {
    final tag = manifest.versionName;
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    _state = UpdateDownloading(tag, sourceUri: manifest.apkUrl);
    dialogs.showBanner(currentAppLocalizations.updateDownloadStarted);
    try {
      final directory = await appPath.updateDirPath;
      await clearUpdateDownloads();
      await Directory(directory).create(recursive: true);
      var shown = 0;
      final path = await request.downloadManifestApk(
        manifest: manifest,
        directory: directory,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          // Every chunk would otherwise rebuild the status on its own frame.
          final step = total > 0 ? total / 100 : 1 << 20;
          if (received - shown < step && received != total) return;
          shown = received;
          _state = UpdateDownloading(
            tag,
            sourceUri: manifest.apkUrl,
            received: received,
            total: total,
          );
        },
      );
      final ready = switch (macosAppUpdate) {
        final macos? => await macos.stage(path, directory),
        null => path,
      };
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      final download = UpdateReady(tag, ready, sourceUri: manifest.apkUrl);
      _state = download;
      if (apkInstaller case final android?) {
        // Download and SHA-256 verification are complete: open Android's
        // package installer immediately, retaining the APK if permission is needed.
        await _installApk(android, download);
      } else if (macosAppUpdate case final macos?) {
        // Stage the matching architecture bundle, replace /Applications and relaunch.
        await _installMacosUpdate(macos, download);
      } else {
        dialogs.showBanner(
          currentAppLocalizations.updateReadyTip,
          level: BannerLevel.success,
          onTap: () => unawaited(install()),
        );
      }
    } catch (error) {
      _state = const UpdateIdle();
      await clearUpdateDownloads();
      if (error is DioException && CancelToken.isCancel(error)) {
        return;
      }
      if (error is ReleaseFileMissingException) {
        await _showUpdateFailure(
          tag,
          '更新文件不存在：${error.name}。请检查发布文件后重试。',
          sourceUri: manifest.apkUrl,
          onRetry: () => _download(manifest),
        );
        return;
      }
      commonPrint.log(
        'Update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        tag,
        '下载或校验失败：${_updateErrorMessage(error)}',
        sourceUri: manifest.apkUrl,
        onRetry: () => _download(manifest),
      );
    } finally {
      if (identical(_cancelToken, cancelToken)) {
        _cancelToken = null;
      }
    }
  }

  void cancelDownload() {
    _cancelToken?.cancel();
  }

  Future<void> discard() async {
    if (_state is! UpdateReady) return;
    _state = const UpdateIdle();
    await clearUpdateDownloads();
  }

  Future<void> install() async {
    final download = _state;
    if (download is! UpdateReady) return;
    if (apkInstaller case final android?) {
      await _installApk(android, download);
      return;
    }
    if (macosAppUpdate case final macos?) {
      await _installMacosUpdate(macos, download);
      return;
    }
    if (windows case final win?) {
      final exitCode = await win.runas(
        download.path,
        windowsUpdateArguments(pid),
      );
      if (exitCode != null) {
        await ref.read(systemActionProvider.notifier).handleExit();
      } else {
        await _showUpdateFailure(
          download.tag,
          currentAppLocalizations.updateInstallFailed,
        );
      }
    }
  }

  /// Holds [download] until it is settled. `Prompted` turns away checks,
  /// downloads, installs and discards in the meantime.
  Future<void> _installApk(App android, UpdateReady download) async {
    _state = const UpdatePrompted();
    if (!await _mayInstallApk(
      android,
      download.tag,
      sourceUri: download.sourceUri,
    )) {
      _state = download;
      return;
    }
    var failed = false;
    try {
      final status = await android.installPackage(download.path);
      if (packageInstallAborted(status)) {
        _state = download;
        return;
      }
      failed = status != null && packageInstallFailed(status);
    } catch (error) {
      _logInstallFailure(error);
      failed = true;
    }
    await clearUpdateDownloads();
    _state = const UpdateIdle();
    if (failed) {
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
        sourceUri: download.sourceUri,
      );
    }
  }

  Future<bool> _mayInstallApk(App android, String tag, {Uri? sourceUri}) async {
    try {
      if (await android.canRequestPackageInstalls()) return true;
      final open = await _ask(
        title: currentAppLocalizations.updateInstallPermissionRequired,
        message: TextSpan(
          text: currentAppLocalizations.updateInstallPermissionDesc,
        ),
        confirmText: currentAppLocalizations.openSettings,
      );
      if (open != true) return false;
      _waitingForInstallPermission = true;
      final opened = await android.openInstallPermissionSettings();
      if (!opened) {
        _waitingForInstallPermission = false;
        throw PlatformException(
          code: 'INSTALL_PERMISSION_SETTINGS_UNAVAILABLE',
          message: '无法打开允许安装未知应用设置页',
        );
      }
      return false;
    } catch (error) {
      _waitingForInstallPermission = false;
      _logInstallFailure(error);
      unawaited(
        _showUpdateFailure(
          tag,
          '无法打开安装权限设置：${error is PlatformException ? error.message ?? error.code : error.runtimeType}',
          sourceUri: sourceUri,
        ),
      );
      return false;
    }
  }

  void _logInstallFailure(Object error) {
    commonPrint.log(
      'Update install failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }

  Future<void> _installMacosUpdate(
    MacosAppUpdate macos,
    UpdateReady download,
  ) async {
    try {
      final started = await macos.install(
        staged: download.path,
        tag: download.tag,
        marker: await macosInstallFailurePath,
      );
      if (!started) return;
    } catch (error) {
      _logInstallFailure(error);
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
      return;
    }
    await ref.read(systemActionProvider.notifier).handleExit();
  }

  /// Clears what an earlier update left behind and reports a macOS install
  /// that could not finish after the app quit.
  Future<void> settle() async {
    final failure = system.isMacOS
        ? await takeMacosInstallFailure(await macosInstallFailurePath)
        : null;
    await clearUpdateDownloads();
    if (failure == null) return;
    commonPrint.log(
      'Update install failed: ${failure.reason}',
      logLevel: LogLevel.warning,
    );
    await _showUpdateFailure(
      failure.tag,
      currentAppLocalizations.updateInstallFailed,
    );
  }

  Future<void> _showUpdateFailure(
    String tag,
    String message, {
    Uri? sourceUri,
    Future<void> Function()? onRetry,
  }) async {
    final res = await _ask(
      title: '云际更新失败',
      message: TextSpan(text: message),
      confirmText: onRetry == null ? currentAppLocalizations.goDownload : '重试下载',
    );
    if (res == true) {
      if (onRetry != null) {
        await onRetry();
      } else if (sourceUri case final uri?) {
        _openUpdateUrl(uri);
      } else {
        unawaited(_openHostedUpdate());
      }
    }
  }

  void _openUpdateUrl(Uri uri) {
    unawaited(openUpdateUrl(uri));
  }

  /// On a remote, opens on confirm: cancel on an automatic check stops checks.
  Future<bool?> _ask({
    required String title,
    required InlineSpan message,
    required String confirmText,
    String? cancelText,
  }) {
    return dialogs.showMessage(
      title: title,
      message: message,
      confirmText: confirmText,
      cancelText: cancelText,
      autofocusConfirm: true,
    );
  }
}
