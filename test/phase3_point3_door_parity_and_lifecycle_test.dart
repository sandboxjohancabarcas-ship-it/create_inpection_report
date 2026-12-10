import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/error_management_page.dart';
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

final String _valid1x1PngBase64 = base64Encode(Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]));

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

/// Phase 3 — Point 3 (Doors: H26, H28, H29) [Target branch: feature/door-inspection]:
/// Verifies safe dispose() before async init completes, graceful photo decoding &
/// read-only photo viewing, and Manager DB routing for door deletion.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p3_door_');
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

  group(
      'Phase 3 Point 3 (Doors): Lifecycle (H26), Photos (H28) & Manager Routing (H29)',
      () {
    testWidgets(
        '[P3-3.2 / H26-Door] Popping DoorInspectionForm immediately before async init finishes does NOT throw LateInitializationError',
        (tester) async {
      // Description:
      // Pumps DoorInspectionForm and immediately replaces the widget tree on the
      // very next frame before async _loadInspectionData() completes.
      //
      // Expected Result:
      // dispose() completes cleanly with zero LateInitializationError exceptions.
      await tester.pumpWidget(const MaterialApp(
        home: DoorInspectionForm(
          isManagerMode: true,
          inspectionId: 99999,
        ),
      ));
      // Dispose immediately before async init completes
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      final disposeException = tester.takeException();
      // Let in-flight DB reads drain so tearDown doesn't hit SQLite lock
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      final asyncException = tester.takeException();

      expect(
        disposeException ?? asyncException,
        isNull,
        reason:
            'H26: DoorInspectionForm threw LateInitializationError or setState-after-dispose when popped before async init finished!',
      );
    });

    testWidgets(
        '[P3-3.3 / H28-Door] ErrorManagementPage handles timestamp#/corrupt base64 without crashing, and DoorInspectionForm allows viewing existing photos in read-only mode',
        (tester) async {
      // Description:
      // 1) Seeds a door defect with an attachment prefixed by "20261209#INVALID_BASE64!!!"
      //    and opens ErrorManagementPage.
      // 2) Seeds a door with 1 general photo and opens DoorInspectionForm with isReadOnly: true.
      //
      // Expected Result:
      // - ErrorManagementPage renders with zero FormatException crashes.
      // - DoorInspectionForm in read-only mode keeps the "Türfoto (1)" button
      //   enabled so existing photo evidence remains viewable.
      late int inspId;
      late int doorId;
      late Door door;
      await tester.runAsync(() async {
        final catId =
            await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.1',
          description: 'Foto Test',
          category: 'Allgemein',
          assetType: 'door',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Foto Kunde',
          'objectAddress': 'Fotostr 1',
          'date': '2026-12-09',
          'jobNumber': '26-H28-D',
          'assetType': 'door',
          'isLocked': 1,
        });
        doorId = await LocalDatabaseService.insertDoor(
            _makeDoor('DOOR-H28-01', 'T-01'));
        final juncId = await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Inspected',
          'attachments': _valid1x1PngBase64,
        });
        await LocalDatabaseService.insertInspectionDoorError(
            InspectionDoorError(
          inspectionDoorId: juncId,
          errorId: catId,
          errorCode: '1.1',
          quantity: 1,
          severity: 'high',
          notes: 'Mit kaputtem Base64',
          resolutionStatus: 'Open',
          attachments: '20261209#NOT_VALID_BASE64!!!',
        ));
        door = (await LocalDatabaseService.getDoorById(doorId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: ErrorManagementPage(
          doorId: doorId,
          doorNumber: 'T-01',
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        tester.takeException(),
        isNull,
        reason:
            'H28: ErrorManagementPage crashed with uncaught FormatException on timestamp-prefixed/corrupt base64 attachment!',
      );

      // Part 2: Read-only DoorInspectionForm photo button must remain enabled when photos exist
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          door: door,
          isManagerMode: false,
          inspectionId: inspId,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      final photoBtnFinder = find.ancestor(
        of: find.textContaining('Türfoto (1)'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(photoBtnFinder, findsOneWidget);
      final btn = tester.widget<ButtonStyleButton>(photoBtnFinder);
      expect(
        btn.onPressed,
        isNotNull,
        reason:
            'H28: DoorInspectionForm disabled "Türfoto (1)" in read-only mode, blocking users from viewing existing photos!',
      );
    });

    test(
        '[P3-3.4 / H29-Door] InspectionDoorsPage._handleDeleteDoors routes Manager deletions to DatabaseService (NOT LocalDatabaseService)',
        () {
      // Description:
      // Inspects _handleDeleteDoors() in lib/pages/inspection_doors_page.dart to
      // verify that Manager mode deletes from DatabaseService rather than
      // hardcoding LocalDatabaseService.deleteDoors.
      //
      // Expected Result:
      // _handleDeleteDoors branches on widget.isManagerMode and calls
      // DatabaseService.deleteDoors in Manager mode.
      final src =
          File('lib/pages/inspection_doors_page.dart').readAsStringSync();
      final match = RegExp(
        r'Future<void> _handleDeleteDoors\(\) async \{([\s\S]*?)\n  \}',
      ).firstMatch(src);
      expect(match, isNotNull);
      final body = match!.group(1)!;
      expect(
        body.contains('widget.isManagerMode') &&
            body.contains('DatabaseService.deleteDoors'),
        isTrue,
        reason:
            'H29: InspectionDoorsPage._handleDeleteDoors hardcodes LocalDatabaseService.deleteDoors even in Manager mode!',
      );
    });
  });
}
