import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_window_page.dart';
import 'package:wartungstool/pages/window_error_management_page.dart';
import 'package:wartungstool/pages/window_history_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/window_options_service.dart';

class _TestPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  _TestPathProvider(this.dir);

  @override
  Future<String?> getApplicationSupportPath() async => dir.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir.path;

  @override
  Future<String?> getTemporaryPath() async => dir.path;

  @override
  Future<String?> getDownloadsPath() async => dir.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('deep_audit_win_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('error_catalog');
    WindowOptionsService.reset();
    WindowOptionsService.resetToDefaults();
  });

  tearDown(() async {
    WindowOptionsService.reset();
    try {
      final dbPath = await getDatabasesPath();
      final tempOptsFile = File(p.join(
          p.dirname(dbPath), 'WartungsTool', 'temp_window_properties.json'));
      if (tempOptsFile.existsSync()) tempOptsFile.deleteSync();
    } catch (_) {}
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase B2: Window Model, Catalog & OptionsService Parity', () {
    test('Window.copyWith(clearRaffstoreOK: true) clears raffstoreOK to null',
        () {
      final w = Window(
        windowNumber: '01-001',
        floor: '1.OG',
        roomNumber: '101',
        windowType: 'DKR',
        material: 'Alu',
        hasRaffstore: true,
        raffstoreOK: false,
      );
      final cleared = w.copyWith(
        hasRaffstore: false,
        clearRaffstoreOK: true,
      );
      expect(cleared.hasRaffstore, isFalse);
      expect(cleared.raffstoreOK, isNull);

      // Safe deserialization on loosely typed maps
      final parsed = Window.fromMap({
        'id': '42',
        'windowNumber': 105,
        'floor': 2,
        'roomNumber': 201,
        'windowFunctionOK': '1',
        'hasRaffstore': '0',
        'raffstoreOK': null,
      });
      expect(parsed.id, equals(42));
      expect(parsed.windowNumber, equals('105'));
      expect(parsed.floor, equals('2'));
      expect(parsed.roomNumber, equals('201'));
      expect(parsed.windowFunctionOK, isTrue);
      expect(parsed.hasRaffstore, isFalse);
      expect(parsed.raffstoreOK, isNull);
    });

    test(
        'WindowOptionsService persists deletions/renames across reload and does not mutate defaults',
        () async {
      WindowOptionsService.reset();
      await WindowOptionsService.load();

      expect(
          WindowOptionsService.getStringOptions('material'), contains('Alu'));
      expect(WindowOptionsService.addOption('material', 'Alu'), isFalse);
      expect(WindowOptionsService.addOption('material', 'Bronze'), isTrue);
      expect(WindowOptionsService.getStringOptions('material'),
          contains('Bronze'));

      // Remove a default option and rename another, then persist
      WindowOptionsService.removeOption('material', 'Holz');
      WindowOptionsService.updateOption('material', 'Alu', 'Aluminium');
      await WindowOptionsService.save();

      // Reload from disk: deleted 'Holz' MUST NOT resurrect; renamed 'Aluminium' persists
      WindowOptionsService.reset();
      await WindowOptionsService.load();

      final reloaded = WindowOptionsService.getStringOptions('material');
      expect(reloaded, contains('Aluminium'));
      expect(reloaded, contains('Bronze'));
      expect(reloaded, isNot(contains('Holz')));
      expect(reloaded, isNot(contains('Alu')));

      // Verify static fallback defaults were NOT mutated by our edits
      WindowOptionsService.reset();
      WindowOptionsService.resetToDefaults();
      final freshDefaults = WindowOptionsService.getStringOptions('material');
      expect(freshDefaults, contains('Holz'));
      expect(freshDefaults, contains('Alu'));
    });

    test('window_error_catalog.json contains all 7 migrated Raffstore codes',
        () {
      final winJson = jsonDecode(
        File('window_error_catalog.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final doorJson = jsonDecode(
        File('error_catalog.json').readAsStringSync(),
      ) as Map<String, dynamic>;

      const raffstoreCodes = [
        '14.1',
        '14.2',
        '14.3',
        '14.4',
        '14.20',
        '14.21',
        '14.22',
      ];
      for (final code in raffstoreCodes) {
        expect(winJson.containsKey(code), isTrue,
            reason: '$code must exist in window_error_catalog.json');
        expect((winJson[code] as Map)['assetType'], equals('window'));
        expect(doorJson.containsKey(code), isFalse,
            reason: '$code must be removed from error_catalog.json');
      }
    });
  });

  group('Phase B2: Window History, CursorWindow & Photo Attachments', () {
    test(
        'getWindowHistoryData excludes Hinweis, recognizes localized resolved statuses, and chunks >2MB attachments',
        () async {
      final db = await DatabaseService.getDb();
      final inspId = await db.insert('inspections', {
        'clientName': 'Historie Fenster GmbH',
        'objectAddress': 'Alsterweg 5, Hamburg',
        'date': '2026-10-15',
        'jobNumber': '26-WIN-HIST-01',
        'projectNumber': 'P-777001',
        'assetType': 'window',
      });

      final winId = await DatabaseService.insertWindow(Window(
        windowNumber: '02-010',
        floor: '2.OG',
        roomNumber: '210',
        roomDesignation: 'Büro',
        windowType: 'DKR',
        material: 'Alu',
        windowAlias: 'F-777001-02-010',
      ));

      final jId = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Pending',
      });

      // Verify updateInspectionWindowAttachments preserves 'Pending' status
      await DatabaseService.updateInspectionWindowAttachments(
        inspectionId: inspId,
        windowId: winId,
        attachments: 'photo_1_base64',
      );
      final statuses =
          await DatabaseService.getWindowInspectionStatuses(inspId);
      expect(statuses[winId], equals('Pending'));

      // Insert a resolved defect ('Erledigt'), a Hinweis notice ('20.1'), and a large >2MB attachment
      await db.insert('error_catalog', {
        'code': '9.1',
        'description': 'Öffnungssperre defekt',
        'category': 'Fensterbeschläge',
        'assetType': 'window',
        'status': 'Approved',
      });
      await db.insert('error_catalog', {
        'code': '20.1',
        'description': 'Hinweis: Fensterrahmen streichen',
        'category': 'Hinweise',
        'assetType': 'window',
        'status': 'Approved',
      });

      final largePayload =
          'A' * (2200 * 1024); // > 2 MB Android CursorWindow limit
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: jId,
        errorCode: '9.1',
        quantity: 1,
        severity: 'high',
        resolutionStatus: 'Erledigt',
        notes: 'Behoben am 16.10.2026',
        attachments: largePayload,
      ));
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: jId,
        errorCode: '20.1',
        quantity: 1,
        severity: 'Hinweis',
        resolutionStatus: 'open',
        notes: 'Hinweis zur Pflege',
      ));

      // Chunked reader retrieves full >2MB attachment intact
      final loadedErrors = await DatabaseService.getInspectionWindowErrors(jId);
      expect(loadedErrors.length, equals(2));
      final err91 = loadedErrors.firstWhere((e) => e.errorCode == '9.1');
      expect(err91.attachments.length, equals(largePayload.length));

      // History excludes Hinweis & recognizes 'Erledigt' as resolved -> green health
      final history = await DatabaseService.getWindowHistoryData(
        windowId: winId,
        windowAlias: 'F-777001-02-010',
      );
      expect(history, isNotNull);
      expect(history!['currentOpenErrors'], equals(0));
      expect(history['resolvedErrors'], equals(1));
      expect(history['healthStatus'], equals('green'));
    });

    testWidgets(
        'WindowHistoryPage renders green status for resolved-only + Hinweis-only inspection',
        (tester) async {
      late int winId;
      await tester.runAsync(() async {
        final db = await DatabaseService.getDb();
        final inspId = await db.insert('inspections', {
          'clientName': 'UI Historie Kunde',
          'objectAddress': 'Testweg 1',
          'date': '2026-10-15',
          'jobNumber': '26-WIN-UIH-1',
          'assetType': 'window',
        });
        winId = await DatabaseService.insertWindow(Window(
          windowNumber: '01-001',
          floor: '1.OG',
          roomNumber: '101',
          windowType: 'DKR',
          material: 'Alu',
          windowAlias: 'F-UIH-01-001',
        ));
        final jId = await DatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'Inspected',
        });
        await DatabaseService.insertInspectionWindowError(InspectionWindowError(
          inspectionWindowId: jId,
          errorCode: '9.1',
          quantity: 1,
          severity: 'high',
          notes: 'Behoben',
          resolutionStatus: 'Behoben',
        ));
        await DatabaseService.insertInspectionWindowError(InspectionWindowError(
          inspectionWindowId: jId,
          errorCode: '20.1',
          quantity: 1,
          severity: 'Hinweis',
          resolutionStatus: 'open',
          notes: 'Hinweis: Pflege',
        ));
      });

      await tester.pumpWidget(MaterialApp(
        home: WindowHistoryPage(
          windowId: winId,
          windowAlias: 'F-UIH-01-001',
          isManagerMode: true,
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      // Must show green Mängelfrei health status and NOT red "1 Mängel" / "2 Mängel"
      expect(find.textContaining('Mängelfrei'), findsWidgets);
      expect(find.text('1 Mängel'), findsNothing);
      expect(find.text('2 Mängel'), findsNothing);
      expect(find.textContaining('Behoben'), findsWidgets);
    });
  });

  group('Phase B2: NewWindowPage & WindowErrorManagementPage UI Guards', () {
    testWidgets(
        'NewWindowPage enforces DB lock and Inspector mode preserves DD.MM.YYYY date',
        (tester) async {
      late int inspId;
      await tester.runAsync(() async {
        final ldb = await LocalDatabaseService.getDb();
        inspId = await ldb.insert('inspections', {
          'clientName': 'Lock Test GmbH',
          'objectAddress': 'Sperrweg 9',
          'date': '15.10.2026',
          'jobNumber': '26-LOCK-WIN',
          'assetType': 'window',
          'isLocked': 1,
        });
      });

      await tester.pumpWidget(MaterialApp(
        home: NewWindowPage(
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly:
              false, // Even if caller didn't pass isReadOnly, DB lock must enforce it!
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      // Read-only lock banner is visible and DB date was NOT overwritten
      expect(find.textContaining('Schreibgeschützt'), findsWidgets);
      final inspAfter = await tester.runAsync(
        () => LocalDatabaseService.getInspectionById(inspId),
      );
      expect(inspAfter?['date'], equals('15.10.2026'));
    });

    testWidgets(
        'WindowErrorManagementPage handles read-only mode & non-canonical severities without crashing',
        (tester) async {
      late int inspId;
      late int winId;
      await tester.runAsync(() async {
        final db = await DatabaseService.getDb();
        inspId = await db.insert('inspections', {
          'clientName': 'Severity Test',
          'objectAddress': 'Teststr 2',
          'date': '2026-11-01',
          'jobNumber': '26-SEV-WIN',
          'assetType': 'window',
        });
        winId = await DatabaseService.insertWindow(Window(
          windowNumber: '01-005',
          floor: '1.OG',
          roomNumber: '105',
          windowType: 'DKR',
          material: 'Alu',
          windowAlias: 'F-SEV-01-005',
        ));
        final jId = await DatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'HasErrors',
        });
        await DatabaseService.insertInspectionWindowError(InspectionWindowError(
          inspectionWindowId: jId,
          errorCode: '9.1',
          quantity: 1,
          severity: 'minor', // legacy non-canonical severity
          resolutionStatus: 'Gelöst', // localized resolved status
          notes: 'Alt-Eintrag',
        ));
      });

      await tester.pumpWidget(MaterialApp(
        home: WindowErrorManagementPage(
          windowId: winId,
          inspectionId: inspId,
          windowNumber: '01-005',
          isManagerMode: true,
          isReadOnly: true,
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.textContaining('Schreibgeschützt'), findsWidgets);
      expect(find.byIcon(Icons.check_circle), findsWidgets);
      expect(find.text('9.1'), findsWidgets);
    });
  });

  group('Phase C1: Window Excel Export -> Re-Import Roundtrip Fidelity', () {
    test(
        'roundtrip preserves pipe metadata, catalog codes (no WIN_COL_*), defective Raffstore, numeric-floor alias, photos/resolved status, and excludes resolved & Hinweis from totals',
        () async {
      final db = await DatabaseService.getDb();
      await DatabaseService.checkAndInitializeWindowCatalog();

      final inspId = await db.insert('inspections', {
        'clientName': 'Roundtrip Fenster AG',
        'objectAddress': 'Elbchaussee 100, 22763 Hamburg',
        'date': '2026-09-04',
        'jobNumber': '26-55555-AB',
        'projectNumber': 'P-555555',
        'contactPerson': 'Frau Meyer',
        'inspectorName': 'Max Prüfer',
        'assetType': 'window',
      });

      final w1Id = await DatabaseService.insertWindow(Window(
        windowNumber: '03-044',
        floor: '3.OG',
        roomNumber: '',
        roomDesignation: 'Konferenz',
        windowType: 'DKR',
        material: 'Alu',
        wingDimensions: '1300x1550',
        fittings: 'Schüco',
        windowFunctionOK: false,
        hasRaffstore: true,
        raffstoreOK: false, // Defective Raffstore -> exports as 'Nein'
        windowAlias: 'F-555555-03-044',
      ));

      final w2Id = await DatabaseService.insertWindow(Window(
        windowNumber: '03-045',
        floor: '3.OG',
        roomNumber: '305',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Alu',
        wingDimensions: '1200x1400',
        fittings: 'Schüco',
        windowFunctionOK: true,
        hasRaffstore: false,
        raffstoreOK: null,
        windowAlias: 'F-555555-03-045',
      ));

      final j1Id = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': w1Id,
        'status': 'HasErrors',
        'notes': 'Wichtige Vor-Ort Notiz',
      });
      final j2Id = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': w2Id,
        'status': 'Inspected',
        'notes': '',
      });

      // Active billable defect on w1 (9.1) WITH inspector photo & notes
      final cat91 =
          (await DatabaseService.getAllErrorCatalog(assetType: 'window'))
              .firstWhere((e) => e.code == '9.1');
      final cat201 =
          (await DatabaseService.getAllErrorCatalog(assetType: 'window'))
              .firstWhere((e) => e.code == '20.1');
      final cat92 =
          (await DatabaseService.getAllErrorCatalog(assetType: 'window'))
              .firstWhere((e) => e.code == '9.2');

      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: j1Id,
        errorId: cat91.errorId,
        errorCode: '9.1',
        quantity: 2,
        severity: 'high',
        notes: 'Schere schwergängig',
        attachments: 'preserved_photo_data_base64',
        resolutionStatus: 'Open',
      ));
      // Resolved defect on w1 (9.2) -> MUST be excluded from Excel billable columns
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: j1Id,
        errorId: cat92.errorId,
        errorCode: '9.2',
        quantity: 1,
        severity: 'medium',
        notes: 'Erledigt',
        resolutionStatus: 'Behoben',
      ));
      // Advisory Hinweis on w2 (20.1) -> MUST be excluded from billable columns and placed in Anmerkung
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: j2Id,
        errorId: cat201.errorId,
        errorCode: '20.1',
        quantity: 1,
        severity: 'Hinweis',
        notes: 'Hinweis zur Reinigung',
        resolutionStatus: 'Open',
      ));

      // Export to Excel (filename intentionally has NO jobNumber/projectNumber to test Row 0 pipe bar parsing!)
      final exportPath = p.join(tempDir.path, 'fenster_roundtrip.xlsx');
      final exportedFile =
          await ExcelExportService.exportSingleInspection(inspId, exportPath);
      expect(exportedFile.existsSync(), isTrue);

      // Inspect exported workbook directly
      final decoder =
          SpreadsheetDecoder.decodeBytes(exportedFile.readAsBytesSync());
      final sheetName = decoder.tables.keys.first;
      final table = decoder.tables[sheetName]!;

      // Only 1 billable defect column (9.1) — 9.2 (Behoben) & 20.1 (Hinweis) excluded!
      // Fixed cols = 10, 1 defect col (col 10), Anmerkung col (col 11)
      expect(table.rows[2][10]?.toString(), contains('9.1'));
      expect(table.rows[1][11]?.toString(), equals('Anmerkung'));
      // w1 roomNumber is empty -> exported as '-' (NOT 'null')
      expect(table.rows[3][2]?.toString(), equals('-'));
      // w1 Raffstore defective -> exported as 'Nein'
      expect(table.rows[3][9]?.toString(), equals('Nein'));
      // w2 Hinweis appended to Anmerkung
      expect(table.rows[4][11]?.toString(), contains('Hinweis (20.1)'));
      // Summary row total for 9.1 == 2
      expect(table.rows[5][10]?.toString(), equals('2'));

      // Now re-import into the SAME DB and verify:
      // 1) No duplicate windows (numeric-floor '03-044' matched!)
      // 2) No duplicate WIN_COL_* catalog entries created!
      // 3) Defective Raffstore ('Nein') stayed hasRaffstore=true, raffstoreOK=false!
      // 4) Existing photo attachment & notes on 9.1 preserved!
      // 5) Metadata parsed cleanly from Row 0 pipe bar (clientName is NOT the entire pipe bar!)
      final reimportResult =
          await ExcelDataImporter.importFromFile(exportedFile);
      expect(reimportResult.assetType, equals('window'));
      // CustomerNormalizer strips legal suffix 'AG' -> 'Roundtrip Fenster' (NOT raw pipe bar!)
      expect(reimportResult.clientName, equals('Roundtrip Fenster'));
      expect(reimportResult.jobNumber, equals('26-55555-AB'));

      final allWins = await db.query('windows');
      expect(allWins.length, equals(2),
          reason:
              'Numeric-floor 03-044 must match existing window without creating 3.OG-044 duplicate');

      final w1After = await DatabaseService.getWindowByAlias('F-555555-03-044');
      expect(w1After, isNotNull);
      expect(w1After!.hasRaffstore, isTrue);
      expect(w1After.raffstoreOK, isFalse);

      final winCatalogAfter =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(winCatalogAfter.any((c) => c.code.startsWith('WIN_COL_')), isFalse,
          reason:
              'Exported 9.1 header must match existing catalog entry without creating WIN_COL_*');

      final errsAfter = await DatabaseService.getInspectionWindowErrors(j1Id);
      final err91After = errsAfter.firstWhere((e) => e.errorCode == '9.1');
      expect(err91After.attachments, equals('preserved_photo_data_base64'));
      expect(err91After.notes, equals('Schere schwergängig'));
    });

    test('Fehlerliste Codes skips title rows and single-digit date normalizes',
        () async {
      final excel = Excel.createExcel();
      excel.rename('Sheet1', '2025');

      final codesSheet = excel['Fehlerliste Codes'];
      codesSheet.appendRow([TextCellValue('Fehlerliste Codes')]);
      codesSheet.appendRow([TextCellValue('Code')]);
      codesSheet.appendRow([TextCellValue('Beschreibung')]);
      codesSheet.appendRow([TextCellValue('9.88-Testfehler Fenster')]);

      final sheet = excel['2025'];
      sheet.appendRow([
        TextCellValue(
            'Kunde: SingleDigit GmbH | Objekt: Teststr 7 | Datum: 4.9.2025 | Auftragsnr.: 25-77777-AB | Projekt: P-888888'),
      ]);
      sheet.appendRow([
        TextCellValue('Fenster Nr.'),
        TextCellValue('Etage'),
        TextCellValue('Raum Nr.'),
        TextCellValue('Sonstiges'),
        TextCellValue('Fenstertyp'),
        TextCellValue('Material'),
        TextCellValue('Flügelabmaße'),
        TextCellValue('Beschläge'),
        TextCellValue('Fenster in Ordnung'),
        TextCellValue('Raffstore in Ordnung'),
        TextCellValue('Anmerkung'),
      ]);
      sheet.appendRow([
        TextCellValue('01-001'),
        TextCellValue('1.OG'),
        TextCellValue('101'),
        TextCellValue('Büro'),
        TextCellValue('DKR'),
        TextCellValue('Alu'),
        TextCellValue('1200x1400'),
        TextCellValue('Schüco'),
        TextCellValue('J'),
        TextCellValue('Nein'),
        TextCellValue(''),
      ]);

      final f = File(p.join(tempDir.path, 'single_digit_date.xlsx'));
      await f.writeAsBytes(excel.save()!);

      final res = await ExcelDataImporter.importFromFile(f);
      expect(res.inspectionDate, equals('2025-09-04'));
      expect(res.clientName, equals('SingleDigit'));

      final catalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(catalog.any((c) => c.code == '9.88'), isTrue);
      expect(catalog.any((c) => c.code.startsWith('WIN_FL_')), isFalse,
          reason: 'Title rows in Fehlerliste Codes must be skipped');

      final win = await DatabaseService.getWindowByAlias('F-888888-01-001');
      expect(win, isNotNull);
      expect(win!.hasRaffstore, isTrue);
      expect(win.raffstoreOK, isFalse);
    });
  });
}
