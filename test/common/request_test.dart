import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

class _StalledHttpClient extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;

  @override
  String Function(Uri url)? findProxy;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      Completer<HttpClientRequest>().future;
}

class _HostAdapter implements HttpClientAdapter {
  _HostAdapter(this.byHost);

  final Map<String, ResponseBody Function()> byHost;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return byHost[options.uri.host]!();
  }

  @override
  void close({bool force = false}) {}
}

class _PathAdapter implements HttpClientAdapter {
  _PathAdapter(this.byPath);

  final Map<String, ResponseBody Function()> byPath;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = byPath[options.uri.path];
    return answer == null ? ResponseBody.fromString('', 404) : answer();
  }

  @override
  void close({bool force = false}) {}
}

class _UrlAdapter implements HttpClientAdapter {
  _UrlAdapter(this.byUrl);

  final Map<String, ResponseBody Function()> byUrl;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = byUrl['${options.uri.host}${options.uri.path}'];
    return answer == null ? ResponseBody.fromString('', 404) : answer();
  }

  @override
  void close({bool force = false}) {}
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('getTextResponseForUrl propagates the typed DioException', () async {
    // flutter_test's mocked HttpClient answers every request with HTTP 400,
    // which Dio surfaces as a badResponse DioException.
    await expectLater(
      request.getTextResponseForUrl('http://127.0.0.1/anything'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.badResponse,
        ),
      ),
    );
  });

  test('getFileResponseForUrl propagates the typed DioException', () async {
    await expectLater(
      request.getFileResponseForUrl('http://127.0.0.1/anything'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.badResponse,
        ),
      ),
    );
  });

  test('subscription GET bypasses intermediary HTTP caches', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = Completer<HttpRequest>();
    server.listen((request) async {
      received.complete(request);
      request.response.add([1, 2, 3]);
      await request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/sub.yaml';
    final result = await HttpOverrides.runZoned(
      () => Request().getFileResponseForUrl(url),
      createHttpClient: (_) => HttpClient(),
    );
    expect(result.data, [1, 2, 3]);
    final request = await received.future;
    expect(request.method, 'GET');
    expect(request.uri.path, '/sub.yaml');
    expect(
      request.headers.value(HttpHeaders.cacheControlHeader),
      'no-cache, no-store, max-age=0',
    );
    expect(request.headers.value(HttpHeaders.pragmaHeader), 'no-cache');
  });
  group('latestRelease', () {
    Request requestAnswering(Map<String, ResponseBody Function()> byHost) {
      return Request()..dio.httpClientAdapter = _HostAdapter(byHost);
    }

    test('reads the release from the API', () async {
      final request = requestAnswering({
        'api.github.com': () => ResponseBody.fromString(
          '{"tag_name":"v1.2.3","body":"notes"}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ),
      });

      expect(await request.latestRelease(), {
        'tag_name': 'v1.2.3',
        'body': 'notes',
      });
    });

    test(
      'falls back to the release page when the API is rate limited',
      () async {
        final request = requestAnswering({
          'api.github.com': () => ResponseBody.fromString('{}', 403),
          'github.com': () => ResponseBody.fromString(
            '',
            302,
            headers: {
              HttpHeaders.locationHeader: [
                'https://github.com/owner/repo/releases/tag/v1.2.4',
              ],
            },
          ),
        });

        expect(await request.latestRelease(), {'tag_name': 'v1.2.4'});
      },
    );

    test('reads the tag from the first of repeated Location headers', () async {
      final request = requestAnswering({
        'api.github.com': () => ResponseBody.fromString('{}', 403),
        'github.com': () => ResponseBody.fromString(
          '',
          302,
          headers: {
            HttpHeaders.locationHeader: [
              'https://github.com/owner/repo/releases/tag/v1.2.4',
              'https://github.com/owner/repo/releases/tag/v1.2.5',
            ],
          },
        ),
      });

      expect(await request.latestRelease(), {'tag_name': 'v1.2.4'});
    });

    test('fails instead of answering when neither endpoint does', () async {
      final request = requestAnswering({
        'api.github.com': () => ResponseBody.fromString('{}', 403),
        'github.com': () => ResponseBody.fromString('', 503),
      });

      await expectLater(request.latestRelease(), throwsA(isA<DioException>()));
    });
  });


  test('releaseTagsOfFeed reads every entry and decodes the tag', () {
    expect(releaseTagsOfFeed(_feed).toList(), [
      'v0.9.3',
      'v0.9.4-rs.2',
      'v0.9.4-pre.2+2',
      'v0.9.4-pre.1',
    ]);
  });

  group('downloadVerifiedRelease', () {
    final name = releaseAssetName(
      version: '1.2.3',
      os: ReleaseOs.android,
      arch: ReleaseArch.arm64,
      extension: 'apk',
    );
    final package = utf8.encode('package');
    final digest = sha256.convert(package).toString();
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('release');
    });

    tearDown(() => directory.delete(recursive: true));

    const release = '/$repository/releases/download/v1.2.3';
    final sumsPath = '$release/${updateChecksumsName('v1.2.3')}';

    Request requestAt(Map<String, ResponseBody Function()> byPath) {
      return Request()..releaseDio.httpClientAdapter = _PathAdapter(byPath);
    }

    Request requestServing(String sums, List<int> asset) {
      return requestAt({
        sumsPath: () => ResponseBody.fromString(sums, 200),
        '$release/$name': () => ResponseBody.fromBytes(asset, 200),
      });
    }

    Future<String> download(Request request) {
      return request.downloadVerifiedRelease(
        tag: 'v1.2.3',
        name: name,
        directory: directory.path,
      );
    }

    test('keeps a file matching the published digest', () async {
      final request = requestServing('$digest  $name\n', package);

      final path = await download(request);

      expect(await File(path).readAsBytes(), package);
    });

    test('refuses a file that does not match', () async {
      final request = requestServing('$digest  $name\n', utf8.encode('x'));

      await expectLater(
        download(request),
        throwsA(isA<ReleaseNotVerifiedException>()),
      );
    });

    test('reports an asset the listing does not name as missing', () async {
      final request = requestServing('$digest  other.apk\n', package);

      await expectLater(
        download(request),
        throwsA(isA<ReleaseFileMissingException>()),
      );
      expect(directory.listSync(), isEmpty);
    });

    test('reports a checksum file the release lacks as missing', () async {
      final request = requestAt({});

      await expectLater(
        download(request),
        throwsA(isA<ReleaseFileMissingException>()),
      );
    });

    test('reports an asset the release lacks as missing', () async {
      final request = requestAt({
        sumsPath: () => ResponseBody.fromString('$digest  $name\n', 200),
      });

      await expectLater(
        download(request),
        throwsA(
          isA<ReleaseFileMissingException>().having(
            (error) => error.name,
            'name',
            name,
          ),
        ),
      );
    });

    test('leaves any other failure as it was', () async {
      final request = requestAt({
        sumsPath: () => ResponseBody.fromString('', 503),
      });

      await expectLater(download(request), throwsA(isA<DioException>()));
    });
  });

  group('downloadTarget', () {
    test('sends a URL without credentials unchanged', () {
      final target = downloadTarget('https://example.com/a.yaml?x=1');

      expect(target.uri.toString(), 'https://example.com/a.yaml?x=1');
      expect(target.headers, isEmpty);
    });

    test('moves decoded credentials into the Authorization header', () {
      for (final url in [
        'https://me@mail.com:p:w@dav.example.com/dav/a.yaml',
        'https://me%40mail.com:p%3Aw@dav.example.com/dav/a.yaml',
      ]) {
        final target = downloadTarget(url);

        expect(target.uri.toString(), 'https://dav.example.com/dav/a.yaml');
        expect(
          target.headers[HttpHeaders.authorizationHeader],
          'Basic ${base64.encode(utf8.encode('me@mail.com:p:w'))}',
        );
      }
    });

    test('keeps credentials whose escapes do not decode as they are', () {
      for (final userInfo in ['me:p%', 'me:p%FF']) {
        final target = downloadTarget('https://$userInfo@dav.example.com/a');

        expect(
          target.headers[HttpHeaders.authorizationHeader],
          'Basic ${base64.encode(utf8.encode(userInfo))}',
        );
      }
    });
  });

  group('decompressUnlabeled', () {
    final yaml = utf8.encode('proxies: []\n');

    test('inflates a gzip or zlib body that arrived unlabeled', () {
      for (final codec in [gzip, zlib]) {
        final body = Uint8List.fromList(codec.encode(yaml));

        expect(decompressUnlabeled(body), yaml);
      }
    });

    test('leaves a plain body untouched', () {
      final body = Uint8List.fromList(yaml);

      expect(decompressUnlabeled(body), same(body));
    });

    test('keeps a body that only starts like gzip', () {
      final body = Uint8List.fromList([0x1f, 0x8b, 1, 2, 3]);

      expect(decompressUnlabeled(body), same(body));
    });

    Uint8List compressedZeros(int length) =>
        Uint8List.fromList(gzip.encode(Uint8List(length)));

    test('inflates a payload as large as a download may be', () {
      final body = compressedZeros(maxSubscriptionDownloadBytes);

      expect(
        decompressUnlabeled(body),
        hasLength(maxSubscriptionDownloadBytes),
      );
    });

    test('rejects a payload that inflates past the limit', () {
      final body = compressedZeros(maxSubscriptionDownloadBytes + 1);

      expect(() => decompressUnlabeled(body), throwsFormatException);
    });
  });

  testWidgets('a stalled download fails at the shared download deadline', (
    tester,
  ) async {
    late final Future<Response<String>> pending;
    HttpOverrides.runZoned(() {
      pending = Request().getTextResponseForUrl('http://127.0.0.1/stalled');
    }, createHttpClient: (_) => _StalledHttpClient());
    var settled = false;
    final outcome = expectLater(
      pending.whenComplete(() => settled = true),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );

    await tester.pump(downloadTimeoutDuration - const Duration(seconds: 1));
    expect(settled, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await outcome;
  });

  test('recreates the cached HTTP client when HttpOverrides changes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.write('ok');
      await req.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/ping';
    final client = Request();

    await expectLater(
      client.getTextResponseForUrl(url),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'statusCode',
          HttpStatus.badRequest,
        ),
      ),
    );

    final bindingOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = bindingOverrides);
    expect((await client.getTextResponseForUrl(url)).data, 'ok');

    HttpOverrides.global = bindingOverrides;
    await expectLater(
      client.getTextResponseForUrl(url),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'statusCode',
          HttpStatus.badRequest,
        ),
      ),
    );
  });
  group('hosted update manifest', () {
    final manifestUri = Uri.parse(shanhaiUpdateManifestUrl);
    final manifestKey = '${manifestUri.host}${manifestUri.path}';
    const apkUrl = 'https://shanhai.xyz.ci/shanhai/shanhai.apk';

    ResponseBody json(Object body) => ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

    Request requestServing(Object body) => Request()
      ..dio.httpClientAdapter = _UrlAdapter({manifestKey: () => json(body)});

    test('parses the Android manifest and requires a SHA-256 digest', () {
      const digest = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final manifest = UpdateManifest.fromJson({
        'versionCode': 2026130406,
        'versionName': '1.0.0',
        'downloadUrl': apkUrl,
        'sha256': digest,
      });

      expect(manifest.versionCode, 2026130406);
      expect(manifest.versionName, '1.0.0');
      expect(manifest.apkUrl, Uri.parse(apkUrl));
      expect(manifest.sha256, digest);
      expect(
        () => UpdateManifest.fromJson({
          'versionCode': 2026130406,
          'versionName': '1.0.0',
          'downloadUrl': apkUrl,
          'sha256': '${'0'.repeat(64)}',
        }),
        throwsFormatException,
      );
    });

    test('rejects an insecure APK URL and malformed checksum', () {
      expect(
        () => UpdateManifest.fromJson({
          'versionCode': 2,
          'versionName': '1.0.1',
          'apkUrl': 'http://shanhai.xyz.ci/shanhai/shanhai.apk',
          'sha256': '',
        }),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson({
          'versionCode': 2,
          'versionName': '1.0.1',
          'apkUrl': apkUrl,
          'sha256': 'bad',
        }),
        throwsFormatException,
      );
    });

    test('offers only a strictly higher versionCode', () async {
      final request = requestServing({
        'versionCode': 2026130406,
        'versionName': '1.0.0',
        'apkUrl': apkUrl,
        'sha256': '',
      });

      expect(
        (await request.checkForUpdate(
          installedVersionCode: 2026130405,
        ))?.versionCode,
        2026130406,
      );
      expect(
        await request.checkForUpdate(installedVersionCode: 2026130406),
        isNull,
      );
      expect(
        await request.checkForUpdate(installedVersionCode: 2026130407),
        isNull,
      );
    });
  });

  group('downloadManifestApk', () {
    final package = utf8.encode('package');
    final digest = sha256.convert(package).toString();
    final apkUri = Uri.parse('https://shanhai.xyz.ci/shanhai/shanhai.apk');
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('manifest_apk');
    });

    tearDown(() => directory.delete(recursive: true));

    UpdateManifest manifest(String? sha256) => UpdateManifest(
      versionCode: 2,
      versionName: '1.0.1',
      apkUrl: apkUri,
      sha256: sha256,
    );

    Request requestServing(ResponseBody Function() response) => Request()
      ..releaseDio.httpClientAdapter = _PathAdapter({apkUri.path: response});

    Future<String> download(Request request, String? sha256) =>
        request.downloadManifestApk(
          manifest: manifest(sha256),
          directory: directory.path,
        );

    test(
      'downloads and verifies the manifest APK when SHA-256 is present',
      () async {
        final request = requestServing(
          () => ResponseBody.fromBytes(package, 200),
        );

        final path = await download(request, digest);

        expect(File(path).readAsBytesSync(), package);
      },
    );

    test('rejects a manifest without a SHA-256 before download', () async {
      final request = requestServing(
        () => ResponseBody.fromBytes(package, 200),
      );

      await expectLater(
        download(request, null),
        throwsA(isA<FormatException>()),
      );
      expect(directory.listSync(), isEmpty);
    });

    test('rejects and removes an APK with a mismatched SHA-256', () async {
      final request = requestServing(
        () => ResponseBody.fromBytes(package, 200),
      );

      await expectLater(
        download(request, '0' * 64),
        throwsA(isA<ReleaseNotVerifiedException>()),
      );
      expect(directory.listSync(), isEmpty);
    });

    test('reports a missing APK URL as a missing release file', () async {
      final request = requestServing(() => ResponseBody.fromString('', 404));

      await expectLater(
        download(request, digest),
        throwsA(isA<ReleaseFileMissingException>()),
      );
    });
  });
}
