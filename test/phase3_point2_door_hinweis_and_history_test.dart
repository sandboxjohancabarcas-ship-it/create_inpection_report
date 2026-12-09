import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/door_history_page.dart';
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
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

Door _makeDoor(String alias, String number) {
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
    doorFunctionOK: true,
  );
}

/// Phase 3 — Point 2 (Doors: H25 & M1) [Target branch: feature/door-inspection]:
/// Verifies that informational 'Hinweis' entries do not force a functioning door
/// into defective state, and that DoorHistoryPage recognizes German resolved statuses.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p2_door_');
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

  group('Phase 3 Point 2 (Doors): Hinweis Handling (H25) & History Resolved Status (M1)', () {
    testWidgets(
        '[P3-2.3 / H25-Door] DoorInspectionForm does NOT force properFunction=false when door only has an informational Hinweis notice',
        (tester) async {
      // Description:
      // Creates a functioning door (doorFunctionOK: true) with 1 recorded
      // informational notice (category: 'Hinweis', severity: 'hinweis',
      // resolutionStatus: 'Open'). Opens DoorInspectionForm.
      //
      // Expected Result:
      // The "Tür inkl. Komponenten in ordentlicher Funktion" switch stays TRUE
      // (NOT forced to false by _syncErrorNotes counting notices as defects!).
      late int inspId;
      late Door door;
      await tester.runAsync(() async {
        final catId = await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '0.1',
          description: 'Hinweis: Türblatt leicht verkratzt',
          category: 'Hinweis',
          assetType: 'door',
          severity: 'hinweis',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Hinweis Kunde',
          'objectAddress': 'Hinweisweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-H25-D',
          'assetType': 'door',
          'isLocked': 0,
        });
        final doorId =
            await LocalDatabaseService.insertDoor(_makeDoor('DOOR-H25-01', 'T-01'));
        final juncId = await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
        await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '0.1',
          quantity: 1,
          severity: 'hinweis',
          notes: 'Hinweis: rein optisch',
          resolutionStatus: 'Open',
        ));
        door = (await LocalDatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 3200));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: door,
          isManagerMode: false,
          inspectionId: inspId,
          isReadOnly: false,
        ),
      ));
      await _pumpAsync(tester);

      final functionSwitchFinder = find.widgetWithText(
        SwitchListTile,
        'Tür inkl. Komponenten in ordentlicher Funktion',
      );
      expect(functionSwitchFinder, findsOneWidget);
      final switchWidget = tester.widget<SwitchListTile>(functionSwitchFinder);
      expect(
        switchWidget.value,
        isTrue,
        reason:
            'H25: DoorInspectionForm counted an informational Hinweis as an open defect and forced properFunction=false!',
      );
    });

    testWidgets(
        '[P3-2.4 / M1-DoorHistory] DoorHistoryPage renders German "gelöst" and "behoben" defects as resolved (check_circle, NOT warning)',
        (tester) async {
      // Description:
      // Creates a door with two defects whose resolutionStatus are 'gelöst'
      // and 'behoben' in Master DB, then opens DoorHistoryPage.
      //
      // Expected Result:
      // Both defects show Icons.check_circle (resolved) and zero Icons.warning.
      late int doorId;
      await tester.runAsync(() async {
        final catId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.1',
          description: 'Schließer einstellen',
          category: 'Schließer',
          assetType: 'door',
          status: 'Approved',
        ));
        final inspId = await DatabaseService.insertInspection({
          'clientName': 'Historie GmbH',
          'objectAddress': 'Aktenweg 2',
          'date': '2026-12-09',
          'jobNumber': '26-HIST-01',
          'assetType': 'door',
        });
        doorId = await DatabaseService.insertDoor(_makeDoor('DOOR-HIST-01', 'T-02'));
        final juncId = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
        });
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '1.1',
          quantity: 1,
          severity: 'high',
          notes: 'Geloest',
          resolutionStatus: 'gelöst',
        ));
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '1.1',
          quantity: 1,
          severity: 'medium',
          notes: 'Behoben',
          resolutionStatus: 'behoben',
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1800));
      await tester.pumpWidget(MaterialApp(
        home: DoorHistoryPage(
          doorId: doorId,
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.byIcon(Icons.warning),
        findsNothing,
        reason:
            'M1: DoorHistoryPage rendered German "gelöst"/"behoben" defects with red warning icon instead of resolved check_circle!',
      );
      expect(find.byIcon(Icons.check_circle), findsAtLeastNWidgets(2));
    });
  });
}
