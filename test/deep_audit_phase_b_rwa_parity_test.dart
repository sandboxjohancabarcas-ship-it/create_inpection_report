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
import 'package:wartungstool/pages/inspection_rwa_page.dart';
import 'package:wartungstool/pages/rwa_error_management_page.dart';
import 'package:wartungstool/pages/rwa_inspection_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/rwa_excel_importer.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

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
    tempDir = Directory.systemTemp.createTempSync('deep_audit_rwa_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('error_catalog');
    RwaOptionsService.setTestMode(true);
  });

  tearDown(() async {
    RwaOptionsService.setTestMode(true);
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase B3: RWA Model, Options & Catalog Parity', () {
    test('RwaSystem.fromMap handles loose types and effectiveAlias never returns RWA-null',
        () {
      final sys = RwaSystem.fromMap({
        'id': '7',
        'systemAlias': '',
        'provisionalAlias': '   ',
        'projectNumber': 12345,
        'systemType': 'CO2',
        'objectAddress': 'Teststr 1',
        'floor': 2,
        'systemFunctionOK': '0',
      });
      expect(sys.id, equals(7));
      expect(sys.projectNumber, equals('12345'));
      expect(sys.floor, equals('2'));
      expect(sys.systemFunctionOK, isFalse);
      expect(sys.effectiveAlias, equals('RWA-7'));

      final unsaved = RwaSystem(
        projectNumber: 'P-1',
        systemType: 'CO2',
        objectAddress: 'Test',
      );
      expect(unsaved.effectiveAlias, equals('RWA'));
      expect(unsaved.effectiveAlias, isNot(contains('null')));
    });

    test('RwaOptionsService protects --- placeholder, last option, and prevents duplicates',
        () {
      expect(RwaOptionsService.addOption('centralType', '-'), isFalse);
      expect(RwaOptionsService.addOption('centralType', 'CustomZentrale'), isTrue);
      expect(RwaOptionsService.addOption('centralType', 'customzentrale'), isFalse);

      // Cannot delete protected '---' placeholder
      expect(RwaOptionsService.removeOption('smokeDetector', '---'), isFalse);
      expect(RwaOptionsService.getOptions('smokeDetector'), contains('---'));

      // Rename collision is rejected
      expect(
        RwaOptionsService.updateOption(
            'centralType', 'CustomZentrale', 'JET - FIREJET 165J'),
        isFalse,
      );

      // Deleting the current default updates default to first remaining item
      RwaOptionsService.setTestMode(true, {
        'testField': {
          'options': ['Alpha', 'Beta'],
          'default': 'Alpha',
        },
      });
      expect(RwaOptionsService.removeOption('testField', 'Alpha'), isTrue);
      expect(RwaOptionsService.getDefault('testField'), equals('Beta'));
      // Cannot delete the last remaining option
      expect(RwaOptionsService.removeOption('testField', 'Beta'), isFalse);
      expect(RwaOptionsService.getOptions('testField'), equals(['Beta']));
    });

    test('rwa_error_catalog.json has RWA-GEN-001/RM-002/DP-001 and rwa_options.json typos are fixed',
        () {
      final catJson = jsonDecode(
        File('rwa_error_catalog.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(catJson.containsKey('RWA-GEN-001'), isTrue);
      expect(catJson.containsKey('RWA-RM-002'), isTrue);
      expect(catJson.containsKey('RWA-DP-001'), isTrue);

      final optJson = jsonDecode(
        File('rwa_options.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final actuatorOpts =
          List<String>.from((optJson['actuator'] as Map)['options'] as List);
      expect(actuatorOpts.any((s) => s.contains('Linealspindelantrieb')), isFalse);
      expect(actuatorOpts.any((s) => s.contains('Linearspindelantrieb')), isTrue);
      final settings = List<String>.from(optJson['einrichtungSettings'] as List);
      expect(settings, contains('Rauch-/Wärmemelder'));
      expect(settings, isNot(contains('Rauch/wärmemelder')));
    });
  });

  group('Phase C1: RWA Importer & Exporter Logic & Multi-System Roundtrip', () {
    test('normalizeResult, isDefectAnnotation, and matchCatalogCode fix false positives and swapped KL codes',
        () {
      // Negated phrases MUST be OK, not DEFECT
      expect(RwaExcelImporter.normalizeResult('kein Mangel'), equals('OK'));
      expect(RwaExcelImporter.normalizeResult('ohne Mangel'), equals('OK'));
      expect(RwaExcelImporter.normalizeResult('fehlerfrei'), equals('OK'));
      expect(RwaExcelImporter.normalizeResult('mängelfrei'), equals('OK'));

      // Bare 'glas' / negated 'kein Mangel' MUST NOT be flagged as defect annotations
      expect(RwaExcelImporter.isDefectAnnotation('Glas gereinigt'), isFalse);
      expect(RwaExcelImporter.isDefectAnnotation('kein Mangel festgestellt'), isFalse);
      expect(RwaExcelImporter.isDefectAnnotation('Glas gebrochen'), isTrue);
      expect(RwaExcelImporter.isDefectAnnotation('Verriegelung klemmt'), isTrue);

      // Fixed swapped KL-001 (seal) vs KL-002 (latch/jamming)
      expect(
        RwaExcelImporter.matchCatalogCode('RWA-Klappen', 'Dichtung porös und undicht'),
        equals('RWA-KL-001'),
      );
      expect(
        RwaExcelImporter.matchCatalogCode('Verriegelung', 'Klappe klemmt und schließt nicht'),
        equals('RWA-KL-002'),
      );
      expect(
        RwaExcelImporter.matchCatalogCode('Dämpfer', 'Gasdruckdämpfer verliert Öl'),
        equals('RWA-DP-001'),
      );
      expect(
        RwaExcelImporter.matchCatalogCode('Rauchmelder', 'Melder überfällig > 8 Jahre'),
        equals('RWA-RM-002'),
      );
    });

    test(
        'multi-system RWA export (2026_1 & 2026_2) -> re-import preserves both systems, orderType, resolved status, ISO dates, and does not pollute options with dashes',
        () async {
      final db = await DatabaseService.getDb();
      await DatabaseService.checkAndInitializeRwaCatalog();

      final inspId = await db.insert('inspections', {
        'clientName': 'MultiRWA Kunde',
        'objectAddress': 'Hafenstr. 10, 20457 Hamburg',
        'date': '2026-06-15',
        'jobNumber': '26-77700-AB',
        'projectNumber': 'P-777000',
        'inspectorName': 'T. Prüfer',
        'orderType': 'Reparatur',
        'assetType': 'rwa',
      });

      final sys1Id = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-777000',
        systemAlias: '777000-Hafenstr10-G1-EG-TH1',
        provisionalAlias: '777000-Hafenstr10-G1-EG-TH1',
        systemType: 'elektromotorisch',
        objectAddress: 'Hafenstr. 10, 20457 Hamburg',
        building: 'Gebäude G1',
        floor: 'EG',
        room: 'Treppenhaus 1',
        centralType: 'JET - FIREJET 165J',
        co2BottleSpec: '', // Exports as '-' -> MUST NOT pollute RwaOptionsService!
        systemFunctionOK: false,
      ));
      final sys2Id = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-777000',
        systemAlias: '777000-Hafenstr10-G2-1OG-TH2',
        provisionalAlias: '777000-Hafenstr10-G2-1OG-TH2',
        systemType: 'CO2',
        objectAddress: 'Hafenstr. 10, 20457 Hamburg',
        building: 'Gebäude G2',
        floor: '1.OG',
        room: 'Treppenhaus 2',
        centralType: 'Essmann TRZ Plus 2A',
        systemFunctionOK: true,
      ));

      final j1Id = await DatabaseService.insertInspectionRwa(InspectionRwa(
        inspectionId: inspId,
        rwaSystemId: sys1Id,
        status: 'Defects',
        notes: '',
      ).toMap());
      final j2Id = await DatabaseService.insertInspectionRwa(InspectionRwa(
        inspectionId: inspId,
        rwaSystemId: sys2Id,
        status: 'Completed',
        notes: '',
      ).toMap());

      await DatabaseService.saveRwaInspectionSettings(j1Id, [
        RwaInspectionSetting(
          inspectionRwaId: j1Id,
          settingName: 'RWA-Klappen',
          result: 'DEFECT',
          rawResult: 'X',
          annotation: 'Dichtung porös',
        ),
        RwaInspectionSetting(
          inspectionRwaId: j1Id,
          settingName: 'Feuertaster',
          result: 'DEFECT',
          rawResult: 'X',
          annotation: 'Scheibe erneuert',
        ),
      ]);
      await DatabaseService.saveRwaInspectionSettings(j2Id, [
        RwaInspectionSetting(
          inspectionRwaId: j2Id,
          settingName: 'RWA-Klappen',
          result: 'OK',
          rawResult: 'I.O',
          annotation: 'Alles in Ordnung',
        ),
      ]);

      // Open defect on RWA-Klappen WITH photo attachment
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: j1Id,
        settingName: 'RWA-Klappen',
        errorCode: 'RWA-KL-001',
        quantity: 1,
        severity: 'medium',
        notes: 'Dichtung porös',
        resolutionStatus: 'Open',
        attachments: 'rwa_preserved_photo_b64',
      ));
      // Resolved defect on Feuertaster -> MUST export as I.O (not red X)
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: j1Id,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-002',
        quantity: 1,
        severity: 'medium',
        notes: 'Scheibe defekt',
        resolutionStatus: 'Behoben',
      ));

      final exportPath = p.join(
        tempDir.path,
        '26-77700-AB P-777000 MultiRWA.xlsx',
      );
      final exportedFile =
          await ExcelExportService.exportSingleInspection(inspId, exportPath);
      expect(exportedFile.existsSync(), isTrue);

      // Verify sheets 2026_1 and 2026_2 exist, resolved Feuertaster exported as I.O,
      // and open RWA-Klappen did NOT recursively duplicate "Dichtung porös"
      final decoder =
          SpreadsheetDecoder.decodeBytes(exportedFile.readAsBytesSync());
      expect(decoder.tables.keys, containsAll(['2026_1', '2026_2']));
      final sheet1 = decoder.tables['2026_1']!;
      // Row 16 (idx 16) = RWA-Klappen, Row 17 (idx 17) = Feuertaster
      expect(sheet1.rows[16][1]?.toString(), equals('X'));
      expect(sheet1.rows[16][2]?.toString(), equals('Dichtung porös'));
      expect(sheet1.rows[17][1]?.toString(), equals('I.O'));

      // Re-import the multi-system workbook
      final reimport = await RwaExcelImporter.importFromFile(exportedFile);
      expect(reimport.sheetsProcessed, equals(2));
      expect(reimport.rwaSystemsImported, equals(2));

      // Verify orderType 'Reparatur' was preserved on re-import
      final inspAfter = await DatabaseService.getInspectionById(inspId);
      expect(inspAfter?['orderType'], equals('Reparatur'));

      // Verify '-' placeholder did NOT enter RwaOptionsService
      expect(RwaOptionsService.getOptions('co2Bottles'), isNot(contains('-')));

      // Verify existing photo attachment on RWA-KL-001 was preserved
      final errsAfter = await DatabaseService.getInspectionRwaErrors(j1Id);
      final klErr = errsAfter.firstWhere((e) => e.errorCode == 'RWA-KL-001');
      expect(klErr.attachments, equals('rwa_preserved_photo_b64'));
    });

    test('RwaExcelImporter parses ISO-8601 native Excel dates accurately',
        () async {
      final excel = Excel.createExcel();
      excel.rename('Sheet1', '2026');
      final s = excel['2026'];
      s.appendRow([TextCellValue('Objekt:'), TextCellValue('ISO-Weg 1, Hamburg')]);
      s.appendRow([TextCellValue('RWA-System:'), TextCellValue('CO2')]);
      for (int i = 0; i < 6; i++) {
        s.appendRow([TextCellValue(''), TextCellValue('')]);
      }
      s.appendRow([
        TextCellValue('Einrichtung'),
        TextCellValue('Ergebnis'),
        TextCellValue('Anmerkungen'),
      ]);
      s.appendRow([
        TextCellValue('RWA-Klappen'),
        TextCellValue('I.O'),
        TextCellValue(''),
      ]);
      s.appendRow([TextCellValue('Prüfdatum:'), TextCellValue('Monteur:')]);
      s.appendRow([
        TextCellValue('2026-03-19T00:00:00.000'),
        TextCellValue('Ingo Techniker'),
      ]);

      final f = File(p.join(tempDir.path, '26-99001-AB P-990001 ISO_RWA.xlsx'));
      await f.writeAsBytes(excel.save()!);

      final res = await RwaExcelImporter.importFromFile(f);
      expect(res.inspectionDate, equals('2026-03-19'));
    });
  });

  group('Phase B3: RWA UI Guards (Keystroke Pollution, Locks & Photo Prefix)', () {
    testWidgets(
        'RwaInspectionPage enforces DB lock and Inspector mode preserves German DD.MM.YYYY date',
        (tester) async {
      late int inspId;
      late int rwaId;
      await tester.runAsync(() async {
        final ldb = await LocalDatabaseService.getDb();
        inspId = await ldb.insert('inspections', {
          'clientName': 'RWA Lock Kunde',
          'objectAddress': 'Sperrstr 3',
          'date': '18.08.2026',
          'jobNumber': '26-RWA-LOCK',
          'projectNumber': 'P-444000',
          'assetType': 'rwa',
          'isLocked': 1,
        });
        rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-444000',
          systemAlias: '444000-Sperrstr3',
          systemType: 'CO2',
          objectAddress: 'Sperrstr 3',
        ));
        await LocalDatabaseService.insertInspectionRwa(InspectionRwa(
          inspectionId: inspId,
          rwaSystemId: rwaId,
          status: 'InProgress',
          notes: '',
        ).toMap());
      });

      await tester.pumpWidget(MaterialApp(
        home: RwaInspectionPage(
          rwaSystemId: rwaId,
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly: false, // DB lock must enforce read-only!
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.text('Schreibgeschützt'), findsWidgets);
      expect(find.textContaining('18.08.2026'), findsWidgets);
      final inspAfter = await tester.runAsync(
        () => LocalDatabaseService.getInspectionById(inspId),
      );
      expect(inspAfter?['date'], equals('18.08.2026'));
    });

    testWidgets(
        'RwaErrorManagementPage enforces DB lock, recognizes Erledigt, and handles timestamp# photo prefix',
        (tester) async {
      late int inspId;
      late int rwaId;
      late int jId;
      await tester.runAsync(() async {
        final ldb = await LocalDatabaseService.getDb();
        // Pre-seed one RWA catalog row so _seedLocalRwaCatalogIfEmpty doesn't race with test teardown
        await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'RWA-KL-001',
          description: 'RWA-Klappendichtung beschädigt',
          category: 'RWA-Klappen',
          assetType: 'rwa',
          status: 'Approved',
        ));
        inspId = await ldb.insert('inspections', {
          'clientName': 'RWA Err Lock',
          'objectAddress': 'Test 4',
          'date': '2026-09-01',
          'jobNumber': '26-RWA-EL',
          'assetType': 'rwa',
          'isLocked': 1,
        });
        rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-555',
          systemAlias: '555-Test4',
          systemType: 'CO2',
          objectAddress: 'Test 4',
        ));
        jId = await LocalDatabaseService.insertInspectionRwa(InspectionRwa(
          inspectionId: inspId,
          rwaSystemId: rwaId,
          status: 'Defects',
          notes: '',
        ).toMap());
        // 1x1 transparent PNG with timestamp# prefix
        const tinyPng =
            '20260901_120000#iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
        await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
          inspectionRwaId: jId,
          settingName: 'RWA-Klappen',
          errorCode: 'RWA-KL-001',
          quantity: 1,
          severity: 'minor',
          notes: 'Dichtung erneuert',
          resolutionStatus: 'Erledigt',
          attachments: tinyPng,
        ));
      });

      await tester.pumpWidget(MaterialApp(
        home: RwaErrorManagementPage(
          rwaSystemId: rwaId,
          systemAlias: '555-Test4',
          inspectionId: inspId,
          inspectionRwaId: jId,
          isManagerMode: false,
          isReadOnly: false, // DB lock in Local DB must enforce read-only!
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.textContaining('Schreibgeschützt'), findsWidgets);
      expect(find.text('Behoben'), findsWidgets);
      expect(find.byType(Image), findsWidgets);
    });

    testWidgets(
        'InspectionRwaListPage never displays 0 Mängel and hides delete when locked',
        (tester) async {
      late int inspId;
      await tester.runAsync(() async {
        final ldb = await LocalDatabaseService.getDb();
        inspId = await ldb.insert('inspections', {
          'clientName': 'List Test Kunde',
          'objectAddress': 'Listweg 1',
          'date': '2026-10-01',
          'jobNumber': '26-RWA-LIST',
          'assetType': 'rwa',
          'isLocked': 1,
        });
        final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          projectNumber: 'P-666',
          systemAlias: '666-Listweg1',
          systemType: 'CO2',
          objectAddress: 'Listweg 1',
          systemFunctionOK: false, // Flagged defective with 0 recorded errors
        ));
        await LocalDatabaseService.insertInspectionRwa(InspectionRwa(
          inspectionId: inspId,
          rwaSystemId: rwaId,
          status: 'Defects',
          notes: '',
        ).toMap());
      });

      await tester.pumpWidget(MaterialApp(
        home: InspectionRwaListPage(
          inspectionId: inspId,
          title: 'RWA Liste',
          isManagerMode: false,
        ),
      ));
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.text('0 Mängel'), findsNothing);
      expect(find.text('Mangel'), findsWidgets);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });
  });
}
