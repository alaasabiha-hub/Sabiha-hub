import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/admin_console.dart';

void main() {
  testWidgets(
    'sales chart groups server Cairo daily totals by period and type',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AdminTrendChart(
                payments: [],
                arabic: false,
                salesDataAvailable: true,
                dailySales: [
                  {'day': '2026-11-20', 'sales': 125.5, 'invoices': 1},
                  {'day': '2026-11-21', 'sales': 75, 'invoices': 1},
                ],
                hourlySales: [
                  {'hour': 9, 'net_billed': 125.5},
                  {'hour': 10, 'net_billed': 75},
                ],
                fromDate: '2026-11-20',
                toDateExclusive: '2026-11-22',
              ),
            ),
          ),
        ),
      );

      expect(find.text('Active invoice sales · EGP'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-trend-painter')), findsOneWidget);
      expect(find.text('No sales during the selected period'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('sales-chart-granularity')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekly').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sales-chart-type-line')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('sales-chart-type-bars')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sales chart draws explicit zero state without fabricating sales',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AdminTrendChart(
              payments: [],
              arabic: true,
              salesDataAvailable: true,
              dailySales: [],
              fromDate: '2026-11-20',
              toDateExclusive: '2026-11-22',
            ),
          ),
        ),
      );
      expect(find.text('لا توجد مبيعات خلال الفترة المحددة'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-trend-painter')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('explains when payment rows cannot be plotted', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AdminTrendChart(
            payments: [
              {
                'created_at': '2026-11-19T09:00:00Z',
                'event_type': 'sale',
                'amount': 100,
              },
            ],
            arabic: false,
          ),
        ),
      ),
    );

    expect(
      find.text('No payment events recorded for this period.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('admin-trend-painter')), findsNothing);
  });

  testWidgets('plots events only with a server-provided Cairo hour', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AdminTrendChart(
            payments: [
              {
                'created_at': '2026-11-19T09:00:00Z',
                'cairo_hour': 11,
                'event_type': 'sale',
                'amount': 100,
              },
            ],
            arabic: true,
          ),
        ),
      ),
    );

    expect(
      find.text('لا توجد حركات دفع مسجلة في الفترة المحددة.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('admin-trend-painter')), findsOneWidget);
  });
}
