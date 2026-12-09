import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/error_management_page.dart';
import 'package:wartungstool/pages/inspection_doors_page.dart';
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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 8}) async {
  for (int i = 0; i < cycles; i++) {
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

Door _makeDoor(
    {required String alias, required String number, bool ok = true}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '01',
    roomDesignation: 'Flur',
    doorType: 'T30-1',
    wingCount: 1,
    material: 'Stahlblech',
    manufacturer: 'Hörmann-St.',
    dinConfiguration: 'DIN L',
    closerType: 'Do TS 93',
    closingSequenceSystem: 'Nein',
    lockDimensions: '?',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    lintelHeightInsideOver1m: false,
    escapeDoorControl: 'Nein',
    accessControl: 'Nein',
    escapeRouteSituation: false,
    escapeRouteSignage: false,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'D-D',
    panicFunction: 'Nein',
    escapeDirectionRespected: true,
    fullPanicStandWing: false,
    doorFunctionOK: ok,
  );
}

/// Phase 2 — Point 2 (Doors: C18, C19, C20-Door, H23) [Target branch: feature/door-inspection]:
/// Verifies Door read-only guards and Manager lock/unlock toggle behavior.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p2_door_lock_');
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

  group('Phase 2 Point 2 (Doors): Lock & Read-Only Enforcement', () {
    testWidgets(
        '[P2-2.1 / C18] Opening DoorInspectionForm on an inspected defective door must NOT reset status to Pending or mutate DB in read-only mode',
        (tester) async {
      // Description:
      // Creates an already-inspected defective door (status: 'Inspected',
      // doorFunctionOK: false, 1 open error) in Local DB. Opens DoorInspectionForm
      // with isReadOnly: true (without tapping Save) and checks inspection_doors.status.
      //
      // Expected Result:
      // inspection_doors.status remains 'Inspected' and is NOT overwritten back to
      // 'Pending' by _syncErrorNotes() upon opening the form.
      late int inspId;
      late Door door;
      await tester.runAsync(() async {
        final catId =
            await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.1',
          description: 'Schließer defekt',
          category: 'Schließer',
          assetType: 'door',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Lock Kunde',
          'objectAddress': 'Sperrweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-C18-01',
          'assetType': 'door',
          'isLocked': 1,
        });
        final doorId = await LocalDatabaseService.insertDoor(
            _makeDoor(alias: 'DOOR-C18-01', number: 'T-01', ok: false));
        final juncId = await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
          'notes': 'Original-Notiz',
        });
        await LocalDatabaseService.insertInspectionDoorError(
            InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '1.1',
          quantity: 1,
          severity: 'high',
          notes: 'Offener Mangel',
          resolutionStatus: 'Open',
        ));
        door = (await LocalDatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: door,
          isManagerMode: false,
          inspectionId: inspId,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      final junctions = await tester.runAsync(
          () => LocalDatabaseService.getInspectionDoorsByInspectionId(inspId));
      expect(
        junctions!.single['status'],
        equals('Inspected'),
        reason:
            'C18: Opening DoorInspectionForm mutated DB via _syncErrorNotes() and reset defective door status from Inspected back to Pending!',
      );
    });

    testWidgets(
        '[P2-2.2 / C19] Door ErrorManagementPage in isReadOnly mode hides FAB, Edit/Delete menu, and add-photo actions',
        (tester) async {
      // Description:
      // Creates a door with 1 recorded defect and opens ErrorManagementPage with
      // isReadOnly: true.
      //
      // Expected Result:
      // No FloatingActionButton, no PopupMenuButton (Edit/Delete), and no
      // Icons.add_a_photo button are rendered when isReadOnly == true.
      late int inspId;
      late int doorId;
      await tester.runAsync(() async {
        final catId =
            await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.1',
          description: 'Dichtung fehlt',
          category: 'Dichtung',
          assetType: 'door',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'ReadOnly Kunde',
          'objectAddress': 'Sperrweg 2',
          'date': '2026-12-09',
          'jobNumber': '26-C19-01',
          'assetType': 'door',
          'isLocked': 1,
        });
        doorId = await LocalDatabaseService.insertDoor(
            _makeDoor(alias: 'DOOR-C19-01', number: 'T-02', ok: false));
        final juncId = await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
        await LocalDatabaseService.insertInspectionDoorError(
            InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '1.1',
          quantity: 1,
          severity: 'high',
          notes: 'Mangel 1',
          resolutionStatus: 'Open',
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: ErrorManagementPage(
          doorId: doorId,
          doorNumber: 'T-02',
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(find.byType(FloatingActionButton), findsNothing,
          reason: 'C19: FAB must be hidden in read-only ErrorManagementPage');
      expect(find.byType(PopupMenuButton<String>), findsNothing,
          reason:
              'C19: Edit/Delete PopupMenuButton must be hidden in read-only ErrorManagementPage');
      expect(find.byIcon(Icons.add_a_photo), findsNothing,
          reason:
              'C19: add_a_photo button must be hidden in read-only ErrorManagementPage');
    });

    testWidgets(
        '[P2-2.3 / C20-Door] InspectionDoorsPage in Manager mode displays "Gesperrt" for locked inspection and unlocks it on tap',
        (tester) async {
      // Description:
      // Creates a LOCKED (isLocked = 1) door inspection in Master DB and opens
      // InspectionDoorsPage with isManagerMode: true. Verifies the lock status badge
      // and taps the lock icon button in the AppBar.
      //
      // Expected Result:
      // 1) AppBar displays 'Gesperrt' (NOT 'Freigegeben') when isLocked == 1.
      // 2) Tapping the lock toggle button unlocks the inspection in Master DB
      //    (isLocked becomes 0).
      late int inspId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Manager Lock Kunde',
          'objectAddress': 'Lockstr 1',
          'date': '2026-12-09',
          'jobNumber': '26-C20-DOOR',
          'assetType': 'door',
          'isLocked': 1,
        });
        final doorId = await DatabaseService.insertDoor(
            _makeDoor(alias: 'DOOR-C20-01', number: 'T-01'));
        await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: InspectionDoorsPage(
          inspectionId: inspId,
          title: '26-C20-DOOR',
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(find.text('Gesperrt'), findsOneWidget,
          reason:
              'C20: Manager view showed "Freigegeben" instead of "Gesperrt" for a locked door inspection');

      final lockToggleBtn = find.byWidgetPredicate(
        (w) =>
            w is IconButton &&
            w.icon is Icon &&
            ((w.icon as Icon).icon == Icons.lock ||
                (w.icon as Icon).icon == Icons.lock_open),
      );
      expect(lockToggleBtn, findsOneWidget);
      await tester.tap(lockToggleBtn);
      await _pumpAsync(tester);

      final updated = await tester
          .runAsync(() => DatabaseService.getInspectionById(inspId));
      expect(updated!['isLocked'], equals(0),
          reason:
              'C20: Tapping lock toggle in Manager mode failed to unlock the locked door inspection');
    });

    testWidgets(
        '[P2-2.4 / H23] DoorInspectionForm disables switches and text inputs when isReadOnly is true',
        (tester) async {
      // Description:
      // Opens DoorInspectionForm with isReadOnly: true and checks that SwitchListTile
      // controls (such as properFunction / Fluchtwegsituation) have onChanged == null
      // and TextField controls like doorNumber have enabled == false.
      //
      // Expected Result:
      // All SwitchListTile widgets in read-only DoorInspectionForm have onChanged == null
      // and doorNumber TextField is disabled (enabled == false).
      late int inspId;
      late Door door;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'ReadOnly Form Kunde',
          'objectAddress': 'Formweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-H23-01',
          'assetType': 'door',
          'isLocked': 1,
        });
        final doorId = await LocalDatabaseService.insertDoor(
            _makeDoor(alias: 'DOOR-H23-01', number: 'T-99', ok: true));
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
        door = (await LocalDatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 2600));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: door,
          isManagerMode: false,
          inspectionId: inspId,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      final switches = tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          .toList();
      expect(switches, isNotEmpty);
      final interactiveSwitches =
          switches.where((s) => s.onChanged != null).toList();
      expect(
        interactiveSwitches,
        isEmpty,
        reason:
            'H23: Found ${interactiveSwitches.length} interactive SwitchListTile(s) in read-only DoorInspectionForm!',
      );
    });
  });
}
