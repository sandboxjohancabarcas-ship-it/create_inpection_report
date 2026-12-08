import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/master_doors_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/file_export_helper.dart';
import 'package:wartungstool/widgets/create_project_dialog.dart';
import 'package:wartungstool/widgets/edit_inspection_dialog.dart';

Future<void> _resetDatabases() async {
  final db = await DatabaseService.getDb();
  await db.delete('inspection_door_errors');
  await db.delete('inspection_doors');
  await db.delete('inspection_window_errors');
  await db.delete('inspection_windows');
  await db.delete('doors');
  await db.delete('windows');
  await db.delete('inspections');

  try {
    final localDb = await LocalDatabaseService.getDb();
    await localDb.delete('inspection_door_errors');
    await localDb.delete('inspection_doors');
    await localDb.delete('doors');
    await localDb.delete('inspections');
  } catch (_) {}
}

Door _makeTestDoor({
  required String doorAlias,
  required String roomDesignation,
  bool doorFunctionOK = true,
}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: doorAlias,
    provisionalAlias: doorAlias,
    doorNumber: '1',
    floor: 'EG',
    roomNumber: '001',
    roomDesignation: roomDesignation,
    doorType: 'T30-1 RS',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: 'Hörmann',
    dinConfiguration: 'DIN L',
    closerType: 'TS 5000',
    closingSequenceSystem: '',
    lockDimensions: '65/72',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    accessControl: 'Nein',
    escapeRouteSituation: false,
    escapeRouteSignage: false,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'FS',
    panicFunction: 'E',
    escapeDirectionRespected: true,
    fullPanicStandWing: false,
    doorFunctionOK: doorFunctionOK,
  );
}

File _createDoorWorkbook({
  required Directory dir,
  required String fileName,
  required String jobNumber,
  String client = 'Sprinkenhof GmbH',
  String objectAddress = 'Süderstraße 77, 20097 Hamburg',
  String date = '27.04.2026',
  String roomDesignation = 'Flur EG',
  bool withDefect = false,
}) {
  final workbook = xl.Excel.createExcel();
  final defaultSheet = workbook.getDefaultSheet();
  final sheet = workbook['Türlisten $date'];

  sheet.appendRow([
    xl.TextCellValue(
      'Kunde: $client | Objekt: $objectAddress | Datum: $date | '
      'Auftragsnr.: $jobNumber | Kontakt Person vor Ort: Herr Test | '
      'Service Techniker: Max Mustermann',
    ),
  ]);
  sheet.appendRow([
    xl.TextCellValue(''),
    xl.TextCellValue(''),
    xl.TextCellValue(''),
    xl.TextCellValue(''),
    xl.TextCellValue(''),
    xl.TextCellValue('Türbeschreibung'),
  ]);

  final headerRow = <xl.CellValue>[
    xl.TextCellValue('Pos.'),
    xl.TextCellValue('Tür Nr.'),
    xl.TextCellValue('Etage'),
    xl.TextCellValue('Raum Nr.'),
    xl.TextCellValue('Raumbezeichnung'),
    xl.TextCellValue('Türtyp'),
  ];
  // Pad up to 28 columns (legacy layout) and add an error column if requested
  while (headerRow.length < 28) {
    headerRow.add(xl.TextCellValue(''));
  }
  if (withDefect) {
    headerRow.add(xl.TextCellValue('1.1 Tür schließt nicht selbsttätig'));
  }
  sheet.appendRow(headerRow);

  final dataRow = <xl.CellValue>[
    xl.IntCellValue(1),
    xl.TextCellValue('1'),
    xl.TextCellValue('EG'),
    xl.TextCellValue('001'),
    xl.TextCellValue(roomDesignation),
    xl.TextCellValue('T30-1 RS'),
  ];
  while (dataRow.length < 28) {
    dataRow.add(xl.TextCellValue(dataRow.length == 26 ? (withDefect ? 'N' : 'J') : ''));
  }
  if (withDefect) {
    dataRow.add(xl.IntCellValue(1));
  }
  sheet.appendRow(dataRow);

  if (defaultSheet != null && defaultSheet != 'Türlisten $date') {
    workbook.delete(defaultSheet);
  }

  final file = File(p.join(dir.path, fileName));
  file.writeAsBytesSync(workbook.encode()!);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('building_section_test_');
    await _resetDatabases();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('BuildingSectionHelper & Alias Generation', () {
    test('extracts sections from multi-building filenames accurately', () {
      expect(
        BuildingSectionHelper.extractFromFileName(
          '2026-04-27 P-000604 26-15686-AB Brandschutztüren Halle B-E.xlsx',
        ),
        equals('Halle B-E'),
      );
      expect(
        BuildingSectionHelper.extractFromFileName(
          '2026-04-27 P-000604 26-15686-AB Brandschutztüren Block 2.xlsx',
        ),
        equals('Block 2'),
      );
      expect(
        BuildingSectionHelper.extractFromFileName(
          '2026-04-27 P-000604 26-15686-AB Brandschutztüren Block 3.xlsx',
        ),
        equals('Block 3'),
      );
      expect(
        BuildingSectionHelper.extractFromFileName(
          '2026-04-27 P-000604 26-15686-AB Brandschutztüren Block 4.xlsx',
        ),
        equals('Block 4'),
      );
      expect(
        BuildingSectionHelper.extractFromFileName(
          'P-000512_26-14332-AB_Rathausmarkt_5.xlsx',
        ),
        equals(''),
      );
      expect(
        BuildingSectionHelper.normalize('Geb. F'),
        equals('Gebäude F'),
      );
      expect(BuildingSectionHelper.toAliasToken('Block 2'), equals('BLOCK2'));
      expect(BuildingSectionHelper.toAliasToken('Halle B-E'), equals('HALLEBE'));
      expect(BuildingSectionHelper.toAliasToken('Gebäude F'), equals('GEBF'));
      expect(BuildingSectionHelper.toAliasToken(''), equals(''));
    });

    test('Door.generateAlias & Window.generateAlias preserve legacy format and scope sections', () {
      // Backward compatibility when buildingSection is empty
      expect(
        Door.generateAlias(
          projectNumber: 'P-000604',
          pos: 1,
          floor: 'EG',
          doorNumber: '1',
        ),
        equals('000604-1-EG-1'),
      );
      expect(
        Window.generateAlias(
          projectNumber: 'P-000604',
          windowNumber: 'EG-1',
        ),
        equals('F-000604-EG-1'),
      );

      // Scoped aliases when buildingSection is provided
      final block2Alias = Door.generateAlias(
        projectNumber: 'P-000604',
        buildingSection: 'Block 2',
        pos: 1,
        floor: 'EG',
        doorNumber: '1',
      );
      final block3Alias = Door.generateAlias(
        projectNumber: 'P-000604',
        buildingSection: 'Block 3',
        pos: 1,
        floor: 'EG',
        doorNumber: '1',
      );
      expect(block2Alias, equals('000604-BLOCK2-1-EG-1'));
      expect(block3Alias, equals('000604-BLOCK3-1-EG-1'));
      expect(block2Alias, isNot(equals(block3Alias)));

      expect(
        Window.generateAlias(
          projectNumber: 'P-000604',
          buildingSection: 'Halle B-E',
          windowNumber: 'EG-1',
        ),
        equals('F-000604-HALLEBE-EG-1'),
      );
    });

    test('FileExportHelper builds distinct package filenames per buildingSection', () {
      final f2 = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15686-AB',
        projectNumber: 'P-000604',
        objectAddress: 'Süderstraße 77',
        buildingSection: 'Block 2',
        packageType: 'inspektion_paket',
      );
      final f3 = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15686-AB',
        projectNumber: 'P-000604',
        objectAddress: 'Süderstraße 77',
        buildingSection: 'Block 3',
        packageType: 'inspektion_paket',
      );
      expect(f2, contains('26-15686-AB'));
      expect(f2, contains('Block_2'));
      expect(f3, contains('Block_3'));
      expect(f2, isNot(equals(f3)));
    });
  });

  group('Multi-Section Import, DB Composite Matching, Cloning & Export', () {
    test('imports 4 lists with same jobNumber/projectNumber into 4 distinct inspections with zero collisions', () async {
      final sections = [
        ('Halle B-E', 'Halle B-E Flur'),
        ('Block 2', 'Block 2 Flur'),
        ('Block 3', 'Block 3 Flur'),
        ('Block 4', 'Block 4 Flur'),
      ];

      for (final (section, room) in sections) {
        final file = _createDoorWorkbook(
          dir: tempDir,
          fileName: '2026-04-27 P-000604 26-15686-AB Brandschutztüren $section.xlsx',
          jobNumber: '26-15686-AB',
          roomDesignation: room,
        );

        // Pre-import analysis MUST NOT flag a different section as already in DB
        final analysis = await ExcelDataImporter.analyzeFile(file);
        expect(analysis.buildingSection, equals(section));
        expect(analysis.fileNameJobNumber, equals('26-15686-AB'));
        expect(analysis.fileNameJobAlreadyInDb, isFalse,
            reason: 'Section $section should not collide with previously imported sections');
        expect(analysis.anySheetExistsInDb, isFalse);

        final res = await ExcelDataImporter.importFromFile(file);
        expect(res.sheetsProcessed, equals(1));
        expect(res.doorsImported, equals(1));
        expect(res.buildingSection, equals(section));
        expect(res.hasDoorConflicts, isFalse);
      }

      // Verify 4 separate inspections with pure ERP jobNumber & projectNumber
      final allInspections = await DatabaseService.getAllInspections();
      expect(allInspections.length, equals(4));
      for (final insp in allInspections) {
        expect(insp['jobNumber'], equals('26-15686-AB'));
        expect(insp['projectNumber'], equals('P-000604'));
      }

      final dbSections =
          await DatabaseService.getExistingBuildingSectionsForProject('P-000604');
      expect(
        dbSections,
        containsAll(['Block 2', 'Block 3', 'Block 4', 'Halle B-E']),
      );

      // Verify 4 distinct doors (no alias collisions)
      final db = await DatabaseService.getDb();
      final doors = await db.query('doors');
      expect(doors.length, equals(4));
      final aliases = doors.map((d) => d['doorAlias']).toSet();
      expect(aliases, containsAll([
        '000604-HALLEBE-1-EG-1',
        '000604-BLOCK2-1-EG-1',
        '000604-BLOCK3-1-EG-1',
        '000604-BLOCK4-1-EG-1',
      ]));

      // Verify createAuftragFromLatestInspection clones only Block 2's door
      final newBlock2Id = await DatabaseService.createAuftragFromLatestInspection(
        projectNumber: 'P-000604',
        objectAddress: 'Süderstraße 77, 20097 Hamburg',
        buildingSection: 'Block 2',
        clientName: 'Sprinkenhof GmbH',
        jobNumber: '27-20001-AB',
        date: DateTime(2027, 4, 27),
        cloneDoors: true,
      );
      final block2Export =
          await DatabaseService.getSingleInspectionExportData(newBlock2Id);
      final clonedDoors =
          List<Map<String, dynamic>>.from(block2Export['doors'] as List);
      expect(clonedDoors.length, equals(1));
      expect(clonedDoors.first['doorAlias'], equals('000604-BLOCK2-1-EG-1'));

      // Duplicate (jobNumber, buildingSection, assetType) must be rejected
      await expectLater(
        () => DatabaseService.createAuftragFromLatestInspection(
          projectNumber: 'P-000604',
          objectAddress: 'Süderstraße 77, 20097 Hamburg',
          buildingSection: 'Block 2',
          clientName: 'Sprinkenhof GmbH',
          jobNumber: '27-20001-AB',
          date: DateTime(2027, 4, 28),
        ),
        throwsArgumentError,
      );

      // Same jobNumber with DIFFERENT buildingSection must succeed
      final newBlock3Id = await DatabaseService.createAuftragFromLatestInspection(
        projectNumber: 'P-000604',
        objectAddress: 'Süderstraße 77, 20097 Hamburg',
        buildingSection: 'Block 3',
        clientName: 'Sprinkenhof GmbH',
        jobNumber: '27-20001-AB',
        date: DateTime(2027, 4, 27),
        cloneDoors: true,
      );
      final block3Export =
          await DatabaseService.getSingleInspectionExportData(newBlock3Id);
      final clonedBlock3Doors =
          List<Map<String, dynamic>>.from(block3Export['doors'] as List);
      expect(clonedBlock3Doors.length, equals(1));
      expect(
          clonedBlock3Doors.first['doorAlias'], equals('000604-BLOCK3-1-EG-1'));
    });

    test('consolidateJobToErledigt scopes to buildingSection and preserves craftnoteSyncStatus', () async {
      final b2Id = await DatabaseService.insertInspection({
        'projectNumber': 'P-000604',
        'jobNumber': '26-15686-AB',
        'buildingSection': 'Block 2',
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Süderstraße 77',
        'date': '2026-04-27',
        'orderType': 'Wartung',
        'assetType': 'door',
        'craftnoteSyncStatus': 'synced',
        'craftnoteLastSyncTime': '2026-04-27T12:00:00Z',
        'craftnoteProjectId': 'cn-proj-1',
      });
      final b3Id = await DatabaseService.insertInspection({
        'projectNumber': 'P-000604',
        'jobNumber': '26-15686-AB',
        'buildingSection': 'Block 3',
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Süderstraße 77',
        'date': '2026-04-27',
        'orderType': 'Wartung',
        'assetType': 'door',
        'craftnoteSyncStatus': 'none',
      });

      await DatabaseService.consolidateJobToErledigt(
        jobNumber: '26-15686-AB',
        projectNumber: 'P-000604',
        buildingSection: 'Block 2',
        assetType: 'door',
      );

      final b2After = await DatabaseService.getInspectionById(b2Id);
      final b3After = await DatabaseService.getInspectionById(b3Id);

      expect(b2After?['orderType'], equals('Erledigt'));
      expect(b2After?['buildingSection'], equals('Block 2'));
      expect(b2After?['craftnoteSyncStatus'], equals('synced'));
      expect(b2After?['craftnoteLastSyncTime'], equals('2026-04-27T12:00:00Z'));

      // Block 3 must remain completely untouched
      expect(b3After?['orderType'], equals('Wartung'));
      expect(b3After?['buildingSection'], equals('Block 3'));
    });

    test('DB package export/import round-trip preserves buildingSection without overwriting sibling section', () async {
      final b2Id = await DatabaseService.insertInspection({
        'projectNumber': 'P-000604',
        'jobNumber': '26-15686-AB',
        'buildingSection': 'Block 2',
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Süderstraße 77',
        'date': '2026-04-27',
        'orderType': 'Wartung',
        'assetType': 'door',
      });
      final b3Id = await DatabaseService.insertInspection({
        'projectNumber': 'P-000604',
        'jobNumber': '26-15686-AB',
        'buildingSection': 'Block 3',
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Süderstraße 77',
        'date': '2026-04-27',
        'orderType': 'Wartung',
        'assetType': 'door',
      });

      final d2Id = await DatabaseService.insertDoor(_makeTestDoor(
        doorAlias: '000604-BLOCK2-1-EG-1',
        roomDesignation: 'Block 2 Raum',
      ));
      final d3Id = await DatabaseService.insertDoor(_makeTestDoor(
        doorAlias: '000604-BLOCK3-1-EG-1',
        roomDesignation: 'Block 3 Raum',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': b2Id,
        'doorId': d2Id,
        'status': 'Passed',
        'notes': 'OK B2',
      });
      await DatabaseService.insertInspectionDoor({
        'inspectionId': b3Id,
        'doorId': d3Id,
        'status': 'Passed',
        'notes': 'OK B3',
      });

      final pkg2Path = p.join(tempDir.path, 'pkg_block2.db');
      final pkg3Path = p.join(tempDir.path, 'pkg_block3.db');
      await DatabaseService.exportJobPackage([b2Id], destinationPath: pkg2Path);
      await DatabaseService.exportJobPackage([b3Id], destinationPath: pkg3Path);

      await _resetDatabases();

      await DatabaseService.importAndMergePackage(pkg2Path);
      await DatabaseService.importAndMergePackage(pkg3Path);

      final reimported = await DatabaseService.getAllInspections();
      expect(reimported.length, equals(2));
      final sections = reimported.map((i) => i['buildingSection']).toSet();
      expect(sections, equals({'Block 2', 'Block 3'}));
      for (final insp in reimported) {
        expect(insp['jobNumber'], equals('26-15686-AB'));
        expect(insp['projectNumber'], equals('P-000604'));
      }
    });

    test('Excel single export & Client Summary (exportClientAudit) preserve pure ERP IDs and show buildingSection', () async {
      await DatabaseService.checkAndInitializeCatalog();
      final catalog = await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final firstErr = catalog.first;

      final b2Id = await DatabaseService.insertInspection({
        'projectNumber': 'P-000604',
        'jobNumber': '26-15686-AB',
        'buildingSection': 'Block 2',
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Süderstraße 77',
        'date': '2026-04-27',
        'orderType': 'Wartung',
        'assetType': 'door',
      });
      final d2Id = await DatabaseService.insertDoor(_makeTestDoor(
        doorAlias: '000604-BLOCK2-1-EG-1',
        roomDesignation: 'Flur B2',
        doorFunctionOK: false,
      ));
      final j2Id = await DatabaseService.insertInspectionDoor({
        'inspectionId': b2Id,
        'doorId': d2Id,
        'status': 'Failed',
        'notes': 'Mangel in Block 2',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: j2Id,
        errorId: firstErr.errorId!,
        errorCode: firstErr.code,
        quantity: 1,
        severity: firstErr.severity,
        notes: 'Test defect',
      ));

      // 1. Single inspection export
      final singlePath = p.join(tempDir.path, 'single_block2.xlsx');
      await ExcelExportService.exportSingleInspection(b2Id, singlePath);
      final singleDec = SpreadsheetDecoder.decodeBytes(File(singlePath).readAsBytesSync());
      final singleSheet = singleDec.tables.values.first;
      final metaRow0 = singleSheet.rows[0][0]?.toString() ?? '';
      expect(metaRow0, contains('Auftragsnr.: 26-15686-AB'));
      expect(metaRow0, contains('Projekt: P-000604'));
      expect(metaRow0, contains('Süderstraße 77 – Block 2'));

      // 2. Client Summary (exportClientAudit)
      final auditPath = p.join(tempDir.path, 'client_audit.xlsx');
      await ExcelExportService.exportClientAudit('Sprinkenhof GmbH', auditPath);
      final auditDec = SpreadsheetDecoder.decodeBytes(File(auditPath).readAsBytesSync());

      final overview = auditDec.tables['Übersicht & Kundenstamm']!;
      expect(overview.rows[4][1]?.toString(), equals('Auftragsnummer'));
      expect(overview.rows[4][2]?.toString(), equals('Gebäudeteil / Bereich'));
      expect(overview.rows[5][1]?.toString(), equals('26-15686-AB'));
      expect(overview.rows[5][2]?.toString(), equals('Block 2'));
      expect(overview.rows[5][5]?.toString(), equals('P-000604'));

      final defects = auditDec.tables['Mängelhistorie (Revision)']!;
      expect(defects.rows[0][1]?.toString(), equals('Auftrag'));
      expect(defects.rows[0][2]?.toString(), equals('Gebäudeteil / Bereich'));
      expect(defects.rows[1][1]?.toString(), equals('26-15686-AB'));
      expect(defects.rows[1][2]?.toString(), equals('Block 2'));
    });
  });

  group('UI Dialogs & Craftnote C✓ Status Indicator', () {
    testWidgets('EditInspectionDialog defaults _syncBuildingData to false and displays buildingSection field', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditInspectionDialog(
              inspectionId: 1,
              isManagerMode: true,
              initialData: {
                'inspectionId': 1,
                'clientName': 'Sprinkenhof GmbH',
                'objectAddress': 'Süderstraße 77',
                'buildingSection': 'Block 2',
                'jobNumber': '26-15686-AB',
                'projectNumber': 'P-000604',
                'date': '2026-04-27',
                'orderType': 'Wartung',
                'assetType': 'door',
                'isLocked': 0,
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Gebäudeteil field exists with initial value
      expect(find.text('Gebäudeteil / Block / Halle (opt.)'), findsOneWidget);
      expect(find.text('Block 2'), findsOneWidget);

      // Verify "Liegenschaftsdaten für Projekt synchronisieren" defaults to UNCHECKED (false)
      final syncTileFinder = find.widgetWithText(
        CheckboxListTile,
        'Liegenschaftsdaten für Projekt synchronisieren',
      );
      expect(syncTileFinder, findsOneWidget);
      final CheckboxListTile syncTile = tester.widget(syncTileFinder);
      expect(syncTile.value, isFalse);
    });

    testWidgets('CreateProjectDialog exposes Gebäudeteil / Block / Halle field', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CreateProjectDialog(
              initialProjectNumber: 'P-000604',
              initialObjectAddress: 'Süderstraße 77',
              initialBuildingSection: 'Halle B-E',
              initialClientName: 'Sprinkenhof GmbH',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Gebäudeteil / Block / Halle (opt.)'), findsOneWidget);
      expect(find.text('Halle B-E'), findsOneWidget);
    });

    testWidgets('MasterDoorsPage displays green C✓ when synced and greyed-out C✓ when not uploaded', (tester) async {
      late int syncedId;
      late int unsyncedId;

      await tester.runAsync(() async {
        syncedId = await DatabaseService.insertInspection({
          'projectNumber': 'P-000604',
          'jobNumber': '26-15686-AB',
          'buildingSection': 'Block 2',
          'clientName': 'Sprinkenhof GmbH',
          'objectAddress': 'Süderstraße 77',
          'date': '2026-04-27',
          'orderType': 'Wartung',
          'assetType': 'door',
          'craftnoteSyncStatus': 'synced',
          'craftnoteLastSyncTime': '2026-04-27T10:00:00Z',
        });
        unsyncedId = await DatabaseService.insertInspection({
          'projectNumber': 'P-000604',
          'jobNumber': '26-15686-AB',
          'buildingSection': 'Block 3',
          'clientName': 'Sprinkenhof GmbH',
          'objectAddress': 'Süderstraße 77',
          'date': '2026-04-27',
          'orderType': 'Wartung',
          'assetType': 'door',
          'craftnoteSyncStatus': 'none',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: MasterDoorsPage(),
        ),
      );

      // Allow real SQLite FFI queries in MasterDoorsPage.initState to finish
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.text('P-000604 (Süderstraße 77)').evaluate().isNotEmpty) {
          break;
        }
      }

      // Expand the project tile P-000604 (Süderstraße 77)
      expect(find.text('P-000604 (Süderstraße 77)'), findsOneWidget);
      await tester.tap(find.text('P-000604 (Süderstraße 77)'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Verify both section badges are visible
      expect(find.text('Block 2'), findsOneWidget);
      expect(find.text('Block 3'), findsOneWidget);

      // Verify synced badge is green C✓
      final syncedBadgeFinder = find.byKey(Key('craftnote_status_badge_$syncedId'));
      expect(syncedBadgeFinder, findsOneWidget);
      final syncedText = tester.widget<Text>(
        find.descendant(of: syncedBadgeFinder, matching: find.text('C✓')),
      );
      expect(syncedText.style?.color, equals(Colors.green.shade700));

      // Verify unsynced badge is greyed-out C✓
      final unsyncedBadgeFinder = find.byKey(Key('craftnote_status_badge_$unsyncedId'));
      expect(unsyncedBadgeFinder, findsOneWidget);
      final unsyncedText = tester.widget<Text>(
        find.descendant(of: unsyncedBadgeFinder, matching: find.text('C✓')),
      );
      expect(unsyncedText.style?.color, equals(Colors.grey.shade400));
    });
  });
}
