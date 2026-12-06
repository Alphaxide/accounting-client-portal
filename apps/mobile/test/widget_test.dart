import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_mobile/ledgerly_app.dart';

Finder tab(String label) => find.widgetWithText(NavigationDestination, label);

void main() {
  testWidgets('client can open a document request', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const LedgerlyApp());

    expect(find.text('Client portal'), findsOneWidget);
    expect(tab('Businesses'), findsNothing);
    await tester.tap(tab('Requests'));
    await tester.pumpAndSettle();

    expect(find.text('Document requests'), findsOneWidget);
    await tester.tap(find.text('November payroll summary'));
    await tester.pumpAndSettle();

    expect(find.textContaining('salary adjustments'), findsOneWidget);
    await tester.tap(find.byTooltip('Close details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('salary adjustments'), findsNothing);
  });

  testWidgets(
    'firm can scope documents to a business and return to the client preview',
    (tester) async {
      await tester.pumpWidget(const LedgerlyApp());
      await tester.tap(find.text('Client portal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Summit Accounting'));
      await tester.pumpAndSettle();

      expect(find.text('Business overview'), findsOneWidget);
      await tester.tap(tab('Documents'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Northline Supplies'));
      await tester.pumpAndSettle();

      expect(find.text('November sales invoices'), findsOneWidget);
      expect(find.text('November bank statement'), findsNothing);

      await tester.tap(find.byTooltip('All businesses'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a business'), findsOneWidget);

      await tester.tap(find.text('Business side'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, 'Client portal'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(tab('Documents'));
      await tester.pumpAndSettle();

      expect(find.text('November bank statement'), findsOneWidget);
      expect(find.text('November sales invoices'), findsNothing);
    },
  );
}
