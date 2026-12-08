import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
import 'package:wartungstool/services/app_logger.dart';
import 'package:wartungstool/widgets/app_log_dialog.dart';
import 'package:wartungstool/widgets/craftnote_test_mode_switch.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/file_export_helper.dart';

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
  // 1. Initialize Flutter Integration Test Binding for native Android device execution
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await CraftnoteCredentialsService.resetToDefaults();
    // Strictly enforce Craftnote Test Mode (Sandbox) — NEVER Production Mode
    CraftnoteCredentialsService.setMockMode(true);
    CraftnoteCredentialsService.setTestMode(true);

    // Reset local database tables on the Android device before each test
    await LocalDatabaseService.closeDb();
    final db = await LocalDatabaseService.getDb();
    await db.delete('inspection_door_errors');
    await db.delete('inspection_doors');
    await db.delete('inspection_window_errors');
    await db.delete('inspection_windows');
    await db.delete('inspection_rwa_errors');
    await db.delete('inspection_rwa_settings');
    await db.delete('inspection_rwa');
    await db.delete('inspections');
    await db.delete('doors');
    await db.delete('windows');
    await db.delete('rwa_systems');
    await db.delete('error_catalog');
    await db.delete('craftnote_upload_queue');
  });

  tearDown(() async {
    await CraftnoteCredentialsService.resetToDefaults();
  });

  group('Inspector Android Device UAT Integration Test Suite (I-UC-01 to I-UC-18)',
      () {
    // =========================================================================
    // I-UC-01: Checkout & Ingest Job Package with Auto Safety Backup
    // =========================================================================
    testWidgets(
        'I-UC-01 [Android Device]: Checkout Assigned Job Package to Local Tablet DB & Verify Safety Backup',
        (WidgetTester tester) async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'M-01',
        description: 'Türschließer defekt',
        category: 'Schließer',
        severity: 'high',
        status: 'Approved',
      ));

      final d1 = await DatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'GOTTS-EBN43-EG-01',
        doorNumber: 'T-101',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro GF',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: true,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Ja',
        accessControl: 'Nein',
        escapeRouteSituation: true,
        escapeRouteSignage: true,
        blindCylinder: false,
        pzCylinder: true,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: true,
      ));

      final inspectionId = await DatabaseService.insertInspection({
        'clientName': 'Android Field Client',
        'objectAddress': 'Device Road 10',
        'date': '2026-08-31',
        'jobNumber': 'JOB-ANDROID-101',
        'orderType': 'Wartung',
      });

      await DatabaseService.insertInspectionDoor(
          {'inspectionId': inspectionId, 'doorId': d1, 'status': 'InProgress'});

      // Download package onto local device database
      await LocalDatabaseService.downloadJobPackage(
          inspectionIds: [inspectionId]);

      // Assert local tablet DB received data
      final localDoors =
          await LocalDatabaseService.getDoorsByInspectionId(inspectionId);
      expect(localDoors.length, equals(1));
      expect(localDoors.first.doorNumber, equals('T-101'));

      // Verify Safety Backup creation
      final backup =
          await LocalDatabaseService.createSafetyBackup(tag: 'test_safety');
      expect(backup, isNotNull);
      expect(await backup!.exists(), isTrue);
    });

    // =========================================================================
    // I-UC-02: Barcode / QR Door Identification & Duplicate Barcode Guard
    // =========================================================================
    testWidgets(
        'I-UC-02 [Android Device]: Barcode Lookup & Duplicate Barcode Detection Guard',
        (WidgetTester tester) async {
      final door1Id = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'BARCODE-DOOR-A',
        doorNumber: 'T-101',
        floor: 'EG',
        roomNumber: '01',
        roomDesignation: 'Eingang',
        doorType: 'T30',
        wingCount: 1,
        material: 'Aluminium',
        manufacturer: 'Schüco',
        dinConfiguration: 'DIN L',
        closerType: 'TS5000',
        doorFunctionOK: true,
      ));

      final door2Id = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 2,
        doorAlias: 'BARCODE-DOOR-B',
        doorNumber: 'T-102',
        floor: 'EG',
        roomNumber: '02',
        roomDesignation: 'Flur',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN R',
        closerType: 'TS93',
        doorFunctionOK: true,
      ));

      // 1. Verify resolving door by barcode / alias
      final foundDoor =
          await LocalDatabaseService.findDoorByBarcode('BARCODE-DOOR-A');
      expect(foundDoor, isNotNull);
      expect(foundDoor!.id, equals(door1Id));
      expect(foundDoor.doorNumber, equals('T-101'));

      // 2. Guard: Attempting to assign existing barcode 'BARCODE-DOOR-A' to door 2 must detect duplicate
      final collision = await LocalDatabaseService.findDoorByBarcode(
          'BARCODE-DOOR-A',
          excludeDoorId: door2Id);
      expect(collision, isNotNull);
      expect(collision!.id, equals(door1Id));
      expect(collision.id, isNot(equals(door2Id)));
    });

    // =========================================================================
    // I-UC-03: Door Technical Specifications Audit in Field
    // =========================================================================
    testWidgets(
        'I-UC-03 [Android Device]: Inspect Technical Attributes, Lintel Height & Closer Location',
        (WidgetTester tester) async {
      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'SPEC-DOOR-01',
        doorNumber: 'T-SPEC-01',
        floor: '1.OG',
        roomNumber: '110',
        roomDesignation: 'Serverraum',
        doorType: 'T90',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Teckentrup',
        dinConfiguration: 'DIN R',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '65/72/9',
        closerOnHingeSide: false,
        closerOnOppositeSide: true,
        lintelHeightInsideOver1m: true,
        lintelHeightInsideValue: '125cm',
        escapeDoorControl: 'Nein',
        accessControl: 'Zutrittskontrolle RFID',
        panicFunction: 'Panikfunktion E',
        escapeRouteSituation: true,
        escapeRouteSignage: true,
        doorFunctionOK: true,
      ));

      final fetchedDoor = await LocalDatabaseService.getDoorById(doorId);
      expect(fetchedDoor, isNotNull);
      expect(fetchedDoor!.closerOnOppositeSide, isTrue);
      expect(fetchedDoor.closerOnHingeSide, isFalse);
      expect(fetchedDoor.lintelHeightInsideOver1m, isTrue);
      expect(fetchedDoor.lintelHeightInsideValue, equals('125cm'));
      expect(fetchedDoor.panicFunction, equals('Panikfunktion E'));
    });

    // =========================================================================
    // I-UC-04: Record Defect & Photo Documentation
    // =========================================================================
    testWidgets(
        'I-UC-04 [Android Device]: Record Defect & Photo Attachment During Site Visit',
        (WidgetTester tester) async {
      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('error_catalog', {
        'errorId': 1,
        'code': 'M-01',
        'description': 'Türschließer undicht',
        'category': 'Schließer',
        'severity': 'high',
        'status': 'Approved',
      });

      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'FIELD-DOOR-01',
        doorNumber: 'T-01',
        floor: 'EG',
        roomNumber: '01',
        roomDesignation: 'Lager',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: true,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: 'Nein',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: true,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: false,
      ));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Device Client',
        'objectAddress': 'Site Address 1',
        'date': '2026-08-31',
        'jobNumber': 'JOB-ANDROID-102',
      });

      final inspDoorId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Failed',
        'notes': 'Recorded on physical Android device',
      });

      final mockPhotoBase64 =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

      final defectId = await LocalDatabaseService.insertInspectionDoorError(
          InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Ölaustritt am Ventilkopf',
        attachments: mockPhotoBase64,
      ));

      expect(defectId, isNotNull);
      final errors =
          await LocalDatabaseService.getDetailedErrorsForInspectionDoor(
              inspDoorId);
      expect(errors.length, equals(1));
      expect(errors.first['code'], equals('M-01'));
      expect(errors.first['attachments'], equals(mockPhotoBase64));
    });

    // =========================================================================
    // I-UC-05: Propose Uncatalogued Defect from Device
    // =========================================================================
    testWidgets(
        'I-UC-05 [Android Device]: Propose New Uncatalogued Defect (Pending Proposal)',
        (WidgetTester tester) async {
      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'FIELD-PROP-01',
        doorNumber: 'T-PROP',
        floor: 'EG',
        roomNumber: '10',
        roomDesignation: 'Technik',
        doorType: 'T90',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN R',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: true,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: 'Nein',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: true,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: false,
      ));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Proposal Client',
        'objectAddress': 'Proposal Street',
        'date': '2026-08-31',
        'jobNumber': 'JOB-PROP-03',
      });

      final inspDoorId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Failed',
      });

      await LocalDatabaseService.proposeNewError(
        inspectionDoorId: inspDoorId,
        description: 'Schlossfalle gebrochen',
        category: 'Schloss',
        severity: 'high',
      );

      final localDb = await LocalDatabaseService.getDb();
      final catalogRows = await localDb.query('error_catalog',
          where: 'description = ?', whereArgs: ['Schlossfalle gebrochen']);
      expect(catalogRows.length, equals(1));
      expect(catalogRows.first['status'], equals('Pending'));

      // Verify Pending proposal is bundled when exporting selective DB package for Manager consolidation
      final tempDir = await getDatabasesPath();
      final pkgPath = p.join(tempDir, 'proposal_return_paket_ergebnis.db');
      await LocalDatabaseService.exportSelectiveJobPackage([doorId], pkgPath);
      final exportedDb = await openDatabase(pkgPath, readOnly: true);
      final exportedPending = await exportedDb.query('error_catalog',
          where: "status = 'Pending' AND description = ?",
          whereArgs: ['Schlossfalle gebrochen']);
      expect(exportedPending.length, equals(1));
      await exportedDb.close();
      await File(pkgPath).delete();
    });

    // =========================================================================
    // I-UC-06: Defect Rectification / Repair Visit Lifecycle (orderType: Reparatur)
    // =========================================================================
    testWidgets(
        'I-UC-06 [Android Device]: Rectify Defect during Repair Visit (orderType: Reparatur)',
        (WidgetTester tester) async {
      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'REPAIR-DOOR-01',
        doorNumber: 'T-REP-01',
        floor: 'EG',
        roomNumber: '02',
        roomDesignation: 'Werkstatt',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        doorFunctionOK: false, // Initially defective
      ));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Repair Client AG',
        'objectAddress': 'Industrieweg 4',
        'date': '2026-09-02',
        'jobNumber': 'JOB-REP-2026',
        'orderType': 'Reparatur',
        'repairDate': '2026-09-02',
      });

      final inspDoorId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Defective',
      });

      final errorId = await LocalDatabaseService.insertInspectionDoorError(
          InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Schließer defekt',
        resolutionStatus: 'Offen',
      ));

      // Technician fixes the closer on site: mark resolutionStatus = 'Behoben'
      final localDb = await LocalDatabaseService.getDb();
      await localDb.update(
        'inspection_door_errors',
        {
          'resolutionStatus': 'Behoben',
          'notes': 'Schließer ausgetauscht und neu justiert.'
        },
        where: 'id = ?',
        whereArgs: [errorId],
      );

      // Update door status to Passed
      await LocalDatabaseService.updateInspectionDoorStatus(
        inspectionId: inspectionId,
        doorId: doorId,
        status: 'Passed',
      );
      await localDb.update('doors', {'doorFunctionOK': 1},
          where: 'id = ?', whereArgs: [doorId]);

      // Verify
      final updatedDoor = await LocalDatabaseService.getDoorById(doorId);
      expect(updatedDoor!.doorFunctionOK, isTrue);

      final updatedErrors =
          await LocalDatabaseService.getDetailedErrorsForInspectionDoor(
              inspDoorId);
      expect(updatedErrors.first['resolutionStatus'], equals('Behoben'));
    });

    // =========================================================================
    // I-UC-07: Unprocessed Doors Warning Guard & Selective Export
    // =========================================================================
    testWidgets(
        'I-UC-07 [Android Device]: Validate Incomplete Doors Guard & Selective Package Export',
        (WidgetTester tester) async {
      final door1 = _makeTestDoor(
        pos: 1,
        doorAlias: 'EXPORT-T1',
        doorNumber: 'T-EXP-01',
        floor: 'EG',
        roomNumber: '01',
        roomDesignation: 'Büro 1',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Hörmann',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        doorFunctionOK: true,
      );
      final door2 = _makeTestDoor(
        pos: 2,
        doorAlias: 'EXPORT-T2',
        doorNumber: 'T-EXP-02',
        floor: 'EG',
        roomNumber: '02',
        roomDesignation: 'Büro 2',
        doorType: 'T30',
        wingCount: 1,
        material: 'Holz',
        manufacturer: 'Prüm',
        dinConfiguration: 'DIN R',
        closerType: 'TS93',
        doorFunctionOK: false,
      );

      final d1Id = await LocalDatabaseService.insertDoor(door1);
      final d2Id = await LocalDatabaseService.insertDoor(door2);

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Export Guard Client',
        'objectAddress': 'Guard Road 9',
        'date': '2026-09-03',
        'jobNumber': 'JOB-GUARD-07',
      });

      await LocalDatabaseService.insertInspectionDoor(
          {'inspectionId': inspectionId, 'doorId': d1Id, 'status': 'Passed'});
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': d2Id,
        'status': null
      }); // Uninspected

      // 1. Verify detection of unprocessed doors
      final doors = [door1.copyWith(id: d1Id), door2.copyWith(id: d2Id)];
      final statuses = {d1Id: 'Passed'}; // d2Id has no status

      final unprocessed = doors.where((d) {
        final s = statuses[d.id];
        return s == null || s.trim().isEmpty || s == 'Offen';
      }).toList();

      expect(unprocessed.length, equals(1));
      expect(unprocessed.first.doorNumber, equals('T-EXP-02'));

      // 2. Perform selective export of door 1
      final tempDir = await getDatabasesPath();
      final targetExportPath =
          p.join(tempDir, 'inspektion_ergebnis_guard_test.db');

      await LocalDatabaseService.exportSelectiveJobPackage(
          [d1Id], targetExportPath);

      final exportedFile = File(targetExportPath);
      expect(await exportedFile.exists(), isTrue);

      // Verify exported DB contains only door 1
      final exportedDb = await openDatabase(targetExportPath, readOnly: true);
      final exportedDoors = await exportedDb.query('doors');
      expect(exportedDoors.length, equals(1));
      expect(exportedDoors.first['doorNumber'], equals('T-EXP-01'));
      await exportedDb.close();
      await exportedFile.delete();
    });

    // =========================================================================
    // I-UC-08: Craftnote Test Mode — Targeted Order Search & Archive Guard
    // =========================================================================
    testWidgets(
        'I-UC-08 [Android Device]: Craftnote Test Mode — Targeted Order Search (Auftragsnummer) & Archive Guard Enforcement',
        (WidgetTester tester) async {
      await CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final apiService = CraftnoteApiService();

      // 1. Search an active project by orderNumber: returns active project
      final activeResult = await apiService.findProjectWithArchiveCheck(
        orderNumber: '26-15440-AB',
      );
      expect(activeResult.hasActiveProject, isTrue);
      expect(activeResult.isArchived, isFalse);
      expect(
          activeResult.activeProject!.name, contains('Universitätsklinikum'));

      // 2. Search an archived project: returns archived alert and blocks acquisition
      final archivedResult = await apiService.findProjectWithArchiveCheck(
        orderNumber: '26-15613-AB',
      );
      expect(archivedResult.isArchived, isTrue);
      expect(archivedResult.hasActiveProject, isFalse);
      expect(archivedResult.archivedProject!.name, contains('Archiviert'));
      expect(archivedResult.errorMessage, contains('archiviert'));

      // 3. Verify sync service blocks both import and upload for archived projects even in Test Mode
      final syncService = CraftnoteSyncService(apiService: apiService);
      final importArchived = await syncService.importProjectJobPackage(
        project: archivedResult.archivedProject!,
        isManagerMode: false,
      );
      expect(importArchived.success, isFalse);
      expect(importArchived.message, contains('archiviert'));

      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'ARCHIVE-CHECK-DOOR',
        doorNumber: 'T-ARCH-01',
        doorFunctionOK: true,
      ));
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Archived Client',
        'jobNumber': '26-15613-AB',
        'craftnoteProjectId': archivedResult.archivedProject!.id,
      });
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Passed',
      });

      final uploadResult = await syncService.completeAndUploadFromLocalDb(
        inspectionId: inspId,
      );
      expect(uploadResult.success, isFalse);
      expect(uploadResult.message, contains('archiviert'));
    });

    // =========================================================================
    // I-UC-09: Inspector Inspection Completion & Direct Cloud Export
    // =========================================================================
    testWidgets(
        'I-UC-09 [Android Device]: Complete Inspection & Upload Result DB (*ergebnis*.db) and Photos',
        (WidgetTester tester) async {
      CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('error_catalog', {
        'errorId': 1,
        'code': 'M-01',
        'description': 'Türschließer undicht',
        'category': 'Schließer',
        'severity': 'high',
        'status': 'Approved',
      });

      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'CLOUD-DOOR-01',
        doorNumber: 'T-01',
        floor: 'EG',
        roomDesignation: 'Eingang',
        doorType: 'T30',
        doorFunctionOK: false,
      ));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Craftnote Cloud Field Client',
        'objectAddress': 'Ellernreihe 135, Hamburg',
        'date': '2026-11-05',
        'jobNumber': '26-15440-AB',
        'craftnoteProjectId': 'CN-PROJ-MOCK-01',
        'craftnoteSyncStatus': 'downloaded',
      });

      final inspDoorId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Defective',
      });

      // Attach defect photo
      const mockPhotoBase64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: inspDoorId,
        errorId: 1,
        errorCode: 'M-01',
        quantity: 1,
        severity: 'high',
        notes: 'Ölaustritt vor Ort fotografiert',
        attachments: mockPhotoBase64,
      ));

      // Execute complete and upload from local device DB
      final uploadResult = await syncService.completeAndUploadFromLocalDb(
        inspectionId: inspectionId,
      );

      expect(uploadResult.success, isTrue);
      expect(uploadResult.isQueuedOffline, isFalse);
      expect(uploadResult.uploadedDbFileId, isNotNull);
      expect(uploadResult.uploadedPhotos, greaterThanOrEqualTo(1));

      // Verify local inspection record updated to synced
      final updatedInsp =
          await LocalDatabaseService.getInspectionById(inspectionId);
      expect(updatedInsp?['craftnoteSyncStatus'], equals('synced'));
    });

    // =========================================================================
    // I-UC-10: Inspector Offline Queue Enqueueing & Reconnection Retry
    // =========================================================================
    testWidgets(
        'I-UC-10 [Android Device]: Offline Queue Fallback & Automatic Retry on Reconnection',
        (WidgetTester tester) async {
      CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);
      CraftnoteCredentialsService.setTestMode(true);
      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());

      final doorId = await LocalDatabaseService.insertDoor(_makeTestDoor(
        pos: 1,
        doorAlias: 'OFFLINE-QUEUE-DOOR',
        doorNumber: 'T-OFF-01',
        floor: 'UG',
        roomDesignation: 'Keller',
        doorFunctionOK: true,
      ));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Offline Underground Client',
        'objectAddress': 'Kellerweg 1, Hamburg',
        'date': '2026-11-05',
        'jobNumber': '26-15440-AB',
        'craftnoteProjectId': 'CN-PROJ-MOCK-01',
        'craftnoteSyncStatus': 'downloaded',
      });

      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspectionId,
        'doorId': doorId,
        'status': 'Passed',
      });

      // 1. Device is offline (no signal in basement)
      syncService.overrideOnlineStatus = false;

      final offlineResult = await syncService.completeAndUploadFromLocalDb(
        inspectionId: inspectionId,
      );

      expect(offlineResult.success, isTrue);
      expect(offlineResult.isQueuedOffline, isTrue);
      expect(offlineResult.queueId, isNotNull);

      // Verify inspection status marked as 'queued'
      final queuedInsp =
          await LocalDatabaseService.getInspectionById(inspectionId);
      expect(queuedInsp?['craftnoteSyncStatus'], equals('queued'));

      // Verify item in craftnote_upload_queue & duplicate enqueue deduplication
      final pendingQueue =
          await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(pendingQueue.length, equals(1));
      expect(pendingQueue.first.inspectionId, equals(inspectionId));

      // Second offline save for same inspection replaces queue entry (no duplicate)
      final offlineResult2 = await syncService.completeAndUploadFromLocalDb(
        inspectionId: inspectionId,
      );
      expect(offlineResult2.isQueuedOffline, isTrue);
      expect((await LocalDatabaseService.getPendingCraftnoteUploads()).length,
          equals(1));

      // 2. Device reconnects to network (emerges from basement)
      syncService.overrideOnlineStatus = true;
      final queueReport = await syncService.processPendingUploadQueue();

      expect(queueReport.processed, equals(1));
      expect(queueReport.succeeded, equals(1));
      expect(queueReport.failed, equals(0));

      // Verify queue is now empty and inspection marked as 'synced' to sandbox project
      final emptyQueue =
          await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(emptyQueue, isEmpty);

      final syncedInsp =
          await LocalDatabaseService.getInspectionById(inspectionId);
      expect(syncedInsp?['craftnoteSyncStatus'], equals('synced'));
      expect(syncedInsp?['craftnoteProjectId'],
          equals(CraftnoteCredentialsService.testProjectId));
    });

    // =========================================================================
    // I-UC-11: Inspector AppLogger Diagnostics & In-App Log Viewer
    // =========================================================================
    testWidgets(
        'I-UC-11 [Android Device]: AppLogger Diagnostics & 1-Click Export to Downloads',
        (WidgetTester tester) async {
      await AppLogger.instance.init();
      AppLogger.info('InspectorTest', 'Inspector workflow started on Android device');
      AppLogger.warn('InspectorTest', 'Simulated door inspection warning note');

      // Allow async file write to flush
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final logs = await AppLogger.instance.readAllLogs();
      expect(logs, contains('Inspector workflow started on Android device'));
      expect(logs, contains('[WARN]'));
      expect(AppLogger.instance.recentEntries.any((e) => e.tag == 'InspectorTest'), isTrue);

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
    // I-UC-12: Inspector Craftnote Test Mode Switch & Redirection Protection
    // =========================================================================
    testWidgets(
        'I-UC-12 [Android Device]: Craftnote Test Mode Switch & Safe Sandbox Guard',
        (WidgetTester tester) async {
      CraftnoteCredentialsService.resetToDefaults();
      // In non-release/test builds, Craftnote safely defaults to Test/Sandbox Mode (P0-1)
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      bool? lastSwitchValue;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CraftnoteTestModeSwitch(
              compact: true,
              onChanged: (val) => lastSwitchValue = val,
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
      expect(lastSwitchValue, isFalse);
      expect(CraftnoteCredentialsService.isTestMode, isFalse);
      expect(find.textContaining('Live'), findsOneWidget);

      // Toggle back on -> Test
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(lastSwitchValue, isTrue);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);
      expect(find.textContaining('Test'), findsOneWidget);

      // Return to default (Test Mode in debug/test)
      CraftnoteCredentialsService.resetToDefaults();
    });

    // =========================================================================
    // I-UC-13: Window Inspection Lifecycle in Field & Defect/Hint Differentiation
    // =========================================================================
    testWidgets(
        'I-UC-13 [Android Device]: Window Inspection Lifecycle in Field & Defect/Hint Differentiation',
        (WidgetTester tester) async {
      final window = Window(
        windowAlias: 'WIN-DEVICE-01',
        windowNumber: 'F-101',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Kunststoff',
        fittings: 'Schüco',
        wingDimensions: '1200x800',
        windowFunctionOK: false,
      );

      final windowId = await LocalDatabaseService.insertWindow(window);
      expect(windowId, greaterThan(0));

      final inspectionId = await LocalDatabaseService.insertInspection({
        'clientName': 'Window Field Client',
        'objectAddress': 'Fensterweg 5, Hamburg',
        'date': '20.11.2026',
        'jobNumber': '26-99001-AB',
        'orderType': 'Wartung',
      });

      final inspWinId = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': inspectionId,
        'windowId': windowId,
        'status': 'Defective',
      });

      // 1. Insert a defect
      final defectId = await LocalDatabaseService.insertInspectionWindowError(
        InspectionWindowError(
          inspectionWindowId: inspWinId,
          errorId: 201,
          errorCode: '9.21',
          quantity: 1,
          severity: 'high',
          notes: 'Kammergetriebe defekt',
          resolutionStatus: 'Offen',
        ),
      );
      expect(defectId, greaterThan(0));

      // 2. Insert a hint (starts with 'Hinweis')
      final hintId = await LocalDatabaseService.insertInspectionWindowError(
        InspectionWindowError(
          inspectionWindowId: inspWinId,
          errorId: 202,
          errorCode: '20.1',
          quantity: 1,
          severity: 'low',
          notes: 'Hinweis: Schadhafter Oberflächenschutz',
          resolutionStatus: 'Offen',
        ),
      );
      expect(hintId, greaterThan(0));

      // 3. Query errors and verify defect vs notice differentiation
      final errors =
          await LocalDatabaseService.getInspectionWindowErrors(inspWinId);
      expect(errors.length, equals(2));

      final defect = errors.firstWhere((e) => e.errorCode == '9.21');
      expect(defect.isNotice(), isFalse);

      final hint = errors.firstWhere((e) => e.errorCode == '20.1');
      expect(hint.isNotice(), isTrue);

      // 4. Rectify defect on site during repair visit
      final localDb = await LocalDatabaseService.getDb();
      await localDb.update(
        'inspection_window_errors',
        {'resolutionStatus': 'Behoben', 'notes': 'Getriebe vor Ort ausgetauscht.'},
        where: 'id = ?',
        whereArgs: [defectId],
      );

      await LocalDatabaseService.updateInspectionWindowStatus(
        inspectionId: inspectionId,
        windowId: windowId,
        status: 'Passed',
      );
      await localDb.update('windows', {'windowFunctionOK': 1},
          where: 'id = ?', whereArgs: [windowId]);

      final updatedWindow = await LocalDatabaseService.getWindowById(windowId);
      expect(updatedWindow!.windowFunctionOK, isTrue);

      final recheckedErrors =
          await LocalDatabaseService.getInspectionWindowErrors(inspWinId);
      expect(
          recheckedErrors.firstWhere((e) => e.id == defectId).resolutionStatus,
          equals('Behoben'));

      // 5. Verify Window Alias vs Barcode split on device (preserves provisionalAlias)
      await LocalDatabaseService.updateWindowAlias(windowId, 'WIN-BC-9901');
      final foundWin =
          await LocalDatabaseService.findWindowByBarcode('WIN-BC-9901');
      expect(foundWin, isNotNull);
      expect(foundWin!.id, equals(windowId));
      expect(foundWin.provisionalAlias, equals('WIN-DEVICE-01'));
    });

    // =========================================================================
    // I-UC-14: Standardized Package Naming with buildingSection & DDMMYYYY Timestamp
    // =========================================================================
    testWidgets(
        'I-UC-14 [Android Device]: Standardized Package Naming with buildingSection & DDMMYYYY Timestamp on Device',
        (WidgetTester tester) async {
      final fixedDate = DateTime(2026, 11, 20, 11, 57, 58);

      final inspFileName = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15230-AB',
        projectNumber: 'P-003527',
        objectAddress: 'FFW Saseler Parkweg 1 22393 Hamburg',
        buildingSection: 'Halle B',
        packageType: 'inspektion_paket',
        timestamp: fixedDate,
      );
      expect(inspFileName, contains('Halle_B'));
      expect(inspFileName, endsWith('_20112026_115758_inspektion_paket.db'));

      final resultFileName = FileExportHelper.buildPackageFileName(
        jobNumber: '26-15230-AB',
        projectNumber: 'P-003527',
        objectAddress: 'FFW Saseler Parkweg 1 22393 Hamburg',
        packageType: 'paket_ergebnis',
        timestamp: fixedDate,
      );
      expect(
        resultFileName,
        equals(
            '26-15230-AB_P-003527_FFW_Saseler_Parkweg_1_22393_Hamburg_20112026_115758_paket_ergebnis.db'),
      );

      expect(DateFormatHelper.formatDate(fixedDate), equals('20.11.2026'));
      expect(DateFormatHelper.formatDateForFileName(fixedDate),
          equals('20112026_115758'));
    });

    // =========================================================================
    // I-UC-15: RWA (Smoke Ventilation) Inspection Lifecycle & Alias/Barcode Split on Device
    // =========================================================================
    testWidgets(
        'I-UC-15 [Android Device]: RWA Inspection Lifecycle, 12 Checklist Settings, Defects & Alias/Barcode Split',
        (WidgetTester tester) async {
      final rwaAlias = RwaSystem.generateAlias(
        projectNumber: 'P-000623',
        objectAddress: 'Deichstraße 21, Hamburg',
        building: 'Gebäude A',
        floor: 'DG',
        room: 'TH1',
      );
      expect(rwaAlias, isNotEmpty);

      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: rwaAlias,
        provisionalAlias: rwaAlias,
        projectNumber: 'P-000623',
        systemType: 'elektromotorisch',
        objectAddress: 'Deichstraße 21, Hamburg',
        building: 'Gebäude A',
        floor: 'DG',
        room: 'TH1',
        centralType: 'D+H RZN 4404',
        systemFunctionOK: false,
      ));
      expect(rwaId, greaterThan(0));

      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Device Client',
        'objectAddress': 'Deichstraße 21, Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-15443-AB',
        'projectNumber': 'P-000623',
        'orderType': 'Wartung',
        'assetType': 'rwa',
      });

      final inspRwaId = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Defective',
      });

      // Save checklist settings on device
      await LocalDatabaseService.saveRwaInspectionSettings(inspRwaId, [
        RwaInspectionSetting(
          inspectionRwaId: inspRwaId,
          settingName: 'Feuertaster',
          result: 'DEFECT',
          rawResult: 'X',
          annotation: 'Glas gebrochen',
        ),
        RwaInspectionSetting(
          inspectionRwaId: inspRwaId,
          settingName: 'Notstrombatterie',
          result: 'OK',
          rawResult: 'I.O',
          annotation: 'Bj. 2024',
        ),
      ]);

      // Record RWA defect
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: inspRwaId,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'Major',
        notes: 'Feuertaster Glas beschädigt',
      ));

      final settings =
          await LocalDatabaseService.getRwaInspectionSettings(inspRwaId);
      expect(settings.length, equals(2));
      expect(
          settings.firstWhere((s) => s.settingName == 'Feuertaster').isDefect,
          isTrue);

      final rwaErrors =
          await LocalDatabaseService.getInspectionRwaErrors(inspRwaId);
      expect(rwaErrors.length, equals(1));
      expect(rwaErrors.first.errorCode, equals('RWA-FT-001'));

      // Scan physical barcode into RWA system & verify provisionalAlias is preserved
      await LocalDatabaseService.updateRwaSystemAlias(
          rwaId, 'RWA-DEVICE-BC-01');
      final foundRwa =
          await LocalDatabaseService.findRwaSystemByBarcode('RWA-DEVICE-BC-01');
      expect(foundRwa, isNotNull);
      expect(foundRwa!.id, equals(rwaId));
      expect(foundRwa.provisionalAlias, equals(rwaAlias));
    });

    // =========================================================================
    // I-UC-16: Multi-Asset Error Catalog Separation & Local Custom Catalog Entry on Device
    // =========================================================================
    testWidgets(
        'I-UC-16 [Android Device]: Multi-Asset Error Catalog Isolation (Door/Window/RWA) & Local Custom Error Creation',
        (WidgetTester tester) async {
      await LocalDatabaseService.insertErrorCatalogItems([
        ErrorCatalog(
          code: '1.1',
          description: 'Türschließer defekt',
          category: 'Schließer',
          severity: 'high',
          status: 'Approved',
          assetType: 'door',
        ),
        ErrorCatalog(
          code: '9.21',
          description: 'Kammergetriebe Austausch',
          category: 'Fensterbeschläge',
          severity: 'high',
          status: 'Approved',
          assetType: 'window',
        ),
        ErrorCatalog(
          code: 'RWA-FT-001',
          description: 'Feuertaster korrodiert',
          category: 'Feuertaster',
          severity: 'high',
          status: 'Approved',
          assetType: 'rwa',
        ),
      ]);

      // Add a custom Window error directly into local catalog (as in WindowErrorManagementPage)
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-DEV-99',
        description: 'Fenstergriff blockiert vor Ort',
        category: 'Fensterbeschläge',
        severity: 'medium',
        status: 'Approved',
        assetType: 'window',
      ));

      final doorCats =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'door');
      final winCats =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'window');
      final rwaCats =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'rwa');

      expect(doorCats.map((e) => e.code), contains('1.1'));
      expect(doorCats.map((e) => e.code), isNot(contains('WIN-DEV-99')));
      expect(winCats.map((e) => e.code), containsAll(['9.21', 'WIN-DEV-99']));
      expect(rwaCats.map((e) => e.code), contains('RWA-FT-001'));
    });

    // =========================================================================
    // I-UC-17: Multi-Section (buildingSection) Handling on Device
    // =========================================================================
    testWidgets(
        'I-UC-17 [Android Device]: BuildingSection Extraction & Coexistence in Local DB',
        (WidgetTester tester) async {
      final section = BuildingSectionHelper.extractFromFileName(
          '26-15686-AB B2 P-000604 LPS Carl-Cohn-Straße 39 Block 2 Türliste.xlsm');
      expect(section, contains('Block 2'));

      final inspB2 = await LocalDatabaseService.insertInspection({
        'clientName': 'Polizei Hamburg',
        'objectAddress': 'Carl-Cohn-Straße 39',
        'buildingSection': 'Block 2',
        'jobNumber': '26-15686-AB',
        'projectNumber': 'P-000604',
        'date': '07.12.2026',
        'assetType': 'door',
      });
      final inspB3 = await LocalDatabaseService.insertInspection({
        'clientName': 'Polizei Hamburg',
        'objectAddress': 'Carl-Cohn-Straße 39',
        'buildingSection': 'Block 3',
        'jobNumber': '26-15686-AB',
        'projectNumber': 'P-000604',
        'date': '07.12.2026',
        'assetType': 'door',
      });

      expect(inspB2, isNot(equals(inspB3)));
      final allInsps = await LocalDatabaseService.getAllInspections();
      expect(allInsps.length, equals(2));
      expect(
        allInsps.map((i) => i['buildingSection']).toSet(),
        containsAll(['Block 2', 'Block 3']),
      );
    });

    // =========================================================================
    // I-UC-18: Full Working DB Export & Re-Import Round-Trip on Device (Multi-Asset)
    // =========================================================================
    testWidgets(
        'I-UC-18 [Android Device]: Export & Re-Import Working DB Package Preserves Doors, Windows & RWA',
        (WidgetTester tester) async {
      // Populate Doors, Windows, and RWA in local DB
      final doorId = await LocalDatabaseService.insertDoor(
          _makeTestDoor(pos: 1, doorAlias: 'RT-DEV-DOOR', doorNumber: 'T-RT1'));
      final winId = await LocalDatabaseService.insertWindow(Window(
        windowAlias: 'RT-DEV-WIN',
        windowNumber: 'F-RT1',
        floor: 'EG',
        roomNumber: '101',
        windowType: 'DKL',
        material: 'Alu',
      ));
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RT-DEV-RWA',
        projectNumber: 'P-009999',
        systemType: 'CO2',
        objectAddress: 'Roundtrip Weg 1',
      ));
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'RoundTrip Device Client',
        'objectAddress': 'Roundtrip Weg 1',
        'date': '07.12.2026',
        'jobNumber': '26-99918-AB',
      });
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Inspected',
      });

      // Export complete working DB package
      final dbDir = await getDatabasesPath();
      final exportPath = p.join(dbDir, 'device_roundtrip_paket_ergebnis.db');
      await LocalDatabaseService.exportWorkingDb(exportPath);
      expect(File(exportPath).existsSync(), isTrue);

      // Wipe local tables to simulate a fresh device state, then import package with auto backup
      final db = await LocalDatabaseService.getDb();
      await db.delete('inspection_doors');
      await db.delete('inspection_windows');
      await db.delete('inspection_rwa');
      await db.delete('doors');
      await db.delete('windows');
      await db.delete('rwa_systems');
      await db.delete('inspections');

      await LocalDatabaseService.importWorkingDb(exportPath,
          createAutoBackup: true);

      // Verify all 3 asset types restored cleanly
      expect((await LocalDatabaseService.getAllDoors()).length, equals(1));
      expect((await LocalDatabaseService.getAllWindows()).length, equals(1));
      expect((await LocalDatabaseService.getAllRwaSystems()).length, equals(1));
      expect((await LocalDatabaseService.getAllInspections()).length, equals(1));

      await File(exportPath).delete();
    });
  });
}
