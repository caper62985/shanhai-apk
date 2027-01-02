import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/headers.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/common/string.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' show basename, join;

class Request {
  static const _releasesPerPage = 100;
  static const _releasePages = 5;

  late final Dio dio;
  late final Dio _clashDio;

  /// Refuses an untrusted certificate even with the certificate check turned
  /// off, because what it fetches is installed, on Windows as administrator.
  @visibleForTesting
  late final Dio releaseDio;
  late final Dio _directUpdateDio = Dio(
    BaseOptions(headers: {'User-Agent': browserUa}),
  )..httpClientAdapter = _OverridesAwareAdapter(_directUpdateClient);
  late final Dio _updateProxyDio = Dio(
    BaseOptions(headers: {'User-Agent': browserUa}),
  )..httpClientAdapter = _OverridesAwareAdapter(_proxyFallbackClient);

  String Function(Uri uri)? _proxyFor;
  String Function()? _userAgent;

  void attach({
    required String Function(Uri uri) proxyFor,
    required String Function() userAgent,
  }) {
    _proxyFor = proxyFor;
    _userAgent = userAgent;
  }

  Request() {
    dio = Dio(BaseOptions(headers: {'User-Agent': browserUa}));
    dio.httpClientAdapter = _OverridesAwareAdapter(_verifyingClient);
    _clashDio = Dio();
    _clashDio.httpClientAdapter = _newSubscriptionAdapter();
    releaseDio = Dio(BaseOptions(headers: {'User-Agent': browserUa}));
    releaseDio.httpClientAdapter = _OverridesAwareAdapter(_verifyingClient);
  }

  HttpClientAdapter _newSubscriptionAdapter() => _OverridesAwareAdapter(() {
    final client = HttpClient();
    client.findProxy = (Uri uri) {
      if (_userAgent case final userAgent?) {
        client.userAgent = userAgent();
      }
      return _findProxy(uri);
    };
    return client;
  });

  HttpClient _verifyingClient() => HttpClient()
    ..badCertificateCallback = ((_, _, _) => false)
    ..findProxy = _findProxy;

  HttpClient _directUpdateClient() => HttpClient()
    ..badCertificateCallback = ((_, _, _) => false)
    ..findProxy = (_) => 'DIRECT';

  HttpClient _proxyFallbackClient() => HttpClient()
    ..badCertificateCallback = ((_, _, _) => false)
    // Ask the active proxy provider for its local proxy endpoint using a
    // neutral host, so the update-domain DIRECT rule does not disable retry.
    ..findProxy = (_) =>
        _proxyFor?.call(Uri.https('proxy-fallback.invalid')) ?? 'DIRECT';

  String _findProxy(Uri uri) => _proxyFor?.call(uri) ?? 'DIRECT';

  Future<Response<T>> _download<T>(String url, ResponseType responseType) {
    final target = downloadTarget(url);
    final cancelToken = CancelToken();
    return _clashDio
        .getUri<T>(
          target.uri,
          options: Options(
            responseType: responseType,
            headers: {
              ...target.headers,
              HttpHeaders.cacheControlHeader: 'no-cache, no-store, max-age=0',
              HttpHeaders.pragmaHeader: 'no-cache',
            },
          ),
          cancelToken: cancelToken,
          onReceiveProgress: (received, total) {
            if (received > maxSubscriptionDownloadBytes ||
                total > maxSubscriptionDownloadBytes) {
              cancelToken.cancel('response exceeds download size limit');
            }
          },
        )
        .timeout(
          downloadTimeoutDuration,
          onTimeout: () {
            cancelToken.cancel();
            throw DioException.receiveTimeout(
              timeout: downloadTimeoutDuration,
              requestOptions: RequestOptions(path: url),
            );
          },
        );
  }

  Future<Response<Uint8List>> getFileResponseForUrl(String url) async {
    final target = downloadTarget(url);
    if (Platform.isAndroid &&
        (target.uri.scheme == 'https' || target.uri.scheme == 'http')) {
      final headers = <String, String>{
        for (final entry in target.headers.entries)
          entry.key: entry.value.toString(),
        if (_userAgent case final userAgent?) HttpHeaders.userAgentHeader: userAgent(),
        HttpHeaders.cacheControlHeader: 'no-cache, no-store, max-age=0',
        HttpHeaders.pragmaHeader: 'no-cache',
      };
      final direct = await Service().directHttp(
        target.uri.toString(),
        headers: headers,
        allowInsecure: target.uri.scheme == 'http',
        followRedirects: true,
      );
      if (direct == null) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          message: '直连订阅请求没有返回结果',
        );
      }
      final status = (direct['statusCode'] as num?)?.toInt() ?? 0;
      final body = direct['body']?.toString() ?? '';
      final bytes = Uint8List.fromList(utf8.encode(body));
      if (bytes.length > maxSubscriptionDownloadBytes) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          message: '直连订阅响应超过大小限制',
        );
      }
      final rawHeaders = direct['headers'];
      final responseHeaders = <String, List<String>>{};
      if (rawHeaders is Map) {
        for (final entry in rawHeaders.entries) {
          if (entry.key != null && entry.value != null) {
            responseHeaders[entry.key.toString()] = [entry.value.toString()];
          }
        }
      }
      final response = Response<Uint8List>(
        requestOptions: RequestOptions(path: url),
        data: bytes,
        statusCode: status,
        headers: Headers.fromMap(responseHeaders),
      );
      if (status < 200 || status >= 300) {
        throw DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
          message: '直连订阅请求失败（HTTP $status）',
        );
      }
      return response;
    }
    return _download<Uint8List>(url, ResponseType.bytes);
  }

  Future<Response<String>> getTextResponseForUrl(String url) async {
    try {
      return await _download<String>(url, ResponseType.plain);
    } catch (e) {
      commonPrint.log(
        'getTextResponseForUrl error ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
      rethrow;
    }
  }

  Future<UpdateManifest> fetchUpdateManifest() async {
    // Android's native socket bypasses VPN routing entirely.
    if (Platform.isAndroid) {
      try {
        final direct = await Service().directHttp(
          shanhaiUpdateManifestUrl,
          headers: const {
            HttpHeaders.acceptHeader: 'application/json',
            HttpHeaders.cacheControlHeader: 'no-cache',
          },
          followRedirects: true,
        );
        final status = (direct?['statusCode'] as num?)?.toInt() ?? 0;
        final body = direct?['body']?.toString() ?? '';
        if (status >= 200 && status < 300 && body.isNotEmpty) {
          return UpdateManifest.fromJson(jsonDecode(body));
        }
        throw HttpException('HTTP $status');
      } catch (error) {
        commonPrint.log(
          'Native direct update check failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    }

    // The update host is DIRECT in the routing table. This first request is
    // therefore direct on desktop too. Only after it fails do we explicitly
    // retry through the currently running local proxy.
    try {
      final response = await _directUpdateDio.get<Map<String, dynamic>>(
        shanhaiUpdateManifestUrl,
        options: Options(responseType: ResponseType.json),
      );
      return UpdateManifest.fromJson(response.data);
    } catch (directError) {
      commonPrint.log(
        'Direct update manifest request failed; retrying through active proxy: '
        '${compactError(directError)}',
        logLevel: LogLevel.warning,
      );
      final response = await _updateProxyDio.get<Map<String, dynamic>>(
        shanhaiUpdateManifestUrl,
        options: Options(responseType: ResponseType.json),
      );
      return UpdateManifest.fromJson(response.data);
    }
  }

  /// Null when the hosted manifest is not newer than the installed APK.
  Future<UpdateManifest?> checkForUpdate({
    required int installedVersionCode,
  }) async {
    final manifest = await fetchUpdateManifest();
    return manifest.versionCode > installedVersionCode ? manifest : null;
  }

  Future<Map<String, dynamic>> newestRelease(UpdateChannel channel) {
    return switch (channel) {
      UpdateChannel.stable => latestRelease(),
      UpdateChannel.pre => newestOfAllReleases(),
    };
  }

  /// `releases/latest` never names a prerelease, so this reads the list. The
  /// feed answers without the hourly API quota but carries no release body,
  /// and holds only GitHub's ten newest entries, so each can be probed.
  Future<Map<String, dynamic>> newestOfAllReleases() async {
    try {
      for (var page = 1; page <= _releasePages; page++) {
        final response = await dio.get<List<dynamic>>(
          'https://api.github.com/repos/$repository/releases',
          queryParameters: {'per_page': _releasesPerPage, 'page': page},
          options: Options(responseType: ResponseType.json),
        );
        final listed = response.data!;
        final releases = {
          for (final release in listed)
            if (release case {'draft': false, 'tag_name': final String tag})
              tag: release as Map<String, dynamic>,
        };
        for (final tag in _candidates(releases.keys)) {
          if (releases[tag] case {
            'assets': final List<dynamic> assets,
          } when _namesChecksums(assets, tag)) {
            return releases[tag]!;
          }
        }
        if (listed.length < _releasesPerPage) {
          break;
        }
      }
      throw const FormatException('No release in the list');
    } on DioException catch (error) {
      commonPrint.log(
        'release list API failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    final response = await dio.get<String>(
      'https://github.com/$repository/releases.atom',
      options: Options(responseType: ResponseType.plain),
    );
    for (final tag in _candidates(releaseTagsOfFeed(response.data ?? ''))) {
      if (await _hasChecksums(tag)) return {'tag_name': tag};
    }
    throw const FormatException('No release in the feed');
  }

  Iterable<String> _candidates(Iterable<String> tags) =>
      releaseTagsNewestFirst(tags).where(namesReleaseFiles);

  bool _namesChecksums(List<dynamic> assets, String tag) {
    final name = updateChecksumsName(tag);
    return assets.any((asset) => asset is Map && asset['name'] == name);
  }

  /// The feed lists bare tags too, such as one whose release is still building.
  Future<bool> _hasChecksums(String tag) async {
    try {
      await dio.headUri<void>(
        releaseAssetUri(tag, updateChecksumsName(tag)),
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      return true;
    } on DioException catch (error) {
      if (error.response?.statusCode == HttpStatus.notFound) return false;
      rethrow;
    }
  }

  /// The release page redirect still answers once the hourly API quota is spent.
  Future<Map<String, dynamic>> latestRelease() async {
    try {
      final response = await dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repository/releases/latest',
        options: Options(responseType: ResponseType.json),
      );
      return response.data!;
    } on DioException catch (error) {
      commonPrint.log(
        'latest release API failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    final response = await dio.get<void>(
      'https://github.com/$repository/releases/latest',
      options: Options(
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final location = response.headers.firstValue(HttpHeaders.locationHeader);
    final segments = Uri.tryParse(location ?? '')?.pathSegments ?? const [];
    final tagIndex = segments.indexOf('tag') + 1;
    if (tagIndex == 0 || tagIndex >= segments.length) {
      throw FormatException('No release tag in the redirect', location);
    }
    return {'tag_name': segments[tagIndex]};
  }

  Future<String> downloadManifestApk({
    required UpdateManifest manifest,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final name = basename(manifest.apkUrl.path);
    if (name.isEmpty || name == '.' || name == '..') {
      throw const FormatException('Update manifest apkUrl has no file name');
    }
    final path = join(directory, name);
    await _releaseFile(name, () async {
      try {
        if (app case final android?) {
          // Android's DownloadManager-backed native transfer is direct.
          await android.downloadFile(
            manifest.apkUrl,
            path,
            title: name,
            onReceiveProgress: onReceiveProgress ?? (_, _) {},
            cancelToken: cancelToken ?? CancelToken(),
          );
        } else {
          // On macOS/Windows, the update host's routing rule sends this first
          // request directly; a failed request is retried through the local proxy.
          await _directUpdateDio.downloadUri(
            manifest.apkUrl,
            path,
            onReceiveProgress: onReceiveProgress,
            cancelToken: cancelToken,
          );
        }
      } catch (directError) {
        if (cancelToken?.isCancelled == true) rethrow;
        commonPrint.log(
          'Direct update download failed; retrying through active proxy: '
          '${compactError(directError)}',
          logLevel: LogLevel.warning,
        );
        try {
          final partial = File(path);
          if (await partial.exists()) await partial.delete();
        } on FileSystemException {
          // The proxy retry will report a useful error if cleanup is denied.
        }
        await _updateProxyDio.downloadUri(
          manifest.apkUrl,
          path,
          onReceiveProgress: onReceiveProgress,
          cancelToken: cancelToken,
        );
      }
    });
    final expected = manifest.sha256;
    if (expected == null) {
      await File(path).delete();
      throw const FormatException('更新清单缺少 SHA-256，已拒绝安装');
    }
    if (await fileSha256(path) != expected) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // The caller clears the update directory after reporting the error.
      }
      throw ReleaseNotVerifiedException(name);
    }
    return path;
  }

  Future<String> downloadVerifiedRelease({
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final checksums = updateChecksumsName(tag);
    final sums = await _releaseFile(
      checksums,
      () => releaseDio.getUri<String>(
        releaseAssetUri(tag, checksums),
        options: Options(responseType: ResponseType.plain),
        cancelToken: cancelToken,
      ),
    );
    final expected = releaseChecksum(sums.data ?? '', name);
    if (expected == null) {
      throw ReleaseFileMissingException(name);
    }
    final path = join(directory, name);
    final uri = releaseAssetUri(tag, name);
    await _releaseFile(name, () async {
      if (app case final android?) {
        await android.downloadFile(
          uri,
          path,
          title: name,
          onReceiveProgress: onReceiveProgress ?? (_, _) {},
          cancelToken: cancelToken ?? CancelToken(),
        );
      } else {
        await releaseDio.downloadUri(
          uri,
          path,
          onReceiveProgress: onReceiveProgress,
          cancelToken: cancelToken,
        );
      }
    });
    if (await fileSha256(path) != expected) {
      throw ReleaseNotVerifiedException(name);
    }
    return path;
  }
}

// DownloadManager reports an HTTP failure by its status code.
Future<T> _releaseFile<T>(String name, Future<T> Function() fetch) async {
  try {
    return await fetch();
  } on DioException catch (error) {
    if (error.response?.statusCode == HttpStatus.notFound) {
      throw ReleaseFileMissingException(name);
    }
    rethrow;
  } on SystemDownloadException catch (error) {
    if (error.reason == HttpStatus.notFound) {
      throw ReleaseFileMissingException(name);
    }
    rethrow;
  }
}

final request = Request();

class _OverridesAwareAdapter implements HttpClientAdapter {
  _OverridesAwareAdapter([this._createHttpClient]);

  final HttpClient Function()? _createHttpClient;
  HttpOverrides? _overrides;
  IOHttpClientAdapter? _inner;
  var _closed = false;

  IOHttpClientAdapter _adapter() {
    final current = HttpOverrides.current;
    final existing = _inner;
    if (existing != null && identical(_overrides, current)) {
      return existing;
    }
    existing?.close();
    _overrides = current;
    return _inner = IOHttpClientAdapter(createHttpClient: _createHttpClient);
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (_closed) {
      throw StateError(
        "Can't establish connection after the adapter was closed.",
      );
    }
    return _adapter().fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {
    _closed = true;
    _inner?.close(force: force);
    _inner = null;
  }
}

final _feedLink = RegExp(r'<link\b[^>]*\bhref="([^"]+)"');

@visibleForTesting
Iterable<String> releaseTagsOfFeed(String feed) sync* {
  for (final match in _feedLink.allMatches(feed)) {
    final segments = Uri.tryParse(match[1]!)?.pathSegments ?? const [];
    final tagIndex = segments.indexOf('tag') + 1;
    if (tagIndex > 0 && tagIndex < segments.length) {
      yield segments[tagIndex];
    }
  }
}

const maxSubscriptionDownloadBytes = 128 * 1024 * 1024;

final class _DecompressionOverflow implements Exception {
  const _DecompressionOverflow();
}

final class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);

  Uint8List takeBytes() => _builder.takeBytes();

  @override
  void add(List<int> data) {
    if (_builder.length + data.length > maxBytes) {
      throw const _DecompressionOverflow();
    }
    _builder.add(data);
  }

  @override
  void close() {}
}

/// Some subscription servers send a gzip or zlib body without saying so in
/// Content-Encoding, which is the only signal dart:io decompresses on.
Uint8List decompressUnlabeled(Uint8List bytes) {
  final codec = switch (bytes) {
    [0x1f, 0x8b, ...] => gzip,
    [0x78, final flags, ...] when (0x78 << 8 | flags) % 31 == 0 => zlib,
    _ => null,
  };
  if (codec == null) {
    return bytes;
  }
  final sink = _BoundedBytesSink(maxSubscriptionDownloadBytes);
  try {
    codec.decoder.startChunkedConversion(sink)
      ..add(bytes)
      ..close();
    return sink.takeBytes();
  } on _DecompressionOverflow {
    throw const FormatException('Decompressed payload is too large');
  } on FormatException {
    return bytes;
  }
}

/// dart:io turns [Uri.userInfo] into Basic credentials still percent-encoded.
@visibleForTesting
({Uri uri, Map<String, Object> headers}) downloadTarget(String url) {
  final uri = url.webUri ?? Uri.parse(url);
  if (uri.userInfo.isEmpty) {
    return (uri: uri, headers: const {});
  }
  final credentials = uri.userInfo.split(':').map(_decodeUserInfo).join(':');
  return (
    uri: uri.replace(userInfo: ''),
    headers: {
      HttpHeaders.authorizationHeader:
          'Basic ${base64.encode(utf8.encode(credentials))}',
    },
  );
}

/// A stray `%` throws [ArgumentError]; a valid escape of bytes that are not
/// UTF-8, such as `%FF`, throws [FormatException].
String? _tryDecodeComponent(String value) {
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}

String _decodeUserInfo(String value) => _tryDecodeComponent(value) ?? value;

String? getFileNameForDisposition(String? disposition) {
  if (disposition == null) return null;
  final Map<String, String?> parameters;
  try {
    parameters = HeaderValue.parse(disposition).parameters;
  } on HttpException {
    return null;
  }
  final fileNamePointKey = parameters.keys.firstWhere(
    (key) => key == 'filename*',
    orElse: () => '',
  );
  if (fileNamePointKey.isNotEmpty) {
    final res = parameters[fileNamePointKey]?.split("''") ?? [];
    // RFC 6266 §3: a field that does not decode is ignored.
    final decoded = res.length >= 2 ? _tryDecodeComponent(res[1]) : null;
    if (decoded != null) {
      return decoded;
    }
  }
  final fileNameKey = parameters.keys.firstWhere(
    (key) => key == 'filename',
    orElse: () => '',
  );
  if (fileNameKey.isEmpty) return null;
  return parameters[fileNameKey];
}
