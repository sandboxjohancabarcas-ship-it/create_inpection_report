import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/door_conflict_review_page.dart';
import 'package:wartungstool/services/database_service.dart';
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

Door _makeDoor(String alias, String number, String room) => Door(
      id: null,
      pos: 1,
      doorAlias: alias,
      doorNumber: number,
      floor: 'EG',
      roomNumber: '01',
      roomDesignation: room,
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

/// Phase 2 — Point 4 (Doors: C23) [Target branch: feature/door-inspection]:
/// Verifies that DoorConflictReviewPage honors the visually selected default
/// "Beide behalten" (keepBoth) for identity collisions on Apply.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p4_door_conflict_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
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

  group('Phase 2 Point 4 (Doors): DoorConflictReviewPage keepBoth Default (C23)',
      () {
    testWidgets(
        '[P2-4.2 / C23] Submitting an identityCollision conflict with default-selected "Beide behalten" applies keepBoth and inserts the second door under newAlias',
        (tester) async {
      // Description:
      // Inserts an existing door ('COLLISION-01') in Master DB and builds an
      // identityCollision DoorConflict for a physically different incoming door
      // sharing alias 'COLLISION-01'. Opens DoorConflictReviewPage where
      // "Beide behalten" is visibly selected with pre-filled alias 'COLLISION-01_NEU',
      // and taps the Apply button directly without toggling another radio.
      //
      // Expected Result:
      // 1) conflict.resolution is set to DoorResolutionAction.keepBoth and
      //    conflict.newAlias == 'COLLISION-01_NEU' (NOT silently dropped to keepExisting!).
      // 2) Master DB contains BOTH doors ('COLLISION-01' and 'COLLISION-01_NEU').
      late Door existingDoor;
      await tester.runAsync(() async {
        final id = await DatabaseService.insertDoor(
            _makeDoor('COLLISION-01', 'T-01', 'Altraum'));
        existingDoor = (await DatabaseService.getDoorById(id))!;
      });

      final incomingDoor = _makeDoor('COLLISION-01', 'T-01B', 'Neuraum');
      final conflict = DoorConflict(
        existingDoor: existingDoor,
        incomingDoor: incomingDoor,
        type: DoorConflictType.identityCollision,
        fieldName: 'doorAlias',
        fieldLabel: 'Tür-Alias',
        existingValue: 'COLLISION-01',
        incomingValue: 'COLLISION-01',
        ruleCode: 'ID01',
        message: 'Identischer Alias für unterschiedliche Tür',
      );

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: DoorConflictReviewPage(
          conflicts: [conflict],
          fileName: 'test_collision.xlsx',
        ),
      ));
      await _pumpAsync(tester);

      final applyBtn = find.byWidgetPredicate(
        (w) =>
            w is ElevatedButton &&
            (w.child is Text &&
                ((w.child as Text).data?.contains('übernehmen') == true ||
                    (w.child as Text).data?.contains('anwenden') == true ||
                    (w.child as Text).data?.contains('Lösungen') == true)),
      );
      expect(applyBtn, findsOneWidget);
      await tester.ensureVisible(applyBtn);
      await tester.pump();
      await tester.tap(applyBtn);
      await _pumpAsync(tester);

      expect(
        conflict.resolution,
        equals(DoorResolutionAction.keepBoth),
        reason:
            'C23: DoorConflictReviewPage showed "Beide behalten" selected, but _applyResolutions() checked == keepBoth against null and silently applied keepExisting!',
      );
      expect(conflict.newAlias, equals('COLLISION-01_NEU'));

      final doors = await tester.runAsync(() => DatabaseService.getAllDoors());
      expect(doors!.length, equals(2),
          reason: 'C23: Second door under COLLISION-01_NEU was never inserted!');
    });
  });
}
