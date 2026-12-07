import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_rwa_page.dart';
import 'package:wartungstool/pages/rwa_inspection_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/rwa_excel_importer.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

Future<void> _clearRwaTables() async {
  final mDb = await DatabaseService.getDb();
  await mDb.delete('inspection_rwa_errors');
  await mDb.delete('inspection_rwa_settings');
  await mDb.delete('inspection_rwa');
  await mDb.delete('rwa_systems');
  await mDb.delete('inspections', where: 'assetType = ?', whereArgs: ['rwa']);

  final lDb = await LocalDatabaseService.getDb();
  await lDb.delete('inspection_rwa_errors');
  await lDb.delete('inspection_rwa_settings');
  await lDb.delete('inspection_rwa');
  await lDb.delete('rwa_systems');
  await lDb.delete('inspections', where: 'assetType = ?', whereArgs: ['rwa']);
}

Future<void> _pumpUntilLoaded(WidgetTester tester) async {
  for (int i = 0; i < 40; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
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
  RwaOptionsService.setTestMode(true);

  group('RwaSystem.generateAlias', () {
    test('uses Project Number (without P-) + Address + Building/Floor/Room, never Auftragsnummer/RWA/Kunde', () {
      // Multi-line PAE-Labor addresses (Hohe-Schar-Str. 36)
      expect(
        RwaSystem.generateAlias(
          projectNumber: '26-14517-AB P-000893',
          objectAddress:
              'PAE-Labor, Gebäude "G"   -   Anlage 1 - M-PIC-Ost\nHohe-Schar-Str. 36, 21107 Hamburg',
          building: 'Gebäude G',
          room: 'M-PIC-Ost',
        ),
        equals('000893-HoheScharStr36-G-MPICOst'),
      );
      expect(
        RwaSystem.generateAlias(
          projectNumber: 'P-000893',
          objectAddress:
              'PAE-Labor, Gebäude "A"   -   Anlage 1 - Treppenhaus 2\nHohe-Schar-Str. 36, 21107 Hamburg',
          building: 'Gebäude A',
          room: 'Treppenhaus 2',
        ),
        equals('000893-HoheScharStr36-A-TH2'),
      );
      expect(
        RwaSystem.generateAlias(
          projectNumber: 'P-000893',
          objectAddress:
              'PAE-Labor, Gebäude "D"   -   Anlage 1 - Town Hall\nHohe-Schar-Str. 36, 21107 Hamburg',
          building: 'Gebäude D',
          floor: 'Dach',
          room: 'Town Hall',
        ),
        equals('000893-HoheScharStr36-D-Dach-TownHall'),
      );

      // Single-line Deichstraße addresses + extra leading-zero normalization (P-0000623 -> 000623)
      expect(
        RwaSystem.generateAlias(
          projectNumber: 'P-000623',
          objectAddress: 'Deichstraße 21, 20457 Hamburg',
        ),
        equals('000623-Deichstr21'),
      );
      expect(
        RwaSystem.generateAlias(
          projectNumber: 'P-0000623',
          objectAddress: 'Deichstraße 25, 20457 Hamburg',
        ),
        equals('000623-Deichstr25'),
      );

      // Pure Auftragsnummer (with AB, no P-) must NEVER be used as project number
      expect(
        RwaSystem.generateAlias(
          projectNumber: '26-14517-AB',
          objectAddress: 'Deichstraße 27, 20457 Hamburg',
        ),
        equals('Deichstr27'),
      );
    });
  });

  group('RWA Database Alias & Barcode Uniqueness / Preservation / Deduplication', () {
    test('Master DB: excludeRwaSystemId, ensureUniqueRwaAlias & updateRwaSystemAlias preserves provisionalAlias', () async {
      await _clearRwaTables();

      final id1 = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-000893',
        systemAlias: '000893-HoheScharStr36-G-TH1',
        provisionalAlias: null,
        systemType: 'elektromotorisch',
        objectAddress: 'Hohe-Schar-Str. 36, 21107 Hamburg',
      ));
      final id2 = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-000893',
        systemAlias: '000893-HoheScharStr36-A-TH2',
        provisionalAlias: '000893-HoheScharStr36-A-TH2',
        systemType: 'CO2',
        objectAddress: 'Hohe-Schar-Str. 36, 21107 Hamburg',
      ));

      // Self-exclusion returns null; without exclusion finds system 1
      expect(
        await DatabaseService.findRwaSystemByBarcode('000893-HoheScharStr36-G-TH1',
            excludeRwaSystemId: id1),
        isNull,
      );
      expect(
        (await DatabaseService.findRwaSystemByBarcode('000893-HoheScharStr36-G-TH1',
                excludeRwaSystemId: id2))
            ?.id,
        equals(id1),
      );

      // Deduplication appends -2 when collision exists
      expect(
        await DatabaseService.ensureUniqueRwaAlias('000893-HoheScharStr36-G-TH1'),
        equals('000893-HoheScharStr36-G-TH1-2'),
      );

      // Updating system 1 to physical barcode preserves old systemAlias into provisionalAlias
      await DatabaseService.updateRwaSystemAlias(id1, 'PHYS-RWA-100');
      final updated1 = await DatabaseService.getRwaSystemById(id1);
      expect(updated1?.systemAlias, equals('PHYS-RWA-100'));
      expect(updated1?.provisionalAlias, equals('000893-HoheScharStr36-G-TH1'));

      // Subsequent scan keeps original provisionalAlias intact
      await DatabaseService.updateRwaSystemAlias(id1, 'PHYS-RWA-200');
      final updatedAgain = await DatabaseService.getRwaSystemById(id1);
      expect(updatedAgain?.systemAlias, equals('PHYS-RWA-200'));
      expect(updatedAgain?.provisionalAlias, equals('000893-HoheScharStr36-G-TH1'));

      // Conflict against another system's provisionalAlias or systemAlias throws
      expect(
        () => DatabaseService.updateRwaSystemAlias(id2, 'PHYS-RWA-200'),
        throwsException,
      );
      expect(
        () => DatabaseService.updateRwaSystemAlias(id2, '000893-HoheScharStr36-G-TH1'),
        throwsException,
      );
    });

    test('Local DB: excludeRwaSystemId, ensureUniqueRwaAlias & updateRwaSystemAlias preserves provisionalAlias', () async {
      await _clearRwaTables();

      final id1 = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-000623',
        systemAlias: '000623-Deichstr21',
        provisionalAlias: null,
        systemType: 'CO2',
        objectAddress: 'Deichstraße 21, 20457 Hamburg',
      ));
      final id2 = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-000623',
        systemAlias: '000623-Deichstr23',
        provisionalAlias: '000623-Deichstr23',
        systemType: 'CO2',
        objectAddress: 'Deichstraße 23, 20457 Hamburg',
      ));

      expect(
        await LocalDatabaseService.findRwaSystemByBarcode('000623-Deichstr21',
            excludeRwaSystemId: id1),
        isNull,
      );
      expect(
        (await LocalDatabaseService.findRwaSystemByBarcode('000623-Deichstr21',
                excludeRwaSystemId: id2))
            ?.id,
        equals(id1),
      );

      expect(
        await LocalDatabaseService.ensureUniqueRwaAlias('000623-Deichstr21'),
        equals('000623-Deichstr21-2'),
      );

      await LocalDatabaseService.updateRwaSystemAlias(id1, 'LOCAL-PHYS-01');
      final updated1 = await LocalDatabaseService.getRwaSystemById(id1);
      expect(updated1?.systemAlias, equals('LOCAL-PHYS-01'));
      expect(updated1?.provisionalAlias, equals('000623-Deichstr21'));

      expect(
        () => LocalDatabaseService.updateRwaSystemAlias(id2, 'LOCAL-PHYS-01'),
        throwsException,
      );
    });
  });

  group('RwaExcelImporter real test_data/RWA-Anlagen alias composition', () {
    test('imports all 9 real RWA Excel files with stable, unique Project+Address aliases (no AB/RWA/Kunde)', () async {
      final dir = Directory('test/test_data/RWA-Anlagen');
      if (!await dir.exists()) return;

      await _clearRwaTables();
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) {
            final name = f.uri.pathSegments.last;
            return !name.startsWith(r'~$') &&
                name.toLowerCase().endsWith('.xlsx');
          })
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      expect(files.length, equals(9));

      for (final f in files) {
        await RwaExcelImporter.importFromFile(f);
      }

      final db = await DatabaseService.getDb();
      final rows = await db.query('rwa_systems', orderBy: 'id ASC');
      final allSystems = rows.map(RwaSystem.fromMap).toList();
      // 9 files represent 8 distinct RWA systems (Deichstraße 21 final + Kunde share 000623-Deichstr21)
      expect(allSystems.length, equals(8));

      final aliases = allSystems.map((s) => s.provisionalAlias!).toSet();
      expect(aliases.length, equals(8));

      for (final s in allSystems) {
        final a = s.provisionalAlias ?? '';
        expect(a, isNotEmpty);
        expect(s.systemAlias, equals(a));
        expect(a.toUpperCase(), isNot(contains('-AB')));
        expect(a.toUpperCase(), isNot(contains('RWA')));
        expect(a.toUpperCase(), isNot(contains('KUNDE')));
        expect(a.toUpperCase(), isNot(startsWith('P-')));
      }

      expect(
        aliases,
        containsAll([
          '000893-HoheScharStr36-G-MPICOst',
          '000893-HoheScharStr36-C',
          '000893-HoheScharStr36-D-TownHall',
          '000893-HoheScharStr36-A-TH2',
          '000623-Deichstr21',
          '000623-Deichstr23',
          '000623-Deichstr25',
          '000623-Deichstr27',
        ]),
      );
    });
  });

  group('RwaInspectionPage Alias & Barcode Edit Rules (Parity with Doors)', () {
    testWidgets(
        'Inspector mode: Alias is read-only, Barcode is editable with scanner and preserves Alias on save',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ids = await tester.runAsync(() async {
        await _clearRwaTables();
        await RwaOptionsService.ensureLoaded();
        final lDb = await LocalDatabaseService.getDb();
        final inspId = await lDb.insert('inspections', {
          'clientName': 'Kunde RWA',
          'objectAddress': 'Hohe-Schar-Str. 36, 21107 Hamburg',
          'jobNumber': '26-14517-AB',
          'projectNumber': 'P-000893',
          'date': '2026-12-04',
          'assetType': 'rwa',
        });

        await LocalDatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-000893',
          systemAlias: 'EXISTING-RWA-BC',
          provisionalAlias: '000893-HoheScharStr36-G',
          systemType: 'CO2',
          objectAddress: 'Hohe-Schar-Str. 36, 21107 Hamburg',
          building: 'Gebäude G',
        ));

        final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-000893',
          systemAlias: '000893-HoheScharStr36-A-TH2',
          provisionalAlias: '000893-HoheScharStr36-A-TH2',
          systemType: 'elektromotorisch',
          objectAddress: 'Hohe-Schar-Str. 36, 21107 Hamburg',
          building: 'Gebäude A',
          floor: 'Dach',
          room: 'TH2',
        ));
        return (inspId, rwaId);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: RwaInspectionPage(
            rwaSystemId: ids!.$2,
            inspectionId: ids.$1,
            isManagerMode: false,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      final aliasFieldFinder = find.widgetWithText(TextField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextField, 'Barcode');
      expect(aliasFieldFinder, findsOneWidget);
      expect(barcodeFieldFinder, findsOneWidget);

      final aliasField = tester.widget<TextField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextField>(barcodeFieldFinder);

      expect(aliasField.enabled, isFalse);
      expect(barcodeField.enabled, isTrue);
      expect(barcodeField.maxLength, equals(32));

      expect(
        find.descendant(
          of: barcodeFieldFinder,
          matching: find.byIcon(Icons.qr_code_scanner),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: aliasFieldFinder,
          matching: find.byIcon(Icons.qr_code_scanner),
        ),
        findsNothing,
      );

      expect(aliasField.controller?.text, equals('000893-HoheScharStr36-A-TH2'));
      expect(barcodeField.controller?.text, equals('000893-HoheScharStr36-A-TH2'));

      // Duplicate barcode blocked on save
      await tester.enterText(barcodeFieldFinder, 'EXISTING-RWA-BC');
      await tester.pumpAndSettle();

      final saveBtn = find.text('Speichern').first;
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      expect(find.text('Barcode bereits vergeben'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Unique physical barcode saves and preserves provisionalAlias
      await tester.enterText(barcodeFieldFinder, 'INSP-RWA-QR-77');
      await tester.pumpAndSettle();
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);

      RwaSystem? saved;
      for (int i = 0; i < 40; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
          saved = await LocalDatabaseService.findRwaSystemByBarcode('INSP-RWA-QR-77');
        });
        await tester.pump();
        if (saved != null) break;
      }

      expect(saved, isNotNull);
      expect(saved!.systemAlias, equals('INSP-RWA-QR-77'));
      expect(saved!.provisionalAlias, equals('000893-HoheScharStr36-A-TH2'));
    });

    testWidgets(
        'Manager mode: both Alias and Barcode are editable in RwaInspectionPage',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ids = await tester.runAsync(() async {
        await _clearRwaTables();
        await RwaOptionsService.ensureLoaded();
        final mDb = await DatabaseService.getDb();
        final inspId = await mDb.insert('inspections', {
          'clientName': 'Kunde M',
          'objectAddress': 'Deichstraße 21, 20457 Hamburg',
          'jobNumber': '26-15443-AB',
          'projectNumber': 'P-000623',
          'date': '2026-12-04',
          'assetType': 'rwa',
        });

        final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-000623',
          systemAlias: '000623-Deichstr21',
          provisionalAlias: '000623-Deichstr21',
          systemType: 'CO2',
          objectAddress: 'Deichstraße 21, 20457 Hamburg',
        ));
        return (inspId, rwaId);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: RwaInspectionPage(
            rwaSystemId: ids!.$2,
            inspectionId: ids.$1,
            isManagerMode: true,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      final aliasFieldFinder = find.widgetWithText(TextField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextField, 'Barcode');
      final aliasField = tester.widget<TextField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextField>(barcodeFieldFinder);

      expect(aliasField.enabled, isTrue);
      expect(barcodeField.enabled, isTrue);

      await tester.enterText(aliasFieldFinder, '000623-Deichstr21-MGR');
      await tester.enterText(barcodeFieldFinder, 'MGR-RWA-BC-99');
      await tester.pumpAndSettle();

      final saveBtn = find.text('Speichern').first;
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);

      RwaSystem? saved;
      for (int i = 0; i < 40; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
          saved = await DatabaseService.findRwaSystemByBarcode('MGR-RWA-BC-99');
        });
        await tester.pump();
        if (saved != null) break;
      }

      expect(saved, isNotNull);
      expect(saved!.systemAlias, equals('MGR-RWA-BC-99'));
      expect(saved!.provisionalAlias, equals('000623-Deichstr21-MGR'));
    });
  });

  group('NewRwaPage Alias & Barcode Edit Rules (Parity with Doors)', () {
    testWidgets(
        'Inspector mode: pre-fills Project+Address Alias (read-only), Barcode editable with scanner',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final inspId = await tester.runAsync(() async {
        await _clearRwaTables();
        await RwaOptionsService.ensureLoaded();
        final lDb = await LocalDatabaseService.getDb();
        return await lDb.insert('inspections', {
          'clientName': 'Kunde New',
          'objectAddress': 'Deichstraße 21, 20457 Hamburg',
          'jobNumber': '26-99001-AB',
          'projectNumber': 'P-009901',
          'date': '2026-12-04',
          'assetType': 'rwa',
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          home: NewRwaPage(
            inspectionId: inspId!,
            isManagerMode: false,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      final aliasFieldFinder = find.widgetWithText(TextFormField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextFormField, 'Barcode');
      final aliasField = tester.widget<TextFormField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextFormField>(barcodeFieldFinder);

      expect(aliasField.enabled, isFalse);
      expect(barcodeField.enabled, isTrue);
      expect(
        find.descendant(
          of: barcodeFieldFinder,
          matching: find.byIcon(Icons.qr_code_scanner),
        ),
        findsOneWidget,
      );
      expect(aliasField.controller?.text, equals('009901-Deichstr21'));
      expect(barcodeField.controller?.text, equals('009901-Deichstr21'));
    });

    testWidgets(
        'Manager mode: auto-generates Project+Address+Building+Room Alias, blocks duplicate barcode, saves both fields',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final inspId = await tester.runAsync(() async {
        await _clearRwaTables();
        await RwaOptionsService.ensureLoaded();
        final mDb = await DatabaseService.getDb();
        final id = await mDb.insert('inspections', {
          'clientName': 'Kunde New Mgr',
          'objectAddress': 'Hohe-Schar-Str. 36, 21107 Hamburg',
          'jobNumber': '26-99002-AB',
          'projectNumber': 'P-009902',
          'date': '2026-12-04',
          'assetType': 'rwa',
        });

        await DatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-009902',
          systemAlias: 'DUP-RWA-BC',
          provisionalAlias: '009902-HoheScharStr36-OLD',
          systemType: 'CO2',
          objectAddress: 'Hohe-Schar-Str. 36, 21107 Hamburg',
        ));
        return id;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: NewRwaPage(
            inspectionId: inspId!,
            isManagerMode: true,
            isReadOnly: false,
          ),
        ),
      );
      await _pumpUntilLoaded(tester);

      final aliasFieldFinder = find.widgetWithText(TextFormField, 'Alias');
      final barcodeFieldFinder = find.widgetWithText(TextFormField, 'Barcode');
      final buildingFieldFinder = find.widgetWithText(TextFormField, 'Gebäude');
      final roomFieldFinder = find.widgetWithText(TextFormField, 'Raum');

      final aliasField = tester.widget<TextFormField>(aliasFieldFinder);
      final barcodeField = tester.widget<TextFormField>(barcodeFieldFinder);
      expect(aliasField.enabled, isTrue);
      expect(barcodeField.enabled, isTrue);

      await tester.enterText(buildingFieldFinder, 'Gebäude G');
      await tester.enterText(roomFieldFinder, 'Treppenhaus 2');
      await tester.pumpAndSettle();
      expect(aliasField.controller?.text, equals('009902-HoheScharStr36-G-TH2'));
      expect(barcodeField.controller?.text, equals('009902-HoheScharStr36-G-TH2'));

      // Duplicate barcode blocked
      await tester.enterText(barcodeFieldFinder, 'DUP-RWA-BC');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      expect(find.text('Barcode bereits vergeben'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Unique barcode saves and preserves provisionalAlias
      await tester.enterText(barcodeFieldFinder, 'NEW-RWA-PHYS-42');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check));

      RwaSystem? saved;
      for (int i = 0; i < 40; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
          saved = await DatabaseService.findRwaSystemByBarcode('NEW-RWA-PHYS-42');
        });
        await tester.pump();
        if (saved != null) break;
      }

      expect(saved, isNotNull);
      expect(saved!.systemAlias, equals('NEW-RWA-PHYS-42'));
      expect(saved!.provisionalAlias, equals('009902-HoheScharStr36-G-TH2'));
    });
  });
}
