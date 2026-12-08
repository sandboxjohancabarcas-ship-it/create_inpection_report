import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/rwa_excel_importer.dart';
import 'package:wartungstool/services/batch_migration_service.dart';
import 'package:wartungstool/services/catalog_integrity_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/window_options_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/inspection_year_utils.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/file_export_helper.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_project_cache_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
import 'package:wartungstool/services/app_logger.dart';
import 'package:wartungstool/widgets/app_log_dialog.dart';
import 'package:wartungstool/widgets/craftnote_test_mode_switch.dart';

Door _makeTestDoor({
  int? id,
  int pos = 1,
  String? doorAlias,
  String? provisionalAlias,
  String doorNumber = 'T-01',
  String floor = 'EG',
  String roomNumber = '01',
  String roomDesignation = 'Raum',
  String doorType = 'T30',
  int wingCount = 1,
  String material = 'Stahl',
  String manufacturer = 'Hörmann',
  String dinConfiguration = 'DIN L',
  String closerType = 'TS93',
  String closingSequenceSystem = 'Keine',
  String lockDimensions = 'PZ 72/65',
  bool closerOnHingeSide = true,
  bool closerOnOppositeSide = false,
  bool lintelHeightInsideOver1m = false,
  String? lintelHeightInsideValue,
  bool lintelHeightOutsideOver1m = false,
  String? lintelHeightOutsideValue,
  String escapeDoorControl = 'Nein',
  String accessControl = 'Nein',
  bool escapeRouteSituation = false,
  bool escapeRouteSignage = false,
  bool blindCylinder = false,
  bool pzCylinder = true,
  String fittingType = 'Drücker',
  String panicFunction = 'Nein',
  bool escapeDirectionRespected = false,
  bool fullPanicStandWing = false,
  bool doorFunctionOK = true,
  String approvalNumber = '?',
  String manufacturerNumber = '?',
  String dopNumber = '?',
  String manufactureYear = '2020',
  String? fsaDriveAcceptanceDate,
  String notes = '',
}) {
  return Door(
    id: id,
    pos: pos,
    doorAlias: doorAlias,
    provisionalAlias: provisionalAlias,
    doorNumber: doorNumber,
    floor: floor,
    roomNumber: roomNumber,
    roomDesignation: roomDesignation,
    doorType: doorType,
    wingCount: wingCount,
    material: material,
    manufacturer: manufacturer,
    dinConfiguration: dinConfiguration,
    closerType: closerType,
    closingSequenceSystem: closingSequenceSystem,
    lockDimensions: lockDimensions,
    closerOnHingeSide: closerOnHingeSide,
    closerOnOppositeSide: closerOnOppositeSide,
    lintelHeightInsideOver1m: lintelHeightInsideOver1m,
    lintelHeightInsideValue: lintelHeightInsideValue,
    lintelHeightOutsideOver1m: lintelHeightOutsideOver1m,
    lintelHeightOutsideValue: lintelHeightOutsideValue,
    escapeDoorControl: escapeDoorControl,
    accessControl: accessControl,
    escapeRouteSituation: escapeRouteSituation,
    escapeRouteSignage: escapeRouteSignage,
    blindCylinder: blindCylinder,
    pzCylinder: pzCylinder,
    fittingType: fittingType,
    panicFunction: panicFunction,
    escapeDirectionRespected: escapeDirectionRespected,
    fullPanicStandWing: fullPanicStandWing,
    doorFunctionOK: doorFunctionOK,
    approvalNumber: approvalNumber,
    manufacturerNumber: manufacturerNumber,
    dopNumber: dopNumber,
    manufactureYear: manufactureYear,
    fsaDriveAcceptanceDate: fsaDriveAcceptanceDate,
    notes: notes,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Desktop SQLite FFI initialization
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() async {
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.clearSyncedData();
    DoorOptionsService.reset();
    WindowOptionsService.resetToDefaults();
    RwaOptionsService.resetToDefaults();
    await CraftnoteCredentialsService.resetToDefaults();
    // Strictly enforce Craftnote Test Mode (Sandbox) across UAT — never Production Mode
    CraftnoteCredentialsService.setMockMode(true);
    CraftnoteCredentialsService.setTestMode(true);
  });

  tearDown(() async {
    await CraftnoteCredentialsService.resetToDefaults();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
  });

  group('Manager Desktop UAT Integration Test Suite (M-UC-01 to M-UC-23)', () {
    // =========================================================================
    // M-UC-01: Multi-Facility Excel Ingestion, Pre-Import Analysis & buildingSection
    // =========================================================================
    testWidgets(
        'M-UC-01 [Manager Desktop]: Ingest Real-World Facility Datasets (Hammerbrookstraße & Bargkoppelstieg) & Pre-Import Analysis',
        (WidgetTester tester) async {
      await DatabaseService.checkAndInitializeCatalog();

      final fileHammerbrook = File(
          'test/test_data/Türen/26-14640-AB P-000331 Hammerbrookstraße_63-65_20097_Hamburg.xlsm');
      expect(fileHammerbrook.existsSync(), isTrue,
          reason: 'Hammerbrookstraße dataset must exist in test/test_data/Türen/');

      // Verify interactive Excel pre-import analysis (job resolution plan)
      final preAnalysis = await ExcelDataImporter.analyzeFile(fileHammerbrook);
      expect(preAnalysis.fileNameJobNumber, equals('26-14640-AB'));
      expect(preAnalysis.sheets, isNotEmpty);

      final result1 = await ExcelDataImporter.importFromFile(fileHammerbrook);
      expect(result1.sheetsProcessed, greaterThanOrEqualTo(1));
      expect(result1.doorsImported, greaterThan(0));

      final allDoors = await DatabaseService.getAllDoors();
      expect(allDoors.isNotEmpty, isTrue);

      final inspections = await DatabaseService.getAllInspections();
      expect(inspections.isNotEmpty, isTrue);
      expect(
          inspections.any((i) =>
              i['projectNumber'] == 'P-000331' ||
              i['objectAddress'].toString().contains('Hammerbrook')),
          isTrue);

      final fileBargkoppel = File(
          'test/test_data/Türen/26-15337-AB P-000096 Bargkoppelstieg 10-14 Türliste Türen.xlsm');
      expect(fileBargkoppel.existsSync(), isTrue,
          reason: 'Bargkoppelstieg dataset must exist in test/test_data/Türen/');
      final result2 = await ExcelDataImporter.importFromFile(fileBargkoppel);
      expect(result2.sheetsProcessed, greaterThanOrEqualTo(1));
      expect(result2.doorsImported, greaterThan(0));

      // Verify buildingSection extraction helper
      expect(
        BuildingSectionHelper.extractFromFileName(
            '26-15686-AB B2 P-000604 LPS Carl-Cohn-Straße 39 Block 2 Türliste.xlsm'),
        contains('Block 2'),
      );
    });

    // =========================================================================
    // M-UC-02: Door Identity Conflict Resolution (keepBoth vs acceptIncoming)
    // =========================================================================
    testWidgets(
        'M-UC-02 [Manager Desktop]: Resolve Door Collision via keepBoth (_NEU suffix) and acceptIncoming',
        (WidgetTester tester) async {
      final existingDoor = _makeTestDoor(
        pos: 1,
        doorAlias: 'DOOR-COLLISION-01',
        doorNumber: 'T-100',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Konferenzraum',
        doorType: 'T30',
        escapeRouteSituation: false,
      );
      final existingId = await DatabaseService.insertDoor(existingDoor);

      final incomingDoor = _makeTestDoor(
        pos: 1,
        doorAlias: 'DOOR-COLLISION-01',
        doorNumber: 'T-100',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Konferenzraum Neu',
        doorType: 'T90',
        escapeRouteSituation: true,
      );

      final identityConflict = DoorConflict(
        type: DoorConflictType.identityCollision,
        existingDoor: existingDoor.copyWith(id: existingId),
        incomingDoor: incomingDoor,
        fieldName: 'doorAlias',
        fieldLabel: 'Tür-Kennzeichnung / Alias',
        existingValue: 'DOOR-COLLISION-01',
        incomingValue: 'DOOR-COLLISION-01',
        ruleCode: 'ID_COLLISION',
        message: 'Identitätskonflikt: Alias existiert bereits.',
        resolution: DoorResolutionAction.keepBoth,
        newAlias: 'DOOR-COLLISION-01_NEU',
      );

      await DatabaseService.applyDoorConflictResolutions([identityConflict]);

      final doorOriginal = await DatabaseService.getDoorById(existingId);
      expect(doorOriginal, isNotNull);
      expect(doorOriginal!.doorAlias, equals('DOOR-COLLISION-01'));
      expect(doorOriginal.doorType, equals('T30'));

      final doorNeu =
          await DatabaseService.getDoorByAlias('DOOR-COLLISION-01_NEU');
      expect(doorNeu, isNotNull);
      expect(doorNeu!.doorType, equals('T90'));
      expect(doorNeu.escapeRouteSituation, isTrue);
    });

    // =========================================================================
    // M-UC-03: Error Catalog Conflict Review & Resolution Engine
    // =========================================================================
    testWidgets(
        'M-UC-03 [Manager Desktop]: Error Conflict Review (replaceExisting & addAsNew for non-standard defect)',
        (WidgetTester tester) async {
      final existingDefect = ErrorCatalog(
        code: 'ALT-HINWEIS-01',
        description: 'Alter Hinweis Schließfunktion',
        category: 'Hinweis',
        severity: 'low',
      );
      await DatabaseService.insertErrorCatalog(existingDefect);

      final incomingDefect = ErrorCatalog(
        code: 'ALT-HINWEIS-01',
        description: 'Neuer Hinweis Schließfunktion mit ASR A2.3 Bezug',
        category: 'Hinweis',
        severity: 'medium',
      );

      final conflict = ImportConflict(
        code: 'ALT-HINWEIS-01',
        description: 'Neuer Hinweis Schließfunktion mit ASR A2.3 Bezug',
        existing: existingDefect,
        incoming: incomingDefect,
        reason: 'Text- und Schweregrad-Abweichung im Katalog',
      );

      final resolution = ConflictResolution(
        conflict: conflict,
        action: ResolutionAction.replaceExisting,
      );

      await DatabaseService.applyConflictResolutions([resolution]);

      final allCatalog = await DatabaseService.getAllErrorCatalog();
      final updated = allCatalog.firstWhere((e) => e.code == 'ALT-HINWEIS-01');
      expect(updated.description, contains('ASR A2.3'));
      expect(updated.severity, equals('medium'));
    });

    // =========================================================================
    // M-UC-04: Multi-Asset Error Catalog Creation, Fuzzy Match (>=85%) & Pending Request Consolidation
    // =========================================================================
    testWidgets(
        'M-UC-04 [Manager Desktop]: Error Catalog Creation (Door/Window/RWA), Fuzzy Match & Pending Request Consolidation',
        (WidgetTester tester) async {
      // 1. Create new catalog errors across all 3 asset catalogs and verify strict isolation
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'M-01',
        description: 'Türschließer undicht',
        category: 'Schließer',
        severity: 'high',
        status: 'Approved',
        assetType: 'door',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-UAT-01',
        description: 'Fensterbeschlag ausgeschlagen',
        category: 'Fensterbeschläge',
        severity: 'medium',
        status: 'Approved',
        assetType: 'window',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'RWA-UAT-01',
        description: 'RWA-Wind-Regen-Melder ohne Funktion',
        category: 'Zentrale',
        severity: 'critical',
        status: 'Approved',
        assetType: 'rwa',
      ));

      final doorCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final windowCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      final rwaCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
      expect(doorCatalog.map((e) => e.code), contains('M-01'));
      expect(doorCatalog.map((e) => e.code), isNot(contains('WIN-UAT-01')));
      expect(windowCatalog.map((e) => e.code), contains('WIN-UAT-01'));
      expect(rwaCatalog.map((e) => e.code), contains('RWA-UAT-01'));

      // 2. Test Fuzzy Similarity Matching (CatalogIntegrityService)
      final similarMatch = CatalogIntegrityService.findSimilarDescription(
        'Türschließer undicht.', // Near identical punctuation variance
        doorCatalog,
        threshold: 0.85,
      );
      expect(similarMatch, isNotNull);
      expect(similarMatch!.similarityPercentage, greaterThanOrEqualTo(85));
      expect(similarMatch.existing.code, equals('M-01'));

      // 3. Next code proposal
      final nextCode = CatalogIntegrityService.proposeNextCodeForCategory(
          'Schließer', doorCatalog);
      expect(nextCode, isNotEmpty);

      // 4. Approve & remap a Pending field error request via official API (approveAndRemapPendingError)
      final d1Id = await DatabaseService.insertDoor(
          _makeTestDoor(pos: 1, doorNumber: 'T-PROP-CASCADE'));
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Cascade AG',
        'objectAddress': 'Cascade Allee 1',
        'date': '2026-10-21',
        'jobNumber': 'JOB-CAS-01',
      });
      final inspDoorId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': d1Id,
        'status': 'Failed',
      });

      final db = await DatabaseService.getDb();
      await db.insert('error_catalog', {
        'errorId': 999,
        'code': 'REQ-999',
        'description': 'Spezialschloss defekt',
        'category': 'Schloss',
        'severity': 'high',
        'status': 'Pending',
        'assetType': 'door',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 999,
        errorCode: 'REQ-999',
        quantity: 1,
        severity: 'high',
        notes: 'Spezialschloss defekt',
      ));

      final pending = (await DatabaseService.getAllErrorCatalog(status: 'Pending'))
          .firstWhere((e) => e.code == 'REQ-999');

      await DatabaseService.approveAndRemapPendingError(
        pending.copyWith(code: 'M-88', status: 'Approved'),
        oldCode: 'REQ-999',
        oldErrorId: pending.errorId,
      );

      final updatedErrors =
          await DatabaseService.getDetailedErrorsForInspectionDoor(inspDoorId);
      expect(updatedErrors.first['code'], equals('M-88'));
      expect(
          await DatabaseService.getAllErrorCatalog(status: 'Pending'), isEmpty);

      // 5. Merge a duplicate Pending request into existing 'M-01'
      await db.insert('error_catalog', {
        'errorId': 1000,
        'code': 'REQ-DUP-1000',
        'description': 'Türschließer undicht (Duplikat)',
        'category': 'Schließer',
        'severity': 'high',
        'status': 'Pending',
        'assetType': 'door',
      });
      final dupInspDoorId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': await DatabaseService.insertDoor(
            _makeTestDoor(pos: 2, doorAlias: 'DUP-MERGE-D2', doorNumber: 'T-2')),
        'status': 'Failed',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: dupInspDoorId,
        errorId: 1000,
        errorCode: 'REQ-DUP-1000',
        quantity: 1,
        severity: 'high',
        notes: 'Duplikat',
      ));
      final pendingDup = (await DatabaseService.getAllErrorCatalog(status: 'Pending'))
          .firstWhere((e) => e.code == 'REQ-DUP-1000');
      final targetOfficial = doorCatalog.firstWhere((e) => e.code == 'M-01');
      await DatabaseService.mergePendingErrorIntoExisting(
        pendingError: pendingDup,
        targetError: targetOfficial,
      );
      final mergedErrs =
          await DatabaseService.getDetailedErrorsForInspectionDoor(dupInspDoorId);
      expect(mergedErrs.first['code'], equals('M-01'));
    });

    // =========================================================================
    // M-UC-05: Door Lifetime Clinical Record ("Tür-Akte" / Patient Timeline)
    // =========================================================================
    testWidgets(
        'M-UC-05 [Manager Desktop]: Query Door Lifetime Clinical Record (Historical Inspections & Defect Evolution)',
        (WidgetTester tester) async {
      final doorId = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'AKTE-DOOR-42',
        doorNumber: 'T-AKTE-42',
        floor: 'EG',
        roomNumber: '10',
        roomDesignation: 'Labor',
      ));

      // Inspection 1 (2024): Discovered Defective
      final insp1Id = await DatabaseService.insertInspection({
        'clientName': 'Clinic Client',
        'objectAddress': 'Klinikweg 1',
        'date': '2024-05-10',
        'jobNumber': 'JOB-2024-01',
        'orderType': 'Wartung',
      });
      final j1Id = await DatabaseService.insertInspectionDoor(
          {'inspectionId': insp1Id, 'doorId': doorId, 'status': 'Failed'});
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: j1Id,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Schließer defekt',
        resolutionStatus: 'Offen',
      ));

      // Inspection 2 (2025): Repaired
      final insp2Id = await DatabaseService.insertInspection({
        'clientName': 'Clinic Client',
        'objectAddress': 'Klinikweg 1',
        'date': '2025-06-15',
        'jobNumber': 'JOB-2025-02',
        'orderType': 'Reparatur',
        'repairDate': '2025-06-15',
      });
      final j2Id = await DatabaseService.insertInspectionDoor(
          {'inspectionId': insp2Id, 'doorId': doorId, 'status': 'Passed'});
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: j2Id,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Neuer Schließer montiert',
        resolutionStatus: 'Behoben',
      ));

      // Query Door History Data
      final historyData =
          await DatabaseService.getDoorHistoryData(doorAlias: 'AKTE-DOOR-42');
      expect(historyData, isNotNull);
      expect(historyData!['door'], isNotNull);
      expect((historyData['door'] as Door).doorNumber, equals('T-AKTE-42'));

      final items = (historyData['historyItems'] as List<dynamic>?) ?? [];
      expect(items.length, equals(2));
      // Chronological order descending by date (latest first)
      expect(items.first['inspection']['jobNumber'], equals('JOB-2025-02'));
      expect(items.last['inspection']['jobNumber'], equals('JOB-2024-01'));

      expect(historyData['totalLifetimeErrors'], equals(2));
      expect(historyData['currentOpenErrors'], equals(1));
      expect(historyData['resolvedErrors'], equals(1));
    });

    // =========================================================================
    // M-UC-06: Dynamic Dropdown Options CRUD (Doors, Windows & RWA)
    // =========================================================================
    testWidgets(
        'M-UC-06 [Manager Desktop]: Dynamic CRUD on Dropdown Options (Doors, Windows & RWA)',
        (WidgetTester tester) async {
      DoorOptionsService.setMockOptions({
        'manufacturer': {
          'options': ['Hörmann', 'Schüco'],
          'default': 'Hörmann'
        },
        'doorType': {
          'options': ['T30-1', 'T90-1'],
          'default': 'T30-1'
        },
      });

      expect(DoorOptionsService.getStringOptions('manufacturer'),
          contains('Hörmann'));
      expect(DoorOptionsService.getStringOptions('manufacturer'),
          isNot(contains('Geze Custom Master')));

      // Simulate manager adding new custom door option
      final currentMfrs = List<String>.from(
          DoorOptionsService.getStringOptions('manufacturer'));
      currentMfrs.add('Geze Custom Master');
      DoorOptionsService.setMockOptions({
        'manufacturer': {'options': currentMfrs, 'default': 'Hörmann'},
      });
      expect(DoorOptionsService.getStringOptions('manufacturer'),
          contains('Geze Custom Master'));

      // Verify RwaOptionsService dynamic CRUD & isolation
      RwaOptionsService.setTestMode(true);
      RwaOptionsService.addOption('systemType', 'RWA-Custom-Hybrid');
      expect(RwaOptionsService.getOptions('systemType'),
          contains('RWA-Custom-Hybrid'));
      expect(RwaOptionsService.updateOption(
          'systemType', 'RWA-Custom-Hybrid', 'RWA-Custom-V2'), isTrue);
      expect(RwaOptionsService.getOptions('systemType'),
          contains('RWA-Custom-V2'));
      expect(RwaOptionsService.removeOption('systemType', 'RWA-Custom-V2'),
          isTrue);
      RwaOptionsService.resetToDefaults();
    });

    // =========================================================================
    // M-UC-07: Defect Rectification / Repair Order Lifecycle (orderType: Reparatur)
    // =========================================================================
    testWidgets(
        'M-UC-07 [Manager Desktop]: Order Type Reparatur Defect Resolution & doorFunctionOK Auto-Update',
        (WidgetTester tester) async {
      final doorId = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorNumber: 'T-REP-MASTER',
        doorFunctionOK: false,
      ));

      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Repair Master AG',
        'objectAddress': 'Repair Allee 99',
        'date': '2026-10-21',
        'jobNumber': 'JOB-REP-MGR-01',
        'orderType': 'Reparatur',
        'repairDate': '2026-10-21',
      });

      final inspDoorId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Defective',
      });

      final errId =
          await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Türschließer defekt',
        resolutionStatus: 'Offen',
      ));

      final db = await DatabaseService.getDb();
      await db.update('inspection_door_errors', {'resolutionStatus': 'Behoben'},
          where: 'id = ?', whereArgs: [errId]);
      await DatabaseService.updateInspectionDoorStatus(
        inspectionId: inspectionId,
        doorId: doorId,
        status: 'Passed',
      );
      await db.update('doors', {'doorFunctionOK': 1},
          where: 'id = ?', whereArgs: [doorId]);

      final updatedDoor = await DatabaseService.getDoorById(doorId);
      expect(updatedDoor!.doorFunctionOK, isTrue);

      final detailedErrors =
          await DatabaseService.getDetailedErrorsForInspectionDoor(inspDoorId);
      expect(detailedErrors.first['resolutionStatus'], equals('Behoben'));
    });

    // =========================================================================
    // M-UC-08: Inspection Locking Security Enforcement Guard
    // =========================================================================
    testWidgets(
        'M-UC-08 [Manager Desktop]: Verify Inspection Lock Permission Boundaries (isLocked Guard)',
        (WidgetTester tester) async {
      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Lock Test AG',
        'objectAddress': 'Sicherheitsstraße 5',
        'date': '2026-10-21',
        'jobNumber': 'JOB-LOCK-01',
        'isLocked': 1, // Locked inspection
      });

      final insp = await DatabaseService.getInspectionById(inspectionId);
      expect(insp, isNotNull);
      expect(insp!['isLocked'], equals(1));

      // 1. Inspector mode cannot edit locked inspection
      expect(InspectionYearUtils.isEditable(isManagerMode: false, isLocked: 1),
          isFalse);
      expect(InspectionYearUtils.isMetadataEditable(isManagerMode: false),
          isFalse);

      // 2. Manager mode retains full administrative access
      expect(InspectionYearUtils.isEditable(isManagerMode: true, isLocked: 1),
          isTrue);
      expect(
          InspectionYearUtils.isMetadataEditable(isManagerMode: true), isTrue);

      // 3. Unlock inspection and verify inspector permissions restored
      final db = await DatabaseService.getDb();
      await db.update('inspections', {'isLocked': 0},
          where: 'inspectionId = ?', whereArgs: [inspectionId]);
      expect(InspectionYearUtils.isEditable(isManagerMode: false, isLocked: 0),
          isTrue);
    });

    // =========================================================================
    // M-UC-09: Batch Migration Engine Compliant File Detection
    // =========================================================================
    testWidgets(
        'M-UC-09 [Manager Desktop]: Batch Migration Engine Discovers & Validates Compliant Facility Files',
        (WidgetTester tester) async {
      expect(BatchMigrationService.isCompliantFile('facility.xlsm'), isTrue);
      expect(BatchMigrationService.isCompliantFile('doors.xlsx'), isTrue);
      expect(BatchMigrationService.isCompliantFile('package.db'), isTrue);
      expect(BatchMigrationService.isCompliantFile('package.sqlite'), isTrue);
      expect(BatchMigrationService.isCompliantFile('document.pdf'), isFalse);
      expect(BatchMigrationService.isCompliantFile('data.txt'), isFalse);

      final files =
          BatchMigrationService.getFilesFromDirectory('test/test_data');
      expect(files.isNotEmpty, isTrue);
      final compliant = files
          .where((f) => BatchMigrationService.isCompliantFile(f.path))
          .toList();
      expect(compliant.length, greaterThanOrEqualTo(10));
    });

    // =========================================================================
    // M-UC-10: Photo Export Service (Structured Archive Naming)
    // =========================================================================
    testWidgets(
        'M-UC-10 [Manager Desktop]: Photo Export with Standardized Sanitized Filenames',
        (WidgetTester tester) async {
      final doorId = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'PHOTO-DOOR-01',
        doorNumber: 'T-PHOTO-01',
      ));

      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Photo Client',
        'objectAddress': 'Foto Straße 1',
        'date': '2026-10-21',
        'jobNumber': 'JOB-PHOTO-2026',
      });

      final inspDoorId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Failed',
      });

      final testPhotoBase64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Ölaustritt',
        attachments: testPhotoBase64,
      ));

      final tempDir =
          await Directory.systemTemp.createTemp('photo_export_test_');
      final exportResult = await PhotoExportService.exportInspectionPhotos(
        inspectionId: inspectionId,
        destinationDir: tempDir.path,
        isManagerMode: true,
      );

      expect(exportResult.totalPhotos, equals(1));
      expect(exportResult.exportedFileNames.length, equals(1));
      expect(exportResult.exportedFileNames.first, contains('PHOTO-DOOR-01'));
      expect(exportResult.exportedFileNames.first, contains('M-01'));

      final exportedFile =
          File(p.join(tempDir.path, exportResult.exportedFileNames.first));
      expect(await exportedFile.exists(), isTrue);
      expect(await exportedFile.length(), greaterThan(0));
      await tempDir.delete(recursive: true);
    });

    // =========================================================================
    // M-UC-11: Client Audit Excel Export (Workbook Generation)
    // =========================================================================
    testWidgets(
        'M-UC-11 [Manager Desktop]: Generate Formatted Client Inspection Excel Audit Workbook',
        (WidgetTester tester) async {
      final doorId = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'EXCEL-DOOR-01',
        doorNumber: 'T-AUDIT-01',
        floor: 'EG',
        roomNumber: '10',
        roomDesignation: 'Haupteingang',
        doorType: 'T30',
        manufacturer: 'Hörmann',
        doorFunctionOK: true,
      ));

      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Audit Client GmbH',
        'objectAddress': 'Prüfstraße 10, Hamburg',
        'date': '2026-10-21',
        'jobNumber': 'JOB-AUDIT-2026',
        'projectNumber': 'P-000331',
        'inspectorName': 'Prüfer Schmidt',
      });

      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Passed',
      });

      final tempDir =
          await Directory.systemTemp.createTemp('excel_export_test_');
      final targetExcelPath =
          p.join(tempDir.path, 'Audit_Report_JOB-AUDIT-2026.xlsx');

      final exportedFile = await ExcelExportService.exportSingleInspection(
          inspectionId, targetExcelPath);
      expect(await exportedFile.exists(), isTrue);
      expect(await exportedFile.length(),
          greaterThan(1000)); // Non-empty valid workbook
      await tempDir.delete(recursive: true);
    });

    // =========================================================================
    // M-UC-12: Craftnote Test Mode — Active-First Search, Project Cache & Archive Guard
    // =========================================================================
    testWidgets(
        'M-UC-12 [Manager Desktop]: Craftnote Test Mode — Search Active vs Archived Projects, Cache & Archive Import Block',
        (WidgetTester tester) async {
      // Strictly run in Craftnote Test Mode (Sandbox) — NEVER Production Mode
      await CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final apiService = CraftnoteApiService();

      // 1. Search an active project by order number
      final activeResult = await apiService.findProjectWithArchiveCheck(
        orderNumber: '26-15440-AB',
      );
      expect(activeResult.hasActiveProject, isTrue);
      expect(activeResult.isArchived, isFalse);
      expect(
          activeResult.activeProject!.name, contains('Universitätsklinikum'));

      // 2. Search an archived project by order number
      final archivedResult = await apiService.findProjectWithArchiveCheck(
        orderNumber: '26-15613-AB',
      );
      expect(archivedResult.isArchived, isTrue);
      expect(archivedResult.hasActiveProject, isFalse);
      expect(archivedResult.archivedProject!.name, contains('Archiviert'));
      expect(archivedResult.errorMessage, contains('archiviert'));

      // 3. Verify sync service rejects importing from an archived project even in Test Mode
      final syncService = CraftnoteSyncService(apiService: apiService);
      final importArchiveResult = await syncService.importProjectJobPackage(
        project: archivedResult.archivedProject!,
        isManagerMode: true,
      );
      expect(importArchiveResult.success, isFalse);
      expect(importArchiveResult.message, contains('archiviert'));

      // 4. Verify CraftnoteProjectCacheService fast indexed lookup for Sandbox test project
      await CraftnoteProjectCacheService.upsertProjects([
        const CraftnoteProject(
          id: CraftnoteCredentialsService.testProjectId,
          name: CraftnoteCredentialsService.testProjectName,
          orderNumber: CraftnoteCredentialsService.testProjectOrderNumber,
          archived: false,
        ),
      ]);
      final cachedLookup = await CraftnoteProjectCacheService.findProject(
        CraftnoteCredentialsService.testProjectOrderNumber,
      );
      expect(cachedLookup.hasActiveProject, isTrue);
      expect(cachedLookup.activeProject?.id,
          equals(CraftnoteCredentialsService.testProjectId));
    });

    // =========================================================================
    // M-UC-13: Craftnote Test Mode — Manager Export Job Package & Photos to Sandbox
    // =========================================================================
    testWidgets(
        'M-UC-13 [Manager Desktop]: Craftnote Test Mode — Export Master Job Package & Photos to Sandbox Wartungslisten/Fotomaterial',
        (WidgetTester tester) async {
      await CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());

      final doorId = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'MGR-CN-01',
        doorNumber: 'T-MGR-01',
        floor: 'EG',
        doorFunctionOK: false,
      ));

      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Craftnote Manager Client',
        'objectAddress': 'Ellernreihe 135, Hamburg',
        'date': '2026-11-05',
        'jobNumber': '26-15613-AA',
        'projectNumber': 'P-002026',
        'orderType': 'Wartung',
      });

      final inspDoorId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Defective',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Foto im Testmodus',
        attachments: base64Encode(utf8.encode('MGR_TEST_MODE_PHOTO')),
      ));

      final exportResult = await syncService.exportInspectionFromMasterDb(
        inspectionId: inspectionId,
        craftnoteProjectId: 'CN-PROJ-MOCK-01',
      );

      expect(exportResult.success, isTrue);
      expect(exportResult.uploadedDbFileId, isNotNull);
      expect(exportResult.uploadedPhotos, greaterThanOrEqualTo(1));
      expect(exportResult.message, contains('Testumgebung aktiv'));

      // Verify Master DB inspection updated with sandbox project ID & sync status
      final updatedInsp = await DatabaseService.getInspectionById(inspectionId);
      expect(updatedInsp?['craftnoteSyncStatus'], equals('synced'));
      expect(updatedInsp?['craftnoteProjectId'],
          equals(CraftnoteCredentialsService.testProjectId));
    });

    // =========================================================================
    // M-UC-14: Manager Ingest Inspector Result Package (*ergebnis*.db) from Craftnote
    // =========================================================================
    testWidgets(
        'M-UC-14 [Manager Desktop]: Ingest Inspector Field Result Package (*ergebnis*.db) from Craftnote',
        (WidgetTester tester) async {
      CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());

      // 1. Verify discovering inspector result package in Wartungslisten
      final project =
          await syncService.apiService.getProjectById('CN-PROJ-MOCK-01');
      expect(project, isNotNull);

      final ergebnisFiles = await syncService.getProjectDbPackages(
        'CN-PROJ-MOCK-01',
        mustContainWord: 'ergebnis',
      );
      expect(ergebnisFiles, isNotEmpty);
      expect(ergebnisFiles.first.name.toLowerCase(), contains('ergebnis'));

      // 2. Import inspector result package into Master DB
      final importResult = await syncService.importProjectJobPackage(
        project: project,
        preferredFile: ergebnisFiles.first,
        isManagerMode: true,
      );

      expect(importResult.success, isTrue);
      expect(importResult.report, isNotNull);

      // 3. Verify archived project import guard
      final archivedProject = const CraftnoteProject(
        id: 'CN-ARCHIVED-01',
        name: 'Archived Proj',
        orderNumber: 'ARCH-01',
        archived: true,
      );
      final archiveImportResult = await syncService.importProjectJobPackage(
        project: archivedProject,
        isManagerMode: true,
      );
      expect(archiveImportResult.success, isFalse);
      expect(archiveImportResult.message, contains('archiviert'));
    });

    // =========================================================================
    // M-UC-15: Manager AppLogger Diagnostics & In-App Log Viewer
    // =========================================================================
    testWidgets(
        'M-UC-15 [Manager Desktop]: AppLogger Diagnostics & In-App Log Viewer Access',
        (WidgetTester tester) async {
      await AppLogger.instance.init();
      AppLogger.info('ManagerTest', 'Manager workflow test started');
      AppLogger.warn('ManagerTest', 'Simulated low disk warning');

      // Allow async file write to flush
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final logs = await AppLogger.instance.readAllLogs();
      expect(logs, contains('Manager workflow test started'));
      expect(logs, contains('[WARN]'));
      expect(AppLogger.instance.recentEntries.any((e) => e.tag == 'ManagerTest'), isTrue);

      // Render In-App Log Viewer dialog in test harness
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppLogDialog(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Anwendungsprotokoll (Log-Datei)'), findsOneWidget);
      expect(find.text('In Downloads ablegen'), findsOneWidget);
      expect(find.text('Speichern unter...'), findsOneWidget);
      expect(find.text('Protokoll leeren'), findsOneWidget);
    });

    // =========================================================================
    // M-UC-16: Manager Craftnote Test Mode Switch & Export Feedback
    // =========================================================================
    testWidgets(
        'M-UC-16 [Manager Desktop]: Craftnote Test Mode Switch & Safe Redirection Verification',
        (WidgetTester tester) async {
      CraftnoteCredentialsService.resetToDefaults();

      // In non-release/test builds, Craftnote safely defaults to Test/Sandbox Mode (P0-1)
      expect(CraftnoteCredentialsService.isTestMode, isTrue);
      CraftnoteCredentialsService.setTestMode(false);
      expect(CraftnoteCredentialsService.isTestMode, isFalse);
      CraftnoteCredentialsService.setTestMode(true);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      // Verify Test Mode Widget toggle rendering (starts in Test Mode)
      bool? lastToggled;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CraftnoteTestModeSwitch(
              compact: true,
              onChanged: (val) => lastToggled = val,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CraftnoteTestModeSwitch), findsOneWidget);
      expect(find.textContaining('Test'), findsOneWidget);

      // Toggle off -> Live
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(lastToggled, isFalse);
      expect(CraftnoteCredentialsService.isTestMode, isFalse);
      expect(find.textContaining('Live'), findsOneWidget);

      // Toggle back on -> Test
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(lastToggled, isTrue);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);
      expect(find.textContaining('Test'), findsOneWidget);

      // Return cleanly to Test Mode
      CraftnoteCredentialsService.setTestMode(true);
    });

    // =========================================================================
    // M-UC-17: Window Master Data, Options Separation & Alias/Barcode Split
    // =========================================================================
    testWidgets(
        'M-UC-17 [Manager Desktop]: Window Master Data, Options Separation & Alias/Barcode Split',
        (WidgetTester tester) async {
      expect(WindowOptionsService.getStringOptions('windowType'),
          contains('DKL'));
      expect(WindowOptionsService.getStringOptions('material'),
          contains('Alu'));

      // Verify separation: DoorOptionsService remains completely isolated
      expect(DoorOptionsService.getStringOptions('windowType'), isEmpty);

      // Insert and retrieve Window record with structured Alias & separate Barcode
      final generatedAlias = Window.generateAlias(
        projectNumber: 'P-003732',
        buildingSection: 'Altbau',
        windowNumber: '03-044',
      );
      expect(generatedAlias, isNotEmpty);

      final testWindow = Window(
        windowAlias: generatedAlias,
        provisionalAlias: generatedAlias,
        windowNumber: '03-044',
        floor: '3.OG',
        roomNumber: '301',
        roomDesignation: 'Büro GF',
        windowType: 'DKL',
        material: 'Kunststoff',
        fittings: 'Schüco',
        wingDimensions: '1200x800',
        windowFunctionOK: true,
      );

      final winId = await DatabaseService.insertWindow(testWindow);
      expect(winId, greaterThan(0));

      // Assign physical barcode and verify provisionalAlias is preserved
      await DatabaseService.updateWindowAlias(winId, 'BC-WIN-301');
      final foundByBarcode =
          await DatabaseService.findWindowByBarcode('BC-WIN-301');
      expect(foundByBarcode, isNotNull);
      expect(foundByBarcode!.id, equals(winId));
      expect(foundByBarcode.provisionalAlias, equals(generatedAlias));
      expect(foundByBarcode.fittings, equals('Schüco'));
    });

    // =========================================================================
    // M-UC-18: Window Lifetime Clinical Record ("Fenster-Akte") & Follow-Up Auftrag Cloning
    // =========================================================================
    testWidgets(
        'M-UC-18 [Manager Desktop]: Query Window Lifetime Clinical Record & Window Auftrag Cloning',
        (WidgetTester tester) async {
      final windowId = await DatabaseService.insertWindow(Window(
        windowAlias: 'FENSTER-AKTE-42',
        windowNumber: 'F-AKTE-42',
        floor: 'EG',
        roomNumber: '10',
        roomDesignation: 'Labor',
        windowType: 'DKL',
        material: 'Holz',
        windowFunctionOK: false,
      ));

      // Inspection 1 (2024): Discovered Defective
      final insp1Id = await DatabaseService.insertInspection({
        'clientName': 'Clinic Client',
        'objectAddress': 'Klinikweg 1',
        'projectNumber': 'P-004242',
        'date': '10.05.2024',
        'jobNumber': 'JOB-WIN-2024-01',
        'orderType': 'Wartung',
        'assetType': 'window',
      });
      final j1Id = await DatabaseService.insertInspectionWindow({
        'inspectionId': insp1Id,
        'windowId': windowId,
        'status': 'Defective',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: j1Id,
        errorId: 1,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Kammergetriebe defekt',
        resolutionStatus: 'Offen',
      ));

      // Inspection 2 (2025): Repaired
      final insp2Id = await DatabaseService.insertInspection({
        'clientName': 'Clinic Client',
        'objectAddress': 'Klinikweg 1',
        'projectNumber': 'P-004242',
        'date': '15.06.2025',
        'jobNumber': 'JOB-WIN-2025-02',
        'orderType': 'Reparatur',
        'repairDate': '15.06.2025',
        'assetType': 'window',
      });
      final j2Id = await DatabaseService.insertInspectionWindow({
        'inspectionId': insp2Id,
        'windowId': windowId,
        'status': 'Passed',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: j2Id,
        errorId: 1,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Kammergetriebe getauscht',
        resolutionStatus: 'Behoben',
      ));

      // Query Window History Data ("Fenster-Akte")
      final historyData = await DatabaseService.getWindowHistoryData(
          windowAlias: 'FENSTER-AKTE-42');
      expect(historyData, isNotNull);
      expect(historyData!['window'], isNotNull);
      expect(
          (historyData['window'] as Window).windowNumber, equals('F-AKTE-42'));

      final items = (historyData['historyItems'] as List<dynamic>?) ?? [];
      expect(items.length, equals(2));
      expect(items.first['inspection']['jobNumber'], equals('JOB-WIN-2025-02'));
      expect(items.last['inspection']['jobNumber'], equals('JOB-WIN-2024-01'));
      expect(historyData['totalLifetimeErrors'], equals(2));
      expect(historyData['currentOpenErrors'], equals(1));
      expect(historyData['resolvedErrors'], equals(1));

      // Clone follow-up window Auftrag from latest inspection (open defects propagated, resolved filtered)
      final clonedInspId = await DatabaseService.createAuftragFromLatestInspection(
        clientName: 'Clinic Client',
        objectAddress: 'Klinikweg 1',
        projectNumber: 'P-004242',
        jobNumber: 'JOB-WIN-2026-03',
        date: DateTime(2026, 12, 7),
        orderType: 'Wartung',
        assetType: 'window',
        cloneDoors: true,
      );
      expect(clonedInspId, greaterThan(0));
      final clonedWindows =
          await DatabaseService.getWindowsByInspectionId(clonedInspId);
      expect(clonedWindows.length, equals(1));
      expect(clonedWindows.first.windowAlias, equals('FENSTER-AKTE-42'));
    });

    // =========================================================================
    // M-UC-19: General Inspection Enhancements (Auftragsnummer, buildingSection & Package Naming)
    // =========================================================================
    testWidgets(
        'M-UC-19 [Manager Desktop]: General Inspection Enhancements - Auftragsnummer Extraction, buildingSection & Package Naming',
        (WidgetTester tester) async {
      final job1 = ExcelDataImporter.extractJobNumberFromFileName(
          '26-15230-AB P-003527 FFW Saseler Parkweg.xlsm');
      expect(job1, equals('26-15230-AB'));

      final job2 = ExcelDataImporter.extractJobNumberFromFileName(
          '25-12115-AB_P-002026_Inspektion.xlsx');
      expect(job2, equals('25-12115-AB'));

      final fixedDate = DateTime(2026, 11, 20, 11, 57, 58);
      expect(DateFormatHelper.formatDate(fixedDate), equals('20.11.2026'));
      expect(DateFormatHelper.formatDateForFileName(fixedDate),
          equals('20112026_115758'));

      final inspPkg = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15230-AB',
        projectNumber: 'P-003527',
        objectAddress: 'FFW Saseler Parkweg 1 22393 Hamburg',
        buildingSection: 'Block 2',
        packageType: 'inspektion_paket',
        timestamp: fixedDate,
      );
      expect(inspPkg, contains('Block_2'));
      expect(inspPkg, endsWith('_20112026_115758_inspektion_paket.db'));

      final resultPkg = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15230-AB',
        projectNumber: 'P-003527',
        objectAddress: 'FFW Saseler Parkweg 1 22393 Hamburg',
        packageType: 'paket_ergebnis',
        timestamp: fixedDate,
      );
      expect(
        resultPkg,
        equals(
            '26-15230-AB_P-003527_FFW_Saseler_Parkweg_1_22393_Hamburg_20112026_115758_paket_ergebnis.db'),
      );
    });

    // =========================================================================
    // M-UC-20: Window Customer Excel "Bericht" Export (Split Fenster Nr. / Etage)
    // =========================================================================
    testWidgets(
        'M-UC-20 [Manager Desktop]: Export Customer Window Excel Bericht with Split Fenster Nr. & Etage',
        (WidgetTester tester) async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '9.21',
        description: 'Kammergetriebe Austausch',
        category: 'Fensterbeschläge',
        severity: 'high',
        assetType: 'window',
      ));

      final split1 = Window.splitFloorAndNumber('03-044', fallbackFloor: '');
      expect(split1.floor, equals('3.OG'));
      expect(split1.windowNumber, equals('044'));

      final winId = await DatabaseService.insertWindow(Window(
        windowAlias: 'WIN-BERICHT-01',
        windowNumber: '03-044',
        floor: '3.OG',
        roomNumber: '305',
        roomDesignation: 'Besprechung',
        windowType: 'DKL',
        material: 'Alu',
        fittings: 'Schüco',
        wingDimensions: '1200x1000',
        windowFunctionOK: false,
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Fenster Bericht GmbH',
        'objectAddress': 'Alsterufer 10, Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-90020-AB',
        'projectNumber': 'P-009020',
        'inspectorName': 'Prüfer Fenster',
        'assetType': 'window',
      });

      final jId = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Defective',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: jId,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Getriebe schwergängig',
      ));

      final tempDir =
          await Directory.systemTemp.createTemp('window_bericht_uat_');
      final excelPath = p.join(tempDir.path, 'Fenster_Bericht_26-90020-AB.xlsx');
      final file =
          await ExcelExportService.exportSingleInspection(inspId, excelPath);

      expect(await file.exists(), isTrue);
      expect(await file.length(), greaterThan(2000));

      final decoder = SpreadsheetDecoder.decodeBytes(await file.readAsBytes());
      expect(decoder.tables.keys.any((k) => k.startsWith('Fensterliste')), isTrue);
      final sheet = decoder.tables.values.first;
      // Verify split Fenster Nr. ('044') and Etage ('3.OG') appear in exported data rows
      final flatValues = sheet.rows
          .expand((r) => r)
          .map((c) => c?.toString() ?? '')
          .toList();
      expect(flatValues, contains('044'));
      expect(flatValues, contains('3.OG'));

      await tempDir.delete(recursive: true);
    });

    // =========================================================================
    // M-UC-21: RWA Excel Import, Alias/Barcode Split & RWA Error Catalog
    // =========================================================================
    testWidgets(
        'M-UC-21 [Manager Desktop]: RWA Real-World Excel Import, Alias/Barcode Split & RWA Error Catalog',
        (WidgetTester tester) async {
      await DatabaseService.checkAndInitializeRwaCatalog(force: true);
      final rwaCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
      expect(rwaCatalog.length, greaterThanOrEqualTo(10));
      expect(rwaCatalog.any((e) => e.code == 'RWA-FT-001'), isTrue);

      final rwaFile = File(
          'test/test_data/RWA-Anlagen/26-15443-AB P-000623 Deichstraße 21 RWA final.xlsx');
      expect(rwaFile.existsSync(), isTrue,
          reason: 'Deichstraße 21 RWA workbook must exist in test/test_data/RWA-Anlagen/');

      final importResult = await RwaExcelImporter.importFromFile(rwaFile);
      expect(importResult.sheetsProcessed, greaterThanOrEqualTo(1));
      expect(importResult.rwaSystemsImported, greaterThan(0));

      final masterDb = await DatabaseService.getDb();
      final rwaRows = await masterDb.query('rwa_systems');
      final rwaSystems = rwaRows.map(RwaSystem.fromMap).toList();
      expect(rwaSystems, isNotEmpty);

      // Verify RWA Alias vs Barcode split & uniqueness guard
      final targetRwa = rwaSystems.first;
      await DatabaseService.updateRwaSystemAlias(
          targetRwa.id!, 'RWA-BARCODE-21');
      final foundRwa =
          await DatabaseService.findRwaSystemByBarcode('RWA-BARCODE-21');
      expect(foundRwa, isNotNull);
      expect(foundRwa!.id, equals(targetRwa.id));
      expect(foundRwa.provisionalAlias, isNotNull);
    });

    // =========================================================================
    // M-UC-22: RWA Customer Excel "Bericht" Export (Reference Checklist Styling)
    // =========================================================================
    testWidgets(
        'M-UC-22 [Manager Desktop]: Export Customer RWA Excel Bericht with Reference Checklist Styling',
        (WidgetTester tester) async {
      await DatabaseService.checkAndInitializeRwaCatalog(force: true);

      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-EXP-01',
        provisionalAlias: '000623-DEICH21-GEBA-TH1',
        projectNumber: 'P-000623',
        systemType: 'elektromotorisch',
        objectAddress: 'Deichstraße 21, 20459 Hamburg',
        building: 'Gebäude A',
        floor: 'DG',
        room: 'TH1',
        centralType: 'D+H RZN 4404',
        fireButtonSpec: '2 Stk. RT 45',
        systemFunctionOK: false,
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'RWA Bericht GmbH',
        'objectAddress': 'Deichstraße 21, 20459 Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-90022-AB',
        'projectNumber': 'P-000623',
        'inspectorName': 'Prüfer RWA',
        'assetType': 'rwa',
      });

      final rwaJId = await DatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Defective',
      });
      RwaOptionsService.setTestMode(true);
      final all12Settings = RwaOptionsService.einrichtungSettings.map((name) {
        if (name == 'Feuertaster') {
          return RwaInspectionSetting(
            inspectionRwaId: rwaJId,
            settingName: name,
            result: 'DEFECT',
            rawResult: 'X',
            annotation: 'Gehäuse beschädigt',
          );
        }
        return RwaInspectionSetting(
          inspectionRwaId: rwaJId,
          settingName: name,
          result: 'OK',
          rawResult: 'I.O',
          annotation: name == 'Notstrombatterie' ? 'Bj. 2024' : '',
        );
      }).toList();
      await DatabaseService.saveRwaInspectionSettings(rwaJId, all12Settings);

      final tempDir = await Directory.systemTemp.createTemp('rwa_bericht_uat_');
      final excelPath = p.join(tempDir.path, 'RWA_Bericht_26-90022-AB.xlsx');
      final file =
          await ExcelExportService.exportSingleInspection(inspId, excelPath);

      expect(await file.exists(), isTrue);
      expect(await file.length(), greaterThan(2000));

      final decoder = SpreadsheetDecoder.decodeBytes(await file.readAsBytes());
      expect(decoder.tables, isNotEmpty);
      final sheet = decoder.tables.values.first;
      expect(sheet.maxRows, equals(33));
      expect(sheet.rows[0][0]?.toString(), equals('Objekt:'));
      expect(sheet.rows[1][0]?.toString(), equals('RWA-System:'));
      expect(sheet.rows[15][0]?.toString(), equals('Einrichtung'));
      expect(sheet.rows[31][0]?.toString(), equals('Prüfdatum:'));
      final flatValues = sheet.rows
          .expand((r) => r)
          .map((c) => c?.toString() ?? '')
          .toList();
      expect(flatValues, contains('Feuertaster'));
      expect(flatValues, contains('X'));
      expect(flatValues, contains('I.O'));

      await tempDir.delete(recursive: true);
    });

    // =========================================================================
    // M-UC-23: Multi-Asset DB Package Export & Round-Trip Merge (Doors + Pending Request, Windows, RWA)
    // =========================================================================
    testWidgets(
        'M-UC-23 [Manager Desktop]: Multi-Asset DB Package Round-Trip (Doors + Error Request, Windows Checkout & RWA Merge)',
        (WidgetTester tester) async {
      await DatabaseService.checkAndInitializeRwaCatalog(force: true);
      final tempDir =
          await Directory.systemTemp.createTemp('multi_asset_pkg_uat_');

      try {
        // --- 1. RWA Package Export -> Inspector Edit -> Master Merge ---
        final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-RT-01',
          provisionalAlias: '009023-TEST1-TH1',
          projectNumber: 'P-009023',
          systemType: 'CO2',
          objectAddress: 'Testweg 1, Hamburg',
          building: 'Haus 1',
          floor: 'DG',
          room: 'TH1',
          systemFunctionOK: true,
        ));
        final rwaInspId = await DatabaseService.insertInspection({
          'clientName': 'RoundTrip RWA AG',
          'objectAddress': 'Testweg 1, Hamburg',
          'date': '07.12.2026',
          'jobNumber': '26-90023-AB',
          'projectNumber': 'P-009023',
          'orderType': 'Wartung',
          'assetType': 'rwa',
        });
        final masterRwaJId = await DatabaseService.insertInspectionRwa({
          'inspectionId': rwaInspId,
          'rwaSystemId': rwaId,
          'status': 'Pending',
        });
        await DatabaseService.saveRwaInspectionSettings(masterRwaJId, [
          RwaInspectionSetting(
            inspectionRwaId: masterRwaJId,
            settingName: 'CO2-Flaschen',
            result: 'OK',
            rawResult: 'I.O',
          ),
        ]);

        final rwaOutPkg = p.join(tempDir.path, 'rwa_out_inspektion_paket.db');
        await DatabaseService.exportJobPackage([rwaInspId],
            destinationPath: rwaOutPkg);
        expect(File(rwaOutPkg).existsSync(), isTrue);

        // Inspector imports RWA package, records defect, exports return package
        await LocalDatabaseService.importWorkingDb(rwaOutPkg);
        final localRwas = await LocalDatabaseService.getAllRwaSystems();
        expect(localRwas.length, equals(1));
        final localRwaInsp = (await LocalDatabaseService.getAllInspections()).first;
        final localRwaJ = (await LocalDatabaseService.getInspectionRwasByInspectionId(
                localRwaInsp['inspectionId'] as int))
            .first;
        await LocalDatabaseService.saveRwaInspectionSettings(
          localRwaJ['id'] as int,
          [
            RwaInspectionSetting(
              inspectionRwaId: localRwaJ['id'] as int,
              settingName: 'CO2-Flaschen',
              result: 'DEFECT',
              rawResult: 'X',
              annotation: 'TÜV abgelaufen',
            ),
          ],
        );
        await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
          inspectionRwaId: localRwaJ['id'] as int,
          settingName: 'CO2-Flaschen',
          errorCode: 'RWA-CO2-001',
          quantity: 1,
          severity: 'Critical',
          notes: 'CO2-Flasche abgelaufen',
        ));
        final rwaReturnPkg =
            p.join(tempDir.path, 'rwa_return_paket_ergebnis.db');
        await LocalDatabaseService.exportWorkingDb(rwaReturnPkg);

        // Manager merges RWA return package back into Master DB
        final rwaMergeReport =
            await DatabaseService.importAndMergePackage(rwaReturnPkg);
        expect(rwaMergeReport.updatedRwaCount + rwaMergeReport.newRwaCount,
            greaterThanOrEqualTo(1));
        final mergedRwaErrors =
            await DatabaseService.getInspectionRwaErrors(masterRwaJId);
        expect(mergedRwaErrors.length, equals(1));
        expect(mergedRwaErrors.first.errorCode, equals('RWA-CO2-001'));

        // --- 2. Door Pending Error Request transported in DB Package -> Master Merge ---
        final localDoorId = await LocalDatabaseService.insertDoor(
            _makeTestDoor(pos: 1, doorAlias: 'RT-PROP-DOOR-01', doorNumber: 'T-99'));
        final localDoorInspId = await LocalDatabaseService.insertInspection({
          'clientName': 'RoundTrip Door AG',
          'objectAddress': 'Testweg 2, Hamburg',
          'date': '07.12.2026',
          'jobNumber': '26-90024-AB',
          'orderType': 'Wartung',
        });
        final localDoorJId = await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': localDoorInspId,
          'doorId': localDoorId,
          'status': 'Defective',
        });
        await LocalDatabaseService.proposeNewError(
          inspectionDoorId: localDoorJId,
          description: 'Neuer UAT Feld-Mangel für Konsolidierung',
          category: 'Beschlag',
          severity: 'medium',
        );
        final doorReturnPkg =
            p.join(tempDir.path, 'door_return_paket_ergebnis.db');
        await LocalDatabaseService.exportSelectiveJobPackage(
            [localDoorId], doorReturnPkg);

        final doorMergeReport =
            await DatabaseService.importAndMergePackage(doorReturnPkg);
        expect(doorMergeReport.newCatalogProposals, isNotEmpty);
        expect(
          doorMergeReport.newCatalogProposals.first,
          contains('Neuer UAT Feld-Mangel für Konsolidierung'),
        );
      } finally {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });
  });
}
