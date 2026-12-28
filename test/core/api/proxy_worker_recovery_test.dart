import 'dart:collection';

import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

GroupInfo _group(
  String name, {
  String type = 'Selector',
  String? now,
  List<String>? all,
  String testUrl = '',
  bool hidden = false,
  String icon = '',
}) => GroupInfo(
  name: name,
  type: type,
  now: now,
  all: all,
  testUrl: testUrl,
  hidden: hidden,
  icon: icon,
  emptyFallback: '',
);

NodeInfo _node(String name, {String type = 'ss', String? provider}) =>
    NodeInfo(name: name, type: type, provider: provider);

class _ThrowingDelayMap extends MapBase<String, Map<String, int?>> {
  const _ThrowingDelayMap();

  @override
  Map<String, int?>? operator [](Object? key) =>
      throw StateError('delay map lookup failed');

  @override
  void operator []=(String key, Map<String, int?> value) {}

  @override
  void clear() {}

  @override
  Iterable<String> get keys => const [];

  @override
  Map<String, int?>? remove(Object? key) => null;
}

Future<List<Group>?> _build(
  ProxyWorker worker, {
  ProxiesSortType sortType = ProxiesSortType.none,
  DelayMap delayMap = const {},
  Map<String, String> selectedMap = const {},
  String defaultTestUrl = 'https://example.com/generate_204',
}) => worker.build(
  sortType: sortType,
  delayMap: delayMap,
  selectedMap: selectedMap,
  defaultTestUrl: defaultTestUrl,
);

void main() {
  late ProxyWorker worker;

  setUp(() {
    worker = ProxyWorker();
  });

  tearDown(() {
    worker.close();
  });

  test(
    'build error after reconcile preserves dirty state for the next build',
    () async {
      worker.apply(
        DecodedProxiesReset(
          ProxyGroupsDto(
            order: const ['Members', 'Meta'],
            groups: [
              _group('Members', now: 'a', all: const ['a']),
              _group('Meta', now: 'm0', all: const ['m0', 'm1']),
            ],
            nodes: [_node('a'), _node('b'), _node('m0'), _node('m1')],
          ),
        ),
      );
      final initial = await _build(worker, sortType: ProxiesSortType.name);
      expect(initial!.getGroup('Members')!.all.map((p) => p.name), ['a']);
      expect(initial.getGroup('Meta')!.now, 'm0');

      worker.apply(
        ProxiesChanged(
          ProxyDelta(
            groups: [
              _group('Members', now: 'a', all: const ['b', 'a']),
              _group('Meta', now: 'm1', all: const ['m0', 'm1']),
            ],
          ),
        ),
      );
      await expectLater(
        _build(
          worker,
          sortType: ProxiesSortType.delay,
          delayMap: const _ThrowingDelayMap(),
        ),
        throwsA(isA<StateError>()),
      );

      final next = await _build(worker, sortType: ProxiesSortType.name);
      expect(next!.getGroup('Members')!.all.map((p) => p.name), ['a', 'b']);
      expect(next.getGroup('Meta')!.now, 'm1');
    },
  );
  test(
    'an empty order delta keeps dirty marks for a later order restoration',
    () async {
      worker.apply(
        DecodedProxiesReset(
          ProxyGroupsDto(
            order: const ['A'],
            groups: [
              _group('A', now: 'n0', all: const ['n0']),
            ],
            nodes: [_node('n0'), _node('n1')],
          ),
        ),
      );
      expect((await _build(worker))!.single.all.map((p) => p.name), ['n0']);

      worker.apply(
        ProxiesChanged(
          ProxyDelta(
            order: const [],
            groups: [
              _group('A', now: 'n1', all: const ['n0', 'n1']),
            ],
          ),
        ),
      );
      expect(await _build(worker), isNull);

      worker.apply(const ProxiesChanged(ProxyDelta(order: ['A'])));
      final restored = await _build(worker);
      expect(restored!.single.now, 'n1');
      expect(restored.single.all.map((p) => p.name), ['n0', 'n1']);
    },
  );
}
