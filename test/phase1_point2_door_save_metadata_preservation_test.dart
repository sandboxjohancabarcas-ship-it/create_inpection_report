import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_door_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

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

Door _buildValidDoor({int? id, required String alias, required String number}) {
  return Door(
    id: id,
    pos: 1,
    doorAlias: alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '101',
    roomDesignation: 'Flur',
    doorType: 'T30-1',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: 'Hörmann',
    dinConfiguration: 'DIN L',
    closerType: 'TS 93',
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
  );
}

Future<void> _waitForRealAsyncAndPump(WidgetTester tester,
    {int cycles = 8}) async {
  for (int i = 0; i < cycles; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 60)));
    await tester.pump();
  }
}

/// Phase 1 — Point 2 (C2):
/// Verifies that saving a door (or saving a new-door draft before managing errors)
/// in DoorInspectionForm does NOT wipe non-form inspection metadata via INSERT OR REPLACE.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase1_p2_door_save_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    DoorOptionsService.reset();
    await DoorOptionsService.ensureLoaded();
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    DoorOptionsService.reset();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 1 Point 2: Door Save Must Preserve Inspection Metadata (C2)', () {
    testWidgets(
        '[P1-2.1 / C2] Saving a door in Manager mode preserves craftnote bindings, buildingSection, and isLocked',
        (tester) async {
      // Description:
      // Creates a Master DB inspection that has Craftnote bindings
      // (craftnoteProjectId, craftnoteFileId, craftnoteSyncStatus, craftnoteLastSyncTime),
      // buildingSection ('Bauteil B'), isLocked (1), orderType ('Reparatur'), and
      // repairDate ('2026-12-20'). Opens DoorInspectionForm in Manager mode for an
      // existing functioning door and taps "Speichern".
      //
      // Expected Result:
      // After saving the door, the inspections row in Master DB still preserves all
      // non-form metadata: craftnoteProjectId, craftnoteFileId, craftnoteSyncStatus,
      // craftnoteLastSyncTime, buildingSection == 'Bauteil B', isLocked == 1,
      // orderType == 'Reparatur', and repairDate == '2026-12-20'.
      late int inspId;
      late Door savedDoor;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Test Kunde GmbH',
          'objectAddress': 'Teststraße 10',
          'date': '2026-12-08',
          'orderType': 'Reparatur',
          'repairDate': '2026-12-20',
          'contactPerson': 'Herr Test',
          'inspectorName': 'Prüfer A',
          'jobNumber': '26-90001-AB',
          'projectNumber': 'P-009001',
          'buildingSection': 'Bauteil B',
          'isLocked': 1,
          'craftnoteProjectId': 'cn-proj-uuid-manager-1',
          'craftnoteFileId': 'cn-file-uuid-manager-1',
          'craftnoteSyncStatus': 'synced',
          'craftnoteLastSyncTime': '2026-12-08T10:00:00.000',
          'assetType': 'door',
        });

        final doorId = await DatabaseService.insertDoor(
          _buildValidDoor(alias: 'P009001-BTB-1-EG-01', number: 'T-01'),
        );
        await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
          'notes': '',
        });
        savedDoor = (await DatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: savedDoor,
          isManagerMode: true,
          inspectionId: inspId,
        ),
      ));
      await _waitForRealAsyncAndPump(tester);

      final saveBtn = find.widgetWithText(ElevatedButton, 'Speichern');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await _waitForRealAsyncAndPump(tester);

      final updatedInsp =
          await tester.runAsync(() => DatabaseService.getInspectionById(inspId));
      expect(updatedInsp, isNotNull);
      expect(updatedInsp!['craftnoteProjectId'],
          equals('cn-proj-uuid-manager-1'),
          reason: 'C2: saveDoor wiped craftnoteProjectId via INSERT OR REPLACE');
      expect(updatedInsp['craftnoteFileId'], equals('cn-file-uuid-manager-1'),
          reason: 'C2: saveDoor wiped craftnoteFileId');
      expect(updatedInsp['craftnoteSyncStatus'], equals('synced'),
          reason: 'C2: saveDoor wiped craftnoteSyncStatus');
      expect(updatedInsp['craftnoteLastSyncTime'],
          equals('2026-12-08T10:00:00.000'),
          reason: 'C2: saveDoor wiped craftnoteLastSyncTime');
      expect(updatedInsp['buildingSection'], equals('Bauteil B'),
          reason: 'C2: saveDoor wiped buildingSection to empty string');
      expect(updatedInsp['isLocked'], equals(1),
          reason: 'C2: saveDoor silently unlocked isLocked=1 back to 0');
    });

    testWidgets(
        '[P1-2.2 / C2] Saving a door in Inspector mode preserves Local DB craftnote bindings and buildingSection',
        (tester) async {
      // Description:
      // Creates a Local DB inspection with Craftnote linkage (syncStatus 'downloaded')
      // and buildingSection ('Haus Nord'). Opens DoorInspectionForm in Inspector mode
      // for a functioning door and taps "Speichern".
      //
      // Expected Result:
      // The local inspections row keeps its craftnoteProjectId, craftnoteFileId,
      // craftnoteSyncStatus == 'downloaded', craftnoteLastSyncTime, and
      // buildingSection == 'Haus Nord'.
      late int inspId;
      late Door savedDoor;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Lokal Kunde GmbH',
          'objectAddress': 'Lokalweg 5',
          'date': '2026-12-08',
          'orderType': 'Wartung',
          'contactPerson': 'Frau Lokal',
          'inspectorName': 'Techniker 1',
          'jobNumber': '26-90002-AB',
          'projectNumber': 'P-009002',
          'buildingSection': 'Haus Nord',
          'isLocked': 0,
          'craftnoteProjectId': 'cn-proj-uuid-local-1',
          'craftnoteFileId': 'cn-file-uuid-local-1',
          'craftnoteSyncStatus': 'downloaded',
          'craftnoteLastSyncTime': '2026-12-08T11:30:00.000',
          'assetType': 'door',
        });

        final doorId = await LocalDatabaseService.insertDoor(
          _buildValidDoor(alias: 'P009002-HN-1-EG-01', number: 'T-01'),
        );
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
          'notes': '',
        });
        savedDoor = (await LocalDatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: savedDoor,
          isManagerMode: false,
          inspectionId: inspId,
        ),
      ));
      await _waitForRealAsyncAndPump(tester);

      final saveBtn = find.widgetWithText(ElevatedButton, 'Speichern');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await _waitForRealAsyncAndPump(tester);

      final updatedInsp = await tester
          .runAsync(() => LocalDatabaseService.getInspectionById(inspId));
      expect(updatedInsp, isNotNull);
      expect(updatedInsp!['craftnoteProjectId'], equals('cn-proj-uuid-local-1'),
          reason: 'C2: Inspector door save wiped craftnoteProjectId');
      expect(updatedInsp['craftnoteFileId'], equals('cn-file-uuid-local-1'),
          reason: 'C2: Inspector door save wiped craftnoteFileId');
      expect(updatedInsp['craftnoteSyncStatus'], equals('downloaded'),
          reason: 'C2: Inspector door save wiped craftnoteSyncStatus');
      expect(updatedInsp['buildingSection'], equals('Haus Nord'),
          reason: 'C2: Inspector door save wiped buildingSection');
    });

    testWidgets(
        '[P1-2.3 / C2] Clicking "Fehler verwalten" on a new door preserves orderType, repairDate, buildingSection, and craftnote bindings',
        (tester) async {
      // Description:
      // Creates a Master DB inspection with orderType = 'Reparatur',
      // repairDate = '2026-12-22', buildingSection = 'Haus Ost', isLocked = 1,
      // and Craftnote linkage. Opens DoorInspectionForm in create mode (door: null)
      // and taps "Fehler verwalten" to persist the draft door.
      //
      // Expected Result:
      // The draft save updates metadata safely (without INSERT OR REPLACE) so
      // orderType stays 'Reparatur', repairDate stays '2026-12-22',
      // buildingSection stays 'Haus Ost', isLocked stays 1, and Craftnote bindings
      // remain intact.
      late int inspId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Draft Test GmbH',
          'objectAddress': 'Draftweg 3',
          'date': '2026-12-08',
          'orderType': 'Reparatur',
          'repairDate': '2026-12-22',
          'contactPerson': 'Herr Draft',
          'inspectorName': 'Prüfer B',
          'jobNumber': '26-90003-AB',
          'projectNumber': 'P-009003',
          'buildingSection': 'Haus Ost',
          'isLocked': 1,
          'craftnoteProjectId': 'cn-proj-draft-1',
          'craftnoteFileId': 'cn-file-draft-1',
          'craftnoteSyncStatus': 'synced',
          'craftnoteLastSyncTime': '2026-12-08T12:00:00.000',
          'assetType': 'door',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: null,
          isManagerMode: true,
          inspectionId: inspId,
        ),
      ));
      await _waitForRealAsyncAndPump(tester);

      final errBtn = find.widgetWithText(ElevatedButton, 'Fehler verwalten');
      expect(errBtn, findsOneWidget);
      await tester.ensureVisible(errBtn);
      await tester.pump();
      await tester.tap(errBtn);
      await _waitForRealAsyncAndPump(tester);

      final updatedInsp =
          await tester.runAsync(() => DatabaseService.getInspectionById(inspId));
      expect(updatedInsp, isNotNull);
      expect(updatedInsp!['orderType'], equals('Reparatur'),
          reason: 'C2: Draft save reset orderType back to Wartung');
      expect(updatedInsp['repairDate'], equals('2026-12-22'),
          reason: 'C2: Draft save wiped repairDate');
      expect(updatedInsp['buildingSection'], equals('Haus Ost'),
          reason: 'C2: Draft save wiped buildingSection');
      expect(updatedInsp['isLocked'], equals(1),
          reason: 'C2: Draft save reset isLocked to 0');
      expect(updatedInsp['craftnoteProjectId'], equals('cn-proj-draft-1'),
          reason: 'C2: Draft save wiped craftnoteProjectId');
    });
  });
}
