import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/DoorListPage.dart';
import 'package:wartungstool/pages/inspection_doors_page.dart';
import 'package:wartungstool/pages/new_door_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/edit_inspection_dialog.dart';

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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 12}) async {
  for (int i = 0; i < cycles; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

Door _makeDoor(String alias, String number) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    provisionalAlias: alias,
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
    notes: 'Manuelle Notiz',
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
    tempDir = Directory.systemTemp.createTempSync('door_audit_p2_');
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

  group('Door Audit Phase 2 — UI Guardrails, Locks & Options Integrity', () {
    testWidgets(
        '[P2-2.1] Opening DoorInspectionForm on a Pending door does NOT auto-mark it Inspected',
        (tester) async {
      late int inspId;
      late Door insertedDoor;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Kunde A',
          'objectAddress': 'Str. 1',
          'date': '2026-06-01',
          'jobNumber': '26-OPEN-01',
          'assetType': 'door',
        });
        final doorId = await LocalDatabaseService.insertDoor(
            _makeDoor('000100-1-EG-01', '01'));
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Pending',
          'notes': '',
        });
        insertedDoor =
            (await LocalDatabaseService.getDoorsByInspectionId(inspId)).first;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: insertedDoor,
          inspectionId: inspId,
          isManagerMode: false,
        ),
      ));
      await _pumpAsync(tester);

      late Map<int, String> statuses;
      await tester.runAsync(() async {
        statuses = await LocalDatabaseService.getDoorInspectionStatuses(inspId);
      });
      expect(
        statuses[insertedDoor.id!],
        equals('Pending'),
        reason:
            'Merely opening a Pending door must NOT mark it Inspected in SQLite',
      );
    });

    testWidgets(
        '[P2-2.3] Opening DoorInspectionForm with inspectionId=null does NOT hijack latest unrelated inspection',
        (tester) async {
      late int unrelatedInspId;
      await tester.runAsync(() async {
        unrelatedInspId = await DatabaseService.insertInspection({
          'clientName': 'Unrelated Window Client',
          'objectAddress': 'Window Road 99',
          'date': '2026-06-01',
          'jobNumber': '26-WIN-99',
          'assetType': 'window',
          'orderType': 'Erledigt',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(const MaterialApp(
        home: DoorInspectionForm(
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.text('Unrelated Window Client'),
        findsNothing,
        reason:
            'Creating a door without inspectionId must not load/hijack an arbitrary latest inspection',
      );

      late Map<String, dynamic>? untouched;
      await tester.runAsync(() async {
        untouched = await DatabaseService.getInspectionById(unrelatedInspId);
      });
      expect(untouched?['clientName'], equals('Unrelated Window Client'));
      expect(untouched?['assetType'], equals('window'));
    });

    test(
        '[P2-2.6] DoorOptionsService.addOption does not create duplicate closerType Map entries',
        () {
      DoorOptionsService.reset();
      DoorOptionsService.addOption('closerType', 'Do TS 93');
      final mapOpts = DoorOptionsService.getMapOptions('closerType');
      final matches = mapOpts
          .where((m) => (m['value'] ?? '').trim().toLowerCase() == 'do ts 93')
          .toList();
      expect(
        matches.length,
        equals(1),
        reason:
            'addOption must compare against Map[value] so DropdownButtonFormField never crashes on duplicate values',
      );
    });

    testWidgets(
        '[P2-2.2] InspectionDoorsPage Select All only selects visible filtered doors',
        (tester) async {
      late int inspId;
      late int door1Id;
      late int door2Id;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Filter Kunde',
          'objectAddress': 'Filter Str. 1',
          'date': '2026-06-01',
          'jobNumber': '26-FLT-01',
          'assetType': 'door',
        });
        door1Id = await LocalDatabaseService.insertDoor(
            _makeDoor('000300-1-EG-01', 'T-01'));
        door2Id = await LocalDatabaseService.insertDoor(
            _makeDoor('000300-1-EG-02', 'T-02'));
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': door1Id,
          'status': 'Inspected',
          'notes': '',
        });
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': door2Id,
          'status': 'Pending',
          'notes': '',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: InspectionDoorsPage(
          inspectionId: inspId,
          title: 'Filter Test',
          isManagerMode: false,
        ),
      ));
      await _pumpAsync(tester);

      // Filter to "Ungeprüft" (only T-02 should be visible)
      final ungeprueftChip = find.textContaining('Ungeprüft');
      expect(ungeprueftChip, findsOneWidget);
      await tester.tap(ungeprueftChip);
      await tester.pump();

      expect(find.textContaining('T-02'), findsOneWidget);
      expect(find.textContaining('T-01'), findsNothing);

      // Long-press T-02 to enter selection mode, then verify only 1 visible item is selected
      await tester.longPress(find.textContaining('T-02'));
      await tester.pump();

      expect(find.text('1 ausgewählt'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.check_box));
      await tester.pump();
      expect(find.text('1 ausgewählt'), findsNothing);
    });

    testWidgets(
        '[P2-2.6b] EditInspectionDialog handles non-standard orderType without crash and does not fabricate repairDate on Erledigt',
        (tester) async {
      late int inspId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Edit Kunde',
          'objectAddress': 'Edit Str. 1',
          'date': '2026-06-01',
          'jobNumber': '26-EDIT-01',
          'projectNumber': 'P-100',
          'orderType': 'LegacyCustomType',
          'assetType': 'door',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: EditInspectionDialog(
            inspectionId: inspId,
            isManagerMode: true,
          ),
        ),
      ));
      await _pumpAsync(tester);

      // Tap "Erledigt" segment — should NOT fabricate a repairDate
      await tester.tap(find.text('Erledigt'));
      await tester.pump();

      await tester.tap(find.text('Metadaten speichern'));
      await _pumpAsync(tester);

      late Map<String, dynamic>? updated;
      await tester.runAsync(() async {
        updated = await DatabaseService.getInspectionById(inspId);
      });
      expect(updated?['orderType'], equals('Erledigt'));
      expect(updated?['repairDate'], isNull,
          reason:
              'Switching Wartung -> Erledigt must not fabricate today as repairDate');
    });

    testWidgets(
        '[P2-2.5] DoorListPage blocks Inspector from deleting a locked inspection',
        (tester) async {
      late int lockedInspId;
      await tester.runAsync(() async {
        lockedInspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Locked Kunde',
          'objectAddress': 'Locked Str. 1',
          'date': '2026-06-01',
          'jobNumber': '26-LOCK-DEL',
          'assetType': 'door',
          'isLocked': 1,
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(const MaterialApp(home: DoorListPage()));
      await _pumpAsync(tester);

      // Long-press the locked inspection card to select it, then tap Delete
      await tester.longPress(find.textContaining('Locked Kunde').last);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.delete_outline));
      await _pumpAsync(tester);

      late Map<String, dynamic>? stillThere;
      await tester.runAsync(() async {
        stillThere = await LocalDatabaseService.getInspectionById(lockedInspId);
      });
      expect(stillThere, isNotNull,
          reason:
              'Inspector must never be allowed to delete a locked inspection');
    });
  });
}
