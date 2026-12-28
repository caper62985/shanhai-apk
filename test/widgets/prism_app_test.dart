import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('following the system picks up a font scale changed while the '
      'app runs', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    double? scaled;
    await tester.pumpWidget(
      PrismApp(
        home: Builder(
          builder: (context) {
            scaled = MediaQuery.textScalerOf(context).scale(10);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(scaled, 10);

    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    await tester.pump();

    expect(scaled, closeTo(13, 1e-9));
  });

  testWidgets('long-press selection toolbar builds in the root overlay', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      HostApp(
        locale: const Locale('zh'),
        home: HostScaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: TextField(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'https://example.com');
    await tester.longPress(find.byType(EditableText));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
