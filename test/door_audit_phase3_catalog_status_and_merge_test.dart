import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/error_conflict_review_page.dart';
import 'package:wartungstool/pages/error_management_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/error_status_helper.dart';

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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 10}) async {
  for (int i = 0; i < cycles; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

Door _makeDoor(String alias, String number,
    {String? provisionalAlias, String notes = ''}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    provisionalAlias: provisionalAlias ?? alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '01',
    roomDesignation: 'Flur',
    doorType: 'T30-1',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: 'Hörmann',
    dinConfiguration: 'DIN L',
    closerType: 'Do TS 93',
    closingSequenceSystem: 'Nein',
    lockDimensions: 'PZ 72/65',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    lintelHeightInsideOver1m: false,
    escapeDoorControl: 'Nein',
    accessControl: 'Nein',
    escapeRouteSituation: false,
    escapeRouteSignage: false,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'Drücker',
    panicFunction: 'Nein',
    escapeDirectionRespected: true,
    fullPanicStandWing: false,
    doorFunctionOK: true,
    notes: notes,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('door_audit_p3_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    final mdb = await DatabaseService.getDb();
    await mdb.delete('error_catalog');
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Door Audit Phase 3 — Catalog Integrity, Unified Statuses & DB Merge',
      () {
    test(
        '[P3-3.2] insertErrorCatalog refuses to overwrite Approved catalog entry with Pending proposal',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.05',
        description: 'Offizieller Türschließer-Mangel',
        category: 'Türschließer',
        severity: 'high',
        normReference: 'DIN EN 1154',
        status: 'Approved',
        assetType: 'door',
      ));

      await expectLater(
        () => DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.05',
          description: 'Provisorischer Überschreib-Versuch',
          category: 'provisional',
          severity: 'low',
          status: 'Pending',
          assetType: 'door',
        )),
        throwsA(isA<StateError>()),
      );

      final cat = await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final official = cat.firstWhere((e) => e.code == '1.05');
      expect(official.status, equals('Approved'));
      expect(official.description, equals('Offizieller Türschließer-Mangel'));
      expect(official.normReference, equals('DIN EN 1154'));
    });

    testWidgets(
        '[P3-3.1] ErrorConflictReviewPage "Zuordnen" maps without overwriting official catalog entry',
        (tester) async {
      await tester.runAsync(() async {
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.05',
          description: 'Türschließer undicht (DIN EN 1154)',
          category: 'Türschließer',
          severity: 'high',
          normReference: 'DIN EN 1154',
          recommendation: 'Türschließer ersetzen',
          status: 'Approved',
          assetType: 'door',
        ));
      });

      final conflict = ImportConflict(
        code: 'RAW-1',
        description: 'Schließer ölt',
        incoming: ErrorCatalog(
          code: 'RAW-1',
          description: 'Schließer ölt',
          category: 'Altdaten',
          severity: 'low',
          status: 'Approved',
          assetType: 'door',
        ),
        reason: 'Nicht im Katalog',
      );

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: ErrorConflictReviewPage(conflicts: [conflict]),
      ));
      await _pumpAsync(tester);

      // Select "Zuordnen"
      await tester.tap(find.text('Zuordnen'));
      await tester.pumpAndSettle();

      // Open the mapping dropdown and pick '1.05'
      final dd = find.byType(DropdownButtonFormField<String>).last;
      await tester.tap(dd);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('1.05').last);
      await tester.pumpAndSettle();

      // Apply resolutions
      await tester.tap(find.textContaining('anwenden'));
      await _pumpAsync(tester);

      // Official catalog entry 1.05 MUST remain intact (not overwritten with 'Schließer ölt')!
      late List<ErrorCatalog> catAfter;
      await tester.runAsync(() async {
        catAfter = await DatabaseService.getAllErrorCatalog(assetType: 'door');
      });
      final official = catAfter.firstWhere((e) => e.code == '1.05');
      expect(
          official.description, equals('Türschließer undicht (DIN EN 1154)'));
      expect(official.normReference, equals('DIN EN 1154'));
      expect(official.recommendation, equals('Türschließer ersetzen'));
    });

    test(
        '[P3-3.3] createAuftragFromLatestInspection treats "behoben" as resolved and does not re-clone it',
        () async {
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Behoben Kunde',
        'objectAddress': 'Testweg 10',
        'date': '2026-01-10',
        'jobNumber': '26-BEH-01',
        'projectNumber': 'P-BEH',
        'assetType': 'door',
      });
      final doorId =
          await DatabaseService.insertDoor(_makeDoor('P-BEH-1-EG-01', '01'));
      final juncId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
        'notes': 'Wurde behoben',
      });
      final catId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Band lose',
        category: 'Band',
        status: 'Approved',
        assetType: 'door',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: juncId,
        errorId: catId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'medium',
        notes: 'Schrauben angezogen',
        resolutionStatus: 'behoben',
      ));

      final newInspId = await DatabaseService.createAuftragFromLatestInspection(
        clientName: 'Behoben Kunde',
        objectAddress: 'Testweg 10',
        jobNumber: '26-BEH-02',
        projectNumber: 'P-BEH',
        date: DateTime(2026, 6, 15),
        orderType: 'Wartung',
        assetType: 'door',
        cloneDoors: true,
        sourceInspectionId: inspId,
      );

      final newJuncs =
          await DatabaseService.getInspectionDoorsByInspectionId(newInspId);
      expect(newJuncs.length, equals(1));
      final clonedErrors = await DatabaseService.getErrorsForInspectionDoor(
          newJuncs.first['id'] as int);
      expect(
        clonedErrors,
        isEmpty,
        reason:
            'Defects resolved with German "behoben" must NOT be re-cloned as Open',
      );
    });

    test(
        '[P3-3.3b] ErrorStatusHelper.isNotice does not downgrade a real defect whose note starts with "Hinweis:"',
        () {
      expect(
        ErrorStatusHelper.isNotice(
          errorCode: '1.05',
          severity: 'high',
          category: 'Türschließer',
          description: 'Türschließer defekt',
          notes: 'Hinweis: Tür schließt gar nicht mehr!',
        ),
        isFalse,
      );
      expect(
        ErrorStatusHelper.isNotice(
          errorCode: '0.1',
          severity: 'hinweis',
          category: '0. Hinweise',
          description: 'Leichter Kratzer',
          notes: '',
        ),
        isTrue,
      );
    });

    testWidgets(
        '[P3-3.3c] ErrorManagementPage displays Pending catalog items in Manager mode and preserves German resolved status in Edit dialog',
        (tester) async {
      late int inspId;
      late int doorId;
      await tester.runAsync(() async {
        final pendingCatId =
            await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'REQ-999',
          description: 'Provisorischer Feldmangel',
          category: 'Sonstiges',
          severity: 'medium',
          status: 'Pending',
          assetType: 'door',
        ));
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Manager Err Kunde',
          'objectAddress': 'Err Str. 1',
          'date': '2026-06-01',
          'jobNumber': '26-ERR-01',
          'assetType': 'door',
        });
        doorId = await DatabaseService.insertDoor(_makeDoor('ERR-01', 'T1'));
        final juncId = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: pendingCatId,
          errorCode: 'REQ-999',
          quantity: 1,
          severity: 'medium',
          notes: 'Behoben am 10.06.',
          resolutionStatus: 'Gelöst',
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: ErrorManagementPage(
          doorId: doorId,
          doorNumber: 'T1',
          inspectionId: inspId,
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      // Pending catalog description MUST be visible (not 'Fehler nicht im Katalog gefunden')
      expect(find.text('Provisorischer Feldmangel'), findsOneWidget);
      expect(find.text('Fehler nicht im Katalog gefunden'), findsNothing);
      // Card icon must recognize German 'Gelöst' as resolved (check_circle, NOT error)
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.error), findsNothing);
    });

    test(
        '[P3-3.4] Current local packages are NOT flagged as Legacy, deleteDoor cascades, physical barcodes survive alias refresh, and normalized client audit matches',
        () async {
      // 1. Export current package and merge into Master DB -> must NOT produce LegacyMigrationAudit
      final localInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Musterstr. 1',
        'date': '2026-06-01',
        'jobNumber': '26-CUR-01',
        'projectNumber': 'P-500',
        'assetType': 'door',
      });
      final localDoorId = await LocalDatabaseService.insertDoor(
        _makeDoor('BARCODE-PHYSICAL-123', 'T1',
            provisionalAlias: 'P-500-1-EG-T1', notes: 'Dauernotiz'),
      );
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': localInspId,
        'doorId': localDoorId,
        'status': 'Inspected',
        'notes': '',
      });

      // Local getDoorsByInspectionId must preserve permanent doors.notes
      final loadedLocalDoors =
          await LocalDatabaseService.getDoorsByInspectionId(localInspId);
      expect(loadedLocalDoors.single.notes, equals('Dauernotiz'));

      // Local insertInspectionDoor must deduplicate on (inspectionId, doorId)
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': localInspId,
        'doorId': localDoorId,
        'status': 'Inspected',
        'notes': '',
      });
      final localJuncs =
          await LocalDatabaseService.getInspectionDoorsByInspectionId(
              localInspId);
      expect(localJuncs.length, equals(1));

      final pkgPath = p.join(tempDir.path, 'current_v23.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      final report = await DatabaseService.importAndMergePackage(pkgPath);
      expect(
        report.legacyAudits,
        isEmpty,
        reason:
            'Current-version working.db packages must NOT be falsely flagged as Legacy',
      );

      // 2. Normalized client name lookup in getClientAuditExportData ('Sprinkenhof' -> 'Sprinkenhof GmbH')
      final auditData =
          await DatabaseService.getClientAuditExportData('Sprinkenhof');
      expect((auditData['inspections'] as List).length, equals(1));

      // 3. Updating projectNumber must preserve scanned physical barcode (doorAlias)
      final masterInspId = report.importedInspectionIds.first;
      await DatabaseService.updateInspection({
        'inspectionId': masterInspId,
        'projectNumber': 'P-999',
      });
      final masterDoors =
          await DatabaseService.getDoorsByInspectionIds([masterInspId]);
      expect(masterDoors.single.doorAlias, equals('BARCODE-PHYSICAL-123'),
          reason:
              'Scanned physical barcode must NEVER be overwritten on projectNumber change');
      expect(masterDoors.single.provisionalAlias, contains('999'));

      // 4. applyDoorConflictResolutions with keepExisting must NOT overwrite Master notes
      final keepConflict = DoorConflict(
        fieldName: 'manufacturer',
        fieldLabel: 'Hersteller',
        existingValue: 'Hörmann',
        incomingValue: 'Schüco',
        type: DoorConflictType.technicalMismatch,
        ruleCode: 'T01',
        message: 'Hersteller abweichend',
        incomingDoor: masterDoors.single
            .copyWith(manufacturer: 'Schüco', notes: 'UNERWÜNSCHTE NOTIZ'),
        existingDoor: masterDoors.single,
        resolution: DoorResolutionAction.keepExisting,
      );
      await DatabaseService.applyDoorConflictResolutions([keepConflict]);
      final doorAfterKeep =
          await DatabaseService.getDoorById(masterDoors.single.id!);
      expect(doorAfterKeep?.notes, equals('Dauernotiz'));

      // 5. deleteDoor(id) must cascade to inspection_doors
      await DatabaseService.deleteDoor(masterDoors.single.id!);
      final juncsAfterDelete =
          await DatabaseService.getInspectionDoorsByInspectionId(masterInspId);
      expect(juncsAfterDelete, isEmpty);
    });
  });
}
