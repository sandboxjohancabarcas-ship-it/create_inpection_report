import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_window_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

Future<void> _clearWindowTables() async {
  final db = await DatabaseService.getDb();
  await db.delete('inspection_window_errors');
  await db.delete('inspection_windows');
  await db.delete('windows');
  await db.delete('inspections');

  try {
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('inspection_window_errors');
    await ldb.delete('inspection_windows');
    await ldb.delete('windows');
    await ldb.delete('inspections');
  } catch (_) {}
}

Future<void> _pumpUntilLoaded(WidgetTester tester) async {
  for (int i = 0; i < 40; i++) {
    await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Window.splitFloorAndNumber', () {
    test('splits numeric floor-window format (FF-NNN) cleanly', () {
      final r1 = Window.splitFloorAndNumber('01-001', fallbackFloor: '1.OG');
      expect(r1.windowNumber, equals('001'));
      expect(r1.floor, equals('1.OG'));

      final r2 = Window.splitFloorAndNumber('03-044');
      expect(r2.windowNumber, equals('044'));
      expect(r2.floor, equals('3.OG'));

      final r3 = Window.splitFloorAndNumber('00-005');
      expect(r3.windowNumber, equals('005'));
      expect(r3.floor, equals('EG'));
    });

    test('splits named floor prefixes (1.OG-12, EG-05, UG-3, 2.UG-04)', () {
      final r1 = Window.splitFloorAndNumber('1.OG-12');
      expect(r1.windowNumber, equals('12'));
      expect(r1.floor, equals('1.OG'));

      final r2 = Window.splitFloorAndNumber('EG-05');
      expect(r2.windowNumber, equals('05'));
      expect(r2.floor, equals('EG'));

      final r3 = Window.splitFloorAndNumber('UG-3', fallbackFloor: 'UG');
      expect(r3.windowNumber, equals('3'));
      expect(r3.floor, equals('UG'));

      final r4 = Window.splitFloorAndNumber('2.UG-04');
      expect(r4.windowNumber, equals('04'));
      expect(r4.floor, equals('2.UG'));
    });

    test('preserves pure window number and fallback floor when no prefix exists', () {
      final r = Window.splitFloorAndNumber('15', fallbackFloor: '2. og');
      expect(r.windowNumber, equals('15'));
      expect(r.floor, equals('2.OG'));
    });
  });

  group('Customer Excel Export splits Fenster Nr. and Etage columns', () {
    setUp(() async {
      await _clearWindowTables();
    });

    test('exports separate Fenster Nr. and Etage columns from combined windowNumber', () async {
      final db = await DatabaseService.getDb();
      final inspId = await db.insert('inspections', {
        'clientName': 'Split Export Kunde',
        'objectAddress': 'Testweg 1, 20095 Hamburg',
        'inspectorName': 'Prüfer',
        'jobNumber': '26-10001-AB',
        'projectNumber': 'P-001001',
        'date': '2026-12-04',
        'assetType': 'window',
      });

      final w1 = await db.insert('windows', {
        'windowAlias': 'PHYS-BC-001',
        'provisionalAlias': 'F-001001-1.OG-12',
        'windowNumber': '1.OG-12',
        'floor': '',
        'roomNumber': '101',
        'roomDesignation': 'Büro',
        'windowType': 'DKR',
        'material': 'Alu',
        'windowFunctionOK': 1,
        'hasRaffstore': 0,
      });
      final w2 = await db.insert('windows', {
        'windowAlias': 'F-001001-03-044',
        'provisionalAlias': 'F-001001-03-044',
        'windowNumber': '03-044',
        'floor': '',
        'roomNumber': '305',
        'roomDesignation': 'Flur',
        'windowType': 'DKL',
        'material': 'Holz',
        'windowFunctionOK': 1,
        'hasRaffstore': 0,
      });
      final w3 = await db.insert('windows', {
        'windowAlias': 'F-001001-EG-05',
        'provisionalAlias': 'F-001001-EG-05',
        'windowNumber': 'EG-05',
        'floor': 'EG',
        'roomNumber': '002',
        'roomDesignation': 'Eingang',
        'windowType': 'Fest',
        'material': 'Alu',
        'windowFunctionOK': 1,
        'hasRaffstore': 0,
      });

      for (final wid in [w1, w2, w3]) {
        await db.insert('inspection_windows', {
          'inspectionId': inspId,
          'windowId': wid,
          'status': 'Inspected',
          'notes': '',
        });
      }

      final outPath =
          '${Directory.systemTemp.path}/test_split_win_${DateTime.now().microsecondsSinceEpoch}.xlsx';
      final file =
          await ExcelExportService.exportSingleInspection(inspId, outPath);
      expect(file.existsSync(), isTrue);

      final decoder = SpreadsheetDecoder.decodeBytes(file.readAsBytesSync());
      final table = decoder.tables.values.first;

      // Collect exported (Fenster Nr., Etage) pairs from rows 3..5
      final exportedPairs = <(String, String)>[];
      for (int r = 3; r <= 5; r++) {
        exportedPairs.add((
          table.rows[r][0]?.toString().trim() ?? '',
          table.rows[r][1]?.toString().trim() ?? '',
        ));
      }

      expect(exportedPairs, contains(('12', '1.OG')));
      expect(exportedPairs, contains(('044', '3.OG')));
      expect(exportedPairs, contains(('05', 'EG')));

      try {
        file.deleteSync();
      } catch (_) {}
    });
  });

  group('NewWindowPage Alias & Barcode Edit Rules (Parity with Doors)', () {
    testWidgets(
        'Inspector mode: Alias is read-only, Barcode is editable with scanner button',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final inspId = await tester.runAsync(() async {
        await _clearWindowTables();
        final ldb = await LocalDatabaseService.getDb();
        return await ldb.insert('inspections', {
          'clientName': 'Kunde A',
          'objectAddress': 'Straße 1',
          'jobNumber': '26-20001-AB',
          'projectNumber': 'P-002001',
          'date': '2026-12-04',
          'assetType': 'window',
        });
      });

      final existingWindow = Window(
        id: 1,
        windowNumber: '03-044',
        floor: '3.OG',
        roomNumber: '301',
        windowType: 'DKR',
        material: 'Alu',
        windowAlias: 'PHYS-WIN-999',
        provisionalAlias: 'F-002001-03-044',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: NewWindowPage(
            window: existingWindow,
            inspectionId: inspId!,
            isManagerMode: false,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      // Verify three separate fields exist
      final aliasFieldFinder = find.widgetWithText(TextFormField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextFormField, 'Barcode');
      final numberFieldFinder =
          find.widgetWithText(TextFormField, 'Fenster Nr. *');

      expect(aliasFieldFinder, findsOneWidget);
      expect(barcodeFieldFinder, findsOneWidget);
      expect(numberFieldFinder, findsOneWidget);

      // Inspector: Alias is read-only (disabled), Barcode is editable (enabled)
      final aliasField = tester.widget<TextFormField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextFormField>(barcodeFieldFinder);
      expect(aliasField.enabled, isFalse);
      expect(barcodeField.enabled, isTrue);

      // Verify scanner button is inside the Barcode field (not on Fenster Nr.)
      expect(
        find.descendant(
          of: barcodeFieldFinder,
          matching: find.byIcon(Icons.qr_code_scanner),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: numberFieldFinder,
          matching: find.byIcon(Icons.qr_code_scanner),
        ),
        findsNothing,
      );

      // Verify values: Alias shows provisionalAlias, Barcode shows windowAlias
      expect(aliasField.controller?.text, equals('F-002001-03-044'));
      expect(barcodeField.controller?.text, equals('PHYS-WIN-999'));
    });

    testWidgets(
        'Manager mode: both Alias and Barcode are editable, duplicate barcode is blocked on save',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final inspId = await tester.runAsync(() async {
        await _clearWindowTables();
        final db = await DatabaseService.getDb();
        final id = await db.insert('inspections', {
          'clientName': 'Kunde M',
          'objectAddress': 'Straße 2',
          'jobNumber': '26-20002-AB',
          'projectNumber': 'P-002002',
          'date': '2026-12-04',
          'assetType': 'window',
        });

        // Pre-insert another window holding barcode 'DUPLICATE-BC-1'
        await DatabaseService.insertWindow(Window(
          windowNumber: '01-001',
          floor: '1.OG',
          roomNumber: '101',
          windowType: 'DKR',
          material: 'Alu',
          windowAlias: 'DUPLICATE-BC-1',
          provisionalAlias: 'F-002002-01-001',
        ));
        return id;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: NewWindowPage(
            window: null,
            inspectionId: inspId!,
            isManagerMode: true,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      final aliasFieldFinder = find.widgetWithText(TextFormField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextFormField, 'Barcode');
      final numberFieldFinder =
          find.widgetWithText(TextFormField, 'Fenster Nr. *');

      final aliasField = tester.widget<TextFormField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextFormField>(barcodeFieldFinder);
      expect(aliasField.enabled, isTrue);
      expect(barcodeField.enabled, isTrue);

      // Enter Fenster Nr. -> auto-generates Alias and Barcode
      await tester.enterText(numberFieldFinder, '02-010');
      await tester.pumpAndSettle();
      expect(aliasField.controller?.text, equals('F-002002-02-010'));
      expect(barcodeField.controller?.text, equals('F-002002-02-010'));

      // Enter duplicate barcode -> Alias stays F-002002-02-010, save is blocked!
      await tester.enterText(barcodeFieldFinder, 'DUPLICATE-BC-1');
      await tester.pumpAndSettle();
      expect(aliasField.controller?.text, equals('F-002002-02-010'));

      final saveBtn = find.text('Speichern').first;
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      // Expect duplicate barcode warning dialog
      expect(find.text('Barcode bereits vergeben'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Change to a unique physical barcode and save -> preserves provisionalAlias
      await tester.enterText(barcodeFieldFinder, 'UNIQUE-PHYS-BC-2');
      await tester.pumpAndSettle();
      expect(barcodeField.controller?.text, equals('UNIQUE-PHYS-BC-2'));
      expect(aliasField.controller?.text, equals('F-002002-02-010'));

      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);

      Window? saved;
      for (int i = 0; i < 40; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
          saved = await DatabaseService.findWindowByBarcode('UNIQUE-PHYS-BC-2');
        });
        await tester.pump();
        if (saved != null) break;
      }

      expect(saved, isNotNull);
      expect(saved!.windowAlias, equals('UNIQUE-PHYS-BC-2'));
      expect(saved!.provisionalAlias, equals('F-002002-02-010'));
      expect(saved!.windowNumber, equals('02-010'));
    });
  });
}
