part of 'shanhai.dart';

const _ruleRegions = [..._regions, ('🇹🇼', '中国台湾', r'台湾|🇹🇼|\bTW|Taiwan')];

 
// Paid node selection exposes the original four regions plus two
// residential-only regions.
const _paidNodeRegions = [
  ..._regions,
  (
    '🇯🇵',
    '日本家宽',
    r'(?=.*(?:日本|🇯🇵|\\bJP|Japan))(?=.*(?:家宽|家用|住宅|residential))',
  ),
  (
    '🇰🇷',
    '韩国家宽',
    r'(?=.*(?:韩国|韓國|🇰🇷|\\bKR\\b|Korea|South\\s*Korea|Seoul|首尔|首爾))(?=.*(?:家宽|家用|住宅|residential))',
  ),
];

// Existing sort order keeps the main regions together, then Korea and Taiwan.
int _nodeRegionRank(Proxy proxy) {
  final index = _nodeRegions.indexWhere(
    (region) => RegExp(region.$3, caseSensitive: false).hasMatch(proxy.name),
  );
  return index < 0 ? _nodeRegions.length : index;
}

String _nodeDisplayName(String name, String? regionFlag) {
  if (regionFlag == null) return name;
  return name.replaceFirst(
    RegExp('^(?:${RegExp.escape(regionFlag)}\\s*)+'),
    '',
  );
}

int _compareNodesByRegion(Proxy a, Proxy b) {
  final regionOrder = _nodeRegionRank(a).compareTo(_nodeRegionRank(b));
  if (regionOrder != 0) return regionOrder;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

const _autoRuleRegions = [
  ('🇯🇵', '日本自动优选', r'日本|🇯🇵|\bJP|Japan'),
  ('🇸🇬', '新加坡自动优选', r'新加坡|狮城|獅城|🇸🇬|\bSG|Singapore'),
  ('🇺🇸', '美国自动优选', r'美国|🇺🇸|\bUS|United States'),
  ('🇭🇰', '香港自动优选', r'香港|中国香港|🇭🇰|\bHK|Hong ?Kong'),
];

const _residentialRuleRegions = [
  ('🇯🇵', '日本住宅', r'日本|🇯🇵|\bJP|Japan'),
  ('🇰🇷', '韩国住宅', _koreaRegionPattern),
];

List<String> _ruleChoices() => [
  '直连',
  for (final region in _ruleRegions) region.$2,
  for (final region in _residentialRuleRegions) region.$2,
];

String _normalizeRuleRegion(String region) => switch (region) {
  '中国香港' => '香港',
  '韩国' => '韩国住宅',
  _ => region,
};

({List<String> domains, List<String> invalid}) _parseDomains(String input) {
  final domains = <String>{};
  final invalid = <String>[];
  final validDomain = RegExp(
    r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}$',
  );
  for (final token in input.split(RegExp(r'[\s,，]+'))) {
    final raw = token.trim();
    if (raw.isEmpty) continue;
    final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    final host = uri?.host.toLowerCase() ?? '';
    if (validDomain.hasMatch(host)) {
      domains.add(host);
    } else {
      invalid.add(raw);
    }
  }
  return (domains: domains.toList(), invalid: invalid);
}

bool _isHomeProxy(Proxy proxy) =>
    RegExp(r'家宽|住宅|residential', caseSensitive: false).hasMatch(proxy.name);

bool _isSpeedTestable(Proxy proxy) => !const {
  'direct',
  'reject',
  'block',
  'dns',
}.contains(proxy.type.toLowerCase());

String _probeLabel(ShanhaiProbeResult? probe) {
  if (probe == null) return '未测速';
  if (probe.available == false) return '测速失败';
  final entry = probe.entryDelayMs;
  if (entry == null || entry <= 0) return '测速失败';
  return '${entry}ms';
}

Color _probeColor(ShanhaiProbeResult? probe) {
  if (probe == null) return _sub;
  if (probe.available == false) return _amber;
  if (probe.available == true) {
    return (probe.entryDelayMs ?? 1 << 30) <= 120 ? _green : _amber;
  }
  return _sub;
}

int _probeRank(ShanhaiProbeResult? probe) =>
    probe?.available == true && (probe?.entryDelayMs ?? 0) > 0
    ? probe!.entryDelayMs!
    : 1 << 30;

class _ShanhaiNodeCandidates {
  const _ShanhaiNodeCandidates({
    required this.groups,
    required this.group,
    required this.now,
    required this.autoGroups,
    required this.allNodes,
    required this.accessibleNodes,
    required this.selectableAllNodes,
    required this.availableRegions,
    required this.currentLeaf,
    required this.viaGroup,
  });

  final List<Group> groups;
  final Group group;
  final String now;
  final List<Proxy> autoGroups;
  final List<Proxy> allNodes;
  final List<Proxy> accessibleNodes;
  final List<Proxy> selectableAllNodes;
  final List<(String, String, String)> availableRegions;
  final String currentLeaf;
  final Group? Function(String name) viaGroup;
}

class _ShanhaiNodeSelection {
  const _ShanhaiNodeSelection({
    required this.selectedRegion,
    required this.regionNodes,
    required this.auto,
    required this.probeOf,
    required this.coreReady,
    required this.autoSelected,
    required this.autoHint,
    required this.speedTestNodes,
    required this.canRetest,
  });

  final (String, String, String)? selectedRegion;
  final List<Proxy> regionNodes;
  final Proxy? auto;
  final ShanhaiProbeResult? Function(Proxy proxy) probeOf;
  final bool coreReady;
  final bool autoSelected;
  final String autoHint;
  final List<Proxy> speedTestNodes;
  final bool canRetest;
}
