import 'package:flutter_test/flutter_test.dart';
import 'package:labrador/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('theme uses Lab gold for actions', () {
    final t = labradorTheme();
    expect(t.colorScheme.primary, Lab.gold);
    expect(t.colorScheme.secondary, Lab.tailnet);
  });

  testWidgets('theme builds a MaterialApp', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: labradorTheme(),
        home: const Scaffold(body: Text('ok')),
      ),
    );
    expect(find.text('ok'), findsOneWidget);
  });
}
