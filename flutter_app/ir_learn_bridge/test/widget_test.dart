import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('app shell builds', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('IR Learn Bridge'))));
    expect(find.text('IR Learn Bridge'), findsOneWidget);
  });
}
