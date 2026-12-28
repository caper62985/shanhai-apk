import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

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

/// Answers the release list by its page and everything else with a 404.
class _PageAdapter implements HttpClientAdapter {
  _PageAdapter(this.byPage);

  final Map<String, ResponseBody Function()> byPage;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = options.uri.path.endsWith('/releases')
        ? byPage[options.uri.queryParameters['page'] ?? '1']
        : null;
    return answer == null ? ResponseBody.fromString('', 404) : answer();
  }

  @override
  void close({bool force = false}) {}
}


const _feed = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xml:lang="en-US">
  <id>tag:github.com,2008:https://github.com/owner/repo/releases</id>
  <link type="text/html" rel="alternate" href="https://github.com/owner/repo/releases"/>
  <link type="application/atom+xml" rel="self" href="https://github.com/owner/repo/releases.atom"/>
  <title>Release notes from repo</title>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/owner/repo/releases/tag/v0.9.3"/>
    <title>v0.9.3</title>
    <content type="html">&lt;h3&gt;Features&lt;/h3&gt;</content>
  </entry>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/owner/repo/releases/tag/v0.9.4-rs.2"/>
  </entry>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/owner/repo/releases/tag/v0.9.4-pre.2%2B2"/>
  </entry>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/owner/repo/releases/tag/v0.9.4-pre.1"/>
  </entry>
</feed>
''';


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('newestRelease', () {
    ResponseBody json(Object body, [int status = 200]) {
      return ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    Request requestAnswering(Map<String, ResponseBody Function()> byUrl) {
      return Request()..dio.httpClientAdapter = _UrlAdapter(byUrl);
    }

    Map<String, Object> listed(
      String tag, {
      bool draft = false,
      String? body,
      bool uploaded = true,
    }) {
      return {
        'tag_name': tag,
        'draft': draft,
        'body': ?body,
        'assets': [
          if (uploaded) {'name': updateChecksumsName(tag)},
          {'name': 'FlClash-${releaseVersionOfTag(tag)}-android-arm64.apk'},
        ],
      };
    }

    const api = 'api.github.com/repos/$repository/releases';
    const feed = 'github.com/$repository/releases.atom';

    test('stable reads only the latest release', () async {
      final request = requestAnswering({
        '$api/latest': () => json({'tag_name': 'v1.2.0'}),
        api: () => json([
          {'tag_name': 'v1.3.0-pre.1'},
        ]),
      });

      expect(await request.newestRelease(UpdateChannel.stable), {
        'tag_name': 'v1.2.0',
      });
    });

    test('pre takes the newest published release from the list', () async {
      final request = requestAnswering({
        api: () => json([
          listed('v1.3.0-rs.4', body: 'rs'),
          listed('v1.3.0-pre.9', draft: true),
          listed('v1.3.0-pre.2', body: 'pre 2'),
          listed('v1.3.0-pre.10', body: 'pre 10'),
          listed('v1.2.0', body: 'stable'),
        ]),
      });

      final release = await request.newestRelease(UpdateChannel.pre);

      expect(release['tag_name'], 'v1.3.0-pre.10');
      expect(release['body'], 'pre 10');
    });

    test('pre passes over the -rs.N tags of the Concord preview', () async {
      final request = requestAnswering({
        api: () => json([
          listed('v0.9.5-rs.3'),
          listed('v0.9.6-pre.1', body: 'pre 1'),
          listed('v0.9.5-rs.1'),
          listed('v0.9.5'),
        ]),
      });

      final release = await request.newestRelease(UpdateChannel.pre);

      expect(release['tag_name'], 'v0.9.6-pre.1');
      expect(release['body'], 'pre 1');
    });

    test('pre answers a stable release newer than every prerelease', () async {
      final request = requestAnswering({
        api: () => json([listed('v1.3.0-pre.2'), listed('v1.3.0')]),
      });

      expect(
        (await request.newestRelease(UpdateChannel.pre))['tag_name'],
        'v1.3.0',
      );
    });

    test(
      'pre looks past a full page with no published release on it',
      () async {
        final request = Request()
          ..dio.httpClientAdapter = _PageAdapter({
            '1': () =>
                json([for (var i = 1; i <= 100; i++) listed('v1.3.0-rs.$i')]),
            '2': () => json([listed('v1.3.0-pre.2')]),
          });

        expect(
          (await request.newestRelease(UpdateChannel.pre))['tag_name'],
          'v1.3.0-pre.2',
        );
      },
    );

    test('pre skips a release still uploading its files', () async {
      final request = requestAnswering({
        api: () => json([
          listed('v1.3.0-pre.3', uploaded: false),
          listed('v1.3.0-pre.2'),
        ]),
      });

      expect(
        (await request.newestRelease(UpdateChannel.pre))['tag_name'],
        'v1.3.0-pre.2',
      );
    });

    String published(String tag) {
      final uri = releaseAssetUri(tag, updateChecksumsName(tag));
      return '${uri.host}${uri.path}';
    }

    ResponseBody redirect() => ResponseBody.fromString('', 302);

    test('pre falls back to the feed when the API is rate limited', () async {
      final request = requestAnswering({
        api: () => json({'message': 'rate limited'}, 403),
        feed: () => ResponseBody.fromString(_feed, 200),
        published('v0.9.4-pre.2+2'): redirect,
        published('v0.9.4-pre.1'): redirect,
      });

      expect(await request.newestRelease(UpdateChannel.pre), {
        'tag_name': 'v0.9.4-pre.2+2',
      });
    });

    test('pre skips a feed tag whose release has no files yet', () async {
      final request = requestAnswering({
        api: () => json({'message': 'rate limited'}, 403),
        feed: () => ResponseBody.fromString(_feed, 200),
        published('v0.9.4-pre.1'): redirect,
      });

      expect(await request.newestRelease(UpdateChannel.pre), {
        'tag_name': 'v0.9.4-pre.1',
      });
    });

    const unnamed = ['nightly', 'v1.3.0-beta-1', 'v1.2.0+1'];

    test(
      'pre passes over a listed tag no release files are named after',
      () async {
        final request = requestAnswering({
          api: () => json([
            for (final tag in unnamed)
              {'tag_name': tag, 'draft': false, 'assets': <Object>[]},
            listed('v1.2.0-pre.2'),
          ]),
        });

        expect(
          (await request.newestRelease(UpdateChannel.pre))['tag_name'],
          'v1.2.0-pre.2',
        );
      },
    );

    String entryOf(String tag) =>
        '<entry><link rel="alternate" type="text/html" '
        'href="https://github.com/$repository/releases/tag/'
        '${Uri.encodeComponent(tag)}"/></entry>';

    String feedOf(List<String> tags) => [
      '<feed xmlns="http://www.w3.org/2005/Atom">',
      ...tags.map(entryOf),
      '</feed>',
    ].join('\n');

    test(
      'pre passes over a feed tag no release files are named after',
      () async {
        final request = requestAnswering({
          api: () => json({'message': 'rate limited'}, 403),
          feed: () => ResponseBody.fromString(
            feedOf([...unnamed, 'v1.2.0-pre.2']),
            200,
          ),
          published('v1.2.0-pre.2'): redirect,
        });

        expect(await request.newestRelease(UpdateChannel.pre), {
          'tag_name': 'v1.2.0-pre.2',
        });
      },
    );

    test(
      'pre looks past every feed tag whose release has no files yet',
      () async {
        final request = requestAnswering({
          api: () => json({'message': 'rate limited'}, 403),
          feed: () => ResponseBody.fromString(
            feedOf([for (var n = 5; n > 0; n--) 'v1.2.0-pre.$n']),
            200,
          ),
          published('v1.2.0-pre.1'): redirect,
        });

        expect(await request.newestRelease(UpdateChannel.pre), {
          'tag_name': 'v1.2.0-pre.1',
        });
      },
    );

    test('pre fails when neither the API nor the feed answers', () async {
      final request = requestAnswering({
        api: () => json({}, 403),
        feed: () => ResponseBody.fromString('', 503),
      });

      await expectLater(
        request.newestRelease(UpdateChannel.pre),
        throwsA(isA<DioException>()),
      );
    });
  });

}
