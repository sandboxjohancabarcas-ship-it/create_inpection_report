import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/error_catalog.dart';
import 'package:wartungstool/pages/manager_dashboard.dart';
import 'package:wartungstool/services/database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final db = await DatabaseService.getDb();
    await db.delete('error_catalog');

    await DatabaseService.insertErrorCatalog(ErrorCatalog(
      code: '1.01',
      description: 'Türschließer defekt',
      category: 'Schließer',
      severity: 'high',
      assetType: 'door',
      status: 'Approved',
    ));
    await DatabaseService.insertErrorCatalog(ErrorCatalog(
      code: '9.01',
      description: 'Fenstergriff lose',
      category: 'Beschläge',
      severity: 'medium',
      assetType: 'window',
      status: 'Approved',
    ));
    await DatabaseService.insertErrorCatalog(ErrorCatalog(
      code: 'RWA-FT-001',
      description: 'Feuertaster korrodiert',
      category: 'Feuertaster',
      severity: 'high',
      assetType: 'rwa',
      status: 'Approved',
    ));
    await DatabaseService.insertErrorCatalog(ErrorCatalog(
      code: 'RWA-AK-001',
      description: 'Notstromakkus überaltert',
      category: 'Notstromversorgung',
      severity: 'critical',
      assetType: 'rwa',
      status: 'Approved',
    ));
    await DatabaseService.insertErrorCatalog(ErrorCatalog(
      code: 'TOR-ST-004',
      description: 'Steuerung verändert – kein Totmannbetrieb',
      category: 'Steuerung',
      severity: 'critical',
      assetType: 'gate',
      status: 'Approved',
    ));
  });

  tearDown(() async {
    await DatabaseService.closeDb();
  });

  testWidgets(
      'ManagerDashboard separates Door, Window, and RWA errors via dropdown menu',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ManagerDashboard()));
    for (int i = 0; i < 30; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    // Default selection: Doors only (RWA and Window errors must be filtered out)
    expect(find.text('1.01'), findsOneWidget);
    expect(find.text('Türschließer defekt'), findsOneWidget);
    expect(find.text('9.01'), findsNothing);
    expect(find.text('RWA-FT-001'), findsNothing);
    expect(find.text('Katalog-Statistik Türen'), findsOneWidget);
    expect(find.text('Neuer Tür-Fehler'), findsOneWidget);

    // Open object dropdown and select RWA-Anlagen-Fehler
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RWA-Anlagen-Fehler (2)').last);
    await tester.pumpAndSettle();

    expect(find.text('RWA-FT-001'), findsOneWidget);
    expect(find.text('RWA-AK-001'), findsOneWidget);
    expect(find.text('Feuertaster korrodiert'), findsOneWidget);
    expect(find.text('1.01'), findsNothing);
    expect(find.text('9.01'), findsNothing);
    expect(find.text('Katalog-Statistik RWA-Anlagen'), findsOneWidget);
    expect(find.text('Neuer RWA-Fehler'), findsOneWidget);
    expect(find.text('RWA-Anlage'), findsNWidgets(2));

    // Filter by RWA category chip
    await tester.tap(find.widgetWithText(FilterChip, 'Notstromversorgung'));
    await tester.pumpAndSettle();
    expect(find.text('RWA-AK-001'), findsOneWidget);
    expect(find.text('RWA-FT-001'), findsNothing);

    // Reset category to Alle
    await tester.tap(find.widgetWithText(FilterChip, 'Alle'));
    await tester.pumpAndSettle();

    // Open dropdown and select Fenster-Fehler
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fenster-Fehler (1)').last);
    await tester.pumpAndSettle();

    expect(find.text('9.01'), findsOneWidget);
    expect(find.text('1.01'), findsNothing);
    expect(find.text('RWA-FT-001'), findsNothing);
    expect(find.text('Katalog-Statistik Fenster'), findsOneWidget);
    expect(find.text('Neuer Fenster-Fehler'), findsOneWidget);

    // Open dropdown and select Alle Objekte
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alle Objekte (5)').last);
    await tester.pumpAndSettle();

    expect(find.text('1.01'), findsOneWidget);
    expect(find.text('9.01'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('RWA-AK-001'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('RWA-AK-001'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('RWA-FT-001'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('RWA-FT-001'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('TOR-ST-004'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('TOR-ST-004'), findsOneWidget);
    expect(find.text('Katalog-Statistik Türen'), findsOneWidget);
    expect(find.text('Katalog-Statistik Fenster'), findsOneWidget);
    expect(find.text('Katalog-Statistik RWA-Anlagen'), findsOneWidget);
    expect(find.text('Katalog-Statistik Tore'), findsOneWidget);
  });
}
