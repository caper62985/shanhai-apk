part of 'shanhai.dart';

Widget _title(BuildContext context, String title, String hint) => Padding(
  padding: const EdgeInsets.only(bottom: 14),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: _t(context, 20, _ink, true)),
      Text(hint, style: _t(context, 12, _sub)),
    ],
  ),
);

Widget _switch(
  BuildContext context,
  String title,
  String hint,
  bool value,
  ValueChanged<bool>? onChanged,
) => Padding(
  padding: EdgeInsets.zero,
  child: Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: _t(context, 16, _ink, true)),
            Text(hint, style: _t(context, 12, _sub)),
          ],
        ),
      ),
      Switch(value: value, onChanged: onChanged, semanticLabel: title),
    ],
  ),
);

class _Set {
  _Set(this.name, this.domains, this.region, [List<int>? ids])
    : ids = ids ?? [];
  String name;
  List<String> domains;
  String region; // a region label, '直连' or '自动优选'
  List<int> ids;

  Map<String, Object> toJson() => {
    'n': name,
    'd': domains,
    'r': region,
    'i': ids,
  };
  static _Set fromJson(Map<String, dynamic> j) => _Set(
    j['n'] as String? ?? '',
    List<String>.from(j['d'] as List? ?? const <String>[]),
    _normalizeRuleRegion(j['r'] as String? ?? '自动优选'),
    List<int>.from(j['i'] as List? ?? const <int>[]),
  );
}
