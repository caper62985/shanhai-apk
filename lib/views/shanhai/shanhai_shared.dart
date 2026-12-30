part of 'shanhai.dart';

const _bg = Color(0xFF1C1E1C),
    _card = Color(0xFF232523),
    _ink = Color(0xFFE9E7DD);
const _sub = Color(0xFF9A9C94),
    _green = Color(0xFFA8C5A0),
    _amber = Color(0xFFD9B566);
const _error = Color(0xFFFF5252);

TextStyle _t(
  BuildContext context,
  double size, [
  Color color = _ink,
  bool bold = false,
]) => AppTextStyle.custom(
  context,
  size: size,
  leading: size * 1.2,
  weight: bold ? FontWeight.w700 : FontWeight.w400,
).copyWith(color: color);
Widget _box(Widget child, {bool active = false, VoidCallback? onTap}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Surface(
        color: _card,
        shape: AppShape.lg.copyWith(
          side: BorderSide(
            color: active ? _green : const Color(0xFF2E322E),
            width: active ? 2 : 1,
          ),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(18), child: child),
        ),
      ),
    );
Widget _material(Widget child) => child;
Widget _page(
  BuildContext context,
  List<Widget> children, {
  Widget? headerActions,
}) => DecoratedBox(
  decoration: const BoxDecoration(color: _bg),
  child: SafeArea(
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/images/yunji-brand.jpg',
                  width: 42,
                  height: 42,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.high,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('云际', style: _t(context, 21, _ink, true)),
                    Text('YUNJI · 7 × 24 · 120%', style: _t(context, 10, _amber, true)),
                    const SizedBox(height: 2),
                    Text('全天候连接，始终多一点', style: _t(context, 12, _sub)),
                  ],
                ),
              ),
              if (headerActions != null) const SizedBox(width: 8),
              if (headerActions != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 224),
                  child: headerActions,
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            // Leave room for the persistent bottom navigation bar.
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 104),
            children: children,
          ),
        ),
      ],
    ),
  ),
);
Future<void> _confirmAndSwitchProfile(
  BuildContext context,
  WidgetRef ref,
  Profile profile,
) async {
  final currentId = ref.read(currentProfileIdProvider);
  if (currentId == profile.id) return;
  if (currentId != null) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _material(
        AlertDialog(
          title: '切换并应用订阅？',
          child: Text('切换会用“${profile.realLabel}”替换当前核心配置，可能中断当前连接。是否继续？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留当前配置'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('切换并应用'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }
  ref.read(currentProfileIdProvider.notifier).value = profile.id;
}

/// Prefer a conventional full selector; converted subscriptions may expose
/// only GLOBAL, which is still a valid selectable group for their proxies.
Group? _mainGroup(List<Group> groups, {String? preferredName}) {
  final selectors = groups
      .where(
        (group) =>
            group.type == GroupType.Selector &&
            group.hidden != true &&
            group.name.toUpperCase() != 'GLOBAL',
      )
      .toList();
  for (final group in selectors) {
    final name = group.name.trim().toLowerCase();
    if (name == 'proxy' || name == '代理' || name == '节点选择' || name == '代理选择') {
      return group;
    }
  }
  final preferred = selectors
      .where((group) => group.name == preferredName)
      .firstOrNull;
  if (preferred != null) return preferred;
  return selectors.firstOrNull ??
      groups
          .where(
            (group) =>
                group.type == GroupType.Selector &&
                group.hidden != true &&
                group.name.trim().toUpperCase() == 'GLOBAL',
          )
          .firstOrNull;
}

bool shanhaiVpnActive({
  required bool isAndroid,
  required bool coreTunEnabled,
  required bool androidActualVpnEnabled,
  required bool androidObservationConfirmed,
}) => isAndroid
    ? androidObservationConfirmed && androidActualVpnEnabled
    : coreTunEnabled;

Future<T?> showDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showFloatingDialog<T>(
  context: context,
  child: Builder(builder: builder),
);

void _showNotice(BuildContext context, String message) {
  unawaited(
    showFloatingDialog<void>(
      context: context,
      child: AlertDialog(
        title: '提示',
        child: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    ),
  );
}
