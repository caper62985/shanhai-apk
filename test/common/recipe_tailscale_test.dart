import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/core_compose.dart';

void main() {
  group('the tailnet setting', () {
    Future<Map<String, dynamic>> composed(Tailscale tailscale) =>
        composedWithPatch(
          {
            'proxies': [
              {'name': 'node', 'type': 'direct'},
            ],
            'mesh': {
              'tailscale': {'enable': true, 'auth-key': 'from-the-profile'},
            },
            'rules': ['MATCH,DIRECT'],
          },
          addedRules: const [
            Rule(
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'ts.net',
              ruleTarget: tailscaleOutbound,
            ),
            Rule(
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'corp.example',
              ruleTarget: 'Office',
              customExit: true,
            ),
          ],
          exitTargets: const {'Office': tailscaleOutbound},
          tailscale: tailscale,
        );

    test('Tailscale upstream only accepts static targets by category', () {
      const excluded = [
        '',
        ' ',
        'TAILSCALE',
        'DIRECT',
        'PASS',
        'PASS-RULE',
        'COMPATIBLE',
        'REJECT',
        'REJECT-DROP',
        'REJECT-NO-DROP',
        'REJECT-TINYGIF',
        'REJECT-IMG',
        'REJECT-DICT',
        'REJECT-ARRAY',
        'REJECT-200',
        'REJECT-VIDEO',
      ];
      for (final explicit in [true, false]) {
        final raw = {
          'proxies': [
            for (final name in [...excluded, 'GLOBAL', 'X'])
              {'name': name, 'type': 'ss'},
          ],
          'proxy-groups': [
            for (final name in [...excluded, if (explicit) 'GLOBAL', 'G'])
              {'name': name, 'type': 'select'},
          ],
          'proxy-providers': {
            'remote': {'type': 'file', 'path': 'x'},
          },
        };
        final targets = tailnetProxiesOf(raw);
        expect(targets.nodes, {'X': 'ss'});
        expect(targets.groups, {
          if (explicit) 'GLOBAL': 'select',
          'G': 'select',
        });
      }
    });

    composedTest(
      'dials through the picked group and refuses a profile without it',
      () async {
        const inputs = PatchInputs(
          patchConfig: PatchClashConfig(),
          overrides: ProfileOverrides(tailscaleDialerProxy: 'Exit'),
          appendSystemDns: false,
          defaultUA: 'FlClash-Test',
          tailscale: Tailscale(enable: true),
        );
        Future<Object?> dialerOf(List<String> groups) async =>
            (await composedByCore({
              'proxy-groups': [
                for (final name in groups)
                  {
                    'name': name,
                    'type': 'select',
                    'proxies': ['DIRECT'],
                  },
              ],
            }, recipePatchOf(inputs)))['mesh']['tailscale']['dialer-proxy'];

        expect(await dialerOf(['Exit']), 'Exit');
        await expectLater(
          dialerOf(['Other']),
          refusedWith('mesh.tailscale dialer-proxy [Exit] not found'),
        );
        expect(
          jsonEncode(recipePatchOf(inputs).last),
          contains('"dialer-proxy":"Exit"'),
        );
      },
    );

    composedTest(
      'off leaves no mesh section and no rule that needs one',
      () async {
        final config = await composed(const Tailscale());

        expect(config.containsKey('mesh'), isFalse);
        expect(config['rules'], ['DOMAIN,724120.xyz,DIRECT', 'MATCH,DIRECT']);
      },
    );

    composedTest(
      'Android keeps Tailscale state and its exit rules',
      () async {
        final config = await composedWithPatch(
          {
            'mesh': {
              'tailscale': {'enable': true, 'auth-key': 'saved-on-desktop'},
            },
            'rules': ['MATCH,DIRECT'],
          },
          os: 'android',
          addedRules: const [
            Rule(
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'ts.net',
              ruleTarget: tailscaleOutbound,
            ),
            Rule(
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'corp.example',
              ruleTarget: 'Office',
              customExit: true,
            ),
          ],
          exitTargets: const {'Office': tailscaleOutbound},
          tailscale: const Tailscale(enable: true, hostname: 'old-device'),
        );

        expect(config['mesh'], {
          'tailscale': {
            'enable': true,
            'accept-routes': false,
            'ephemeral': false,
            'exit-node-allow-lan-access': false,
            'hostname': 'old-device',
          },
        });
        expect(config['rules'], [
          'DOMAIN,724120.xyz,DIRECT',
          'DOMAIN-SUFFIX,ts.net,TAILSCALE',
          'DOMAIN-SUFFIX,corp.example,TAILSCALE',
          'MATCH,DIRECT',
        ]);
      },
    );

    composedTest('on replaces the mesh section the profile brought', () async {
      final config = await composed(
        const Tailscale(enable: true, hostname: 'laptop', acceptRoutes: true),
      );

      expect(config['mesh'], {
        'tailscale': {
          'enable': true,
          'accept-routes': true,
          'ephemeral': false,
          'exit-node-allow-lan-access': false,
          'hostname': 'laptop',
        },
      });
      expect(config['rules'], [
        'DOMAIN,724120.xyz,DIRECT',
        'DOMAIN-SUFFIX,ts.net,TAILSCALE',
        'DOMAIN-SUFFIX,corp.example,TAILSCALE',
        'MATCH,DIRECT',
      ]);
    });
  });
}
