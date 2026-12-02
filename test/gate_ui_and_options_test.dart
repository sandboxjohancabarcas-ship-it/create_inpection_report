import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/door_options_manager_page.dart';
import 'package:wartungstool/pages/gate_inspection_page.dart';
import 'package:wartungstool/pages/manager_dashboard.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/gate_options_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';
import 'package:wartungstool/services/window_options_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    DoorOptionsService.setMockOptions({
      'doorType': {
        'options': ['?', 'T30-1 RS'],
        'default': '?'
      }
    });
    WindowOptionsService.setMockOptions({
      'windowType': {
        'options': ['?', 'DKR'],
        'default': '?'
      }
    });
    RwaOptionsService.setTestMode(true);
    GateOptionsService.setTestMode(true);
    GateOptionsService.resetToDefaults();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
  });

  Future<void> waitForLoadingToFinish(WidgetTester tester) async {
    for (int i = 0; i < 40; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
  }

  test('GateOptionsService supports add, update, remove, and resetToDefaults', () {
    GateOptionsService.addOption('manufacturers', 'TestTorbau GmbH');
    expect(GateOptionsService.getOptions('manufacturers'),
        contains('TestTorbau GmbH'));

    final updated = GateOptionsService.updateOption(
        'manufacturers', 'TestTorbau GmbH', 'TestTorbau AG');
    expect(updated, isTrue);
    expect(GateOptionsService.getOptions('manufacturers'),
        contains('TestTorbau AG'));
    expect(GateOptionsService.getOptions('manufacturers'),
        isNot(contains('TestTorbau GmbH')));

    final removed =
        GateOptionsService.removeOption('manufacturers', 'TestTorbau AG');
    expect(removed, isTrue);
    expect(GateOptionsService.getOptions('manufacturers'),
        isNot(contains('TestTorbau AG')));

    GateOptionsService.resetToDefaults();
    expect(GateOptionsService.getOptions('manufacturers'), contains('EFAFLEX'));
  });

  testWidgets('DoorOptionsManagerPage supports full CRUD for Tore', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: DoorOptionsManagerPage(initialAssetType: 'gate')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tore-Stammdaten'), findsOneWidget);
    expect(find.text('Neue Tor-Option'), findsOneWidget);
    expect(find.text('Tore (8)'), findsOneWidget);
    expect(find.text('Sektionaltor'), findsOneWidget);

    await tester.tap(find.text('Neue Tor-Option'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(TextField)),
      'Schnelllauftor Test',
    );
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(GateOptionsService.getOptions('gateCategories'),
        contains('Schnelllauftor Test'));
  });

  testWidgets('ManagerDashboard filters Tore-Fehler in object dropdown', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      await DatabaseService.clearErrorCatalog();
      await DatabaseService.checkAndInitializeGateCatalog(force: true);
    });

    await tester.pumpWidget(const MaterialApp(home: ManagerDashboard()));
    await waitForLoadingToFinish(tester);

    // Open asset type dropdown and select Tore-Fehler
    final dropdown = find.byKey(const ValueKey('asset_type_filter_door'));
    expect(dropdown, findsOneWidget);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();

    final gateOption = find.textContaining('Tore-Fehler');
    expect(gateOption, findsWidgets);
    await tester.tap(gateOption.last);
    await tester.pumpAndSettle();

    expect(find.text('Katalog-Statistik Tore'), findsOneWidget);
    expect(find.text('Neuer Tor-Fehler'), findsOneWidget);
    expect(find.textContaining('TOR-'), findsWidgets);
  });

  testWidgets('GateInspectionPage displays all 4 result buttons (i.O., Mangel, n.v., n.e.)',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late int inspId;
    late int gateId;

    await tester.runAsync(() async {
      final db = await DatabaseService.getDb();
      await db.delete('inspection_gate_errors');
      await db.delete('inspection_gate_settings');
      await db.delete('inspection_gate');
      await db.delete('gate_systems');
      await db.delete('inspections');

      inspId = await DatabaseService.insertInspection({
        'clientName': 'Test Kunde',
        'objectAddress': 'Hohe-Schaar-Str. 36',
        'date': '2025-09-12',
        'jobNumber': '25-12904-AB',
        'projectNumber': 'P-000893',
        'inspectorName': 'M.Friedrich',
        'assetType': 'gate',
      });
      gateId = await DatabaseService.insertGateSystem(GateSystem(
        gateAlias: 'TOR-F0110',
        projectNumber: 'P-000893',
        gateNumber: 'F0110',
        gateCategory: 'Kühlraumschiebetor',
        templateType: GateSystem.templateSchiebetor,
        manufacturer: 'EMS',
      ));
      final jId = await DatabaseService.insertInspectionGate({
        'inspectionId': inspId,
        'gateSystemId': gateId,
        'status': 'Pending',
      });
      await DatabaseService.saveGateInspectionSettings(jId, [
        GateInspectionSetting(
          inspectionGateId: jId,
          categoryName: 'Funktionsprüfung',
          settingName: 'Schließgeschwindigkeit einstellen',
          result: GateInspectionSetting.resultNotRequired,
          rawResult: 'n.e',
          sortOrder: 0,
        ),
      ]);
    });

    await tester.pumpWidget(MaterialApp(
      home: GateInspectionPage(
        gateSystemId: gateId,
        inspectionId: inspId,
        isManagerMode: true,
      ),
    ));
    await waitForLoadingToFinish(tester);

    expect(find.text('Inspektionsdaten'), findsOneWidget);
    expect(find.text('Tor-System'), findsOneWidget);
    expect(find.text('Einrichtung / Prüfcheckliste'), findsOneWidget);
    expect(find.text('i.O.'), findsWidgets);
    expect(find.text('Mangel'), findsWidgets);
    expect(find.text('n.v.'), findsWidgets);
    expect(find.text('n.e.'), findsWidgets);
  });
}
