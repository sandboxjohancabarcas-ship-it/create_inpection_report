import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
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

/// Phase 3 — Point 2 (Core: M1 & H25) [Target branch: feature/general-inspection-core]:
/// Verifies unified case-insensitive & German resolution status classification
/// across models and DB summaries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p2_core_status_');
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

  group('Phase 3 Point 2 (Core): Unified Resolution Status & Hinweis Classification', () {
    test(
        '[P3-2.1 / M1] InspectionWindowError.isOpen/isResolved recognize case-insensitive & German statuses (open, resolved, gelöst, behoben, erledigt)',
        () {
      // Description:
      // Constructs InspectionWindowError instances with lowercase 'open',
      // lowercase 'resolved', and German 'gelöst', 'behoben', 'erledigt' statuses.
      //
      // Expected Result:
      // - 'open' => isOpen == true, isResolved == false
      // - 'resolved', 'gelöst', 'behoben', 'erledigt' => isResolved == true, isOpen == false.
      final openErr = InspectionWindowError(
        inspectionWindowId: 1,
        errorCode: '9.1',
        quantity: 1,
        severity: 'medium',
        notes: '',
        resolutionStatus: 'open',
      );
      expect(openErr.isOpen, isTrue,
          reason: 'M1: InspectionWindowError.isOpen was case-sensitive on "Open"!');
      expect(openErr.isResolved, isFalse);

      for (final status in const ['resolved', 'Resolved', 'gelöst', 'behoben', 'erledigt']) {
        final resolvedErr = InspectionWindowError(
          inspectionWindowId: 1,
          errorCode: '9.1',
          quantity: 1,
          severity: 'medium',
          notes: '',
          resolutionStatus: status,
        );
        expect(
          resolvedErr.isResolved,
          isTrue,
          reason: 'M1: InspectionWindowError.isResolved failed to recognize "$status"!',
        );
        expect(resolvedErr.isOpen, isFalse);
      }
    });

    test(
        '[P3-2.2 / M1] DatabaseService.getDoorErrorSummariesForInspection treats "behoben" and "erledigt" as resolved defects (not open)',
        () async {
      // Description:
      // Inserts a door inspection with two defects having resolutionStatus
      // 'behoben' and 'erledigt' and queries getDoorErrorSummariesForInspection.
      //
      // Expected Result:
      // openDefects == 0 and resolvedDefects == 2 in DoorErrorSummary.
      final catId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Schließer defekt',
        category: 'Schließer',
        assetType: 'door',
        status: 'Approved',
      ));
      final catId2 = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.2',
        description: 'Dichtung defekt',
        category: 'Dichtung',
        assetType: 'door',
        status: 'Approved',
      ));
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Status GmbH',
        'objectAddress': 'Statusweg 1',
        'date': '2026-12-09',
        'jobNumber': '26-M1-01',
        'assetType': 'door',
      });
      final dId = await DatabaseService.insertDoor(_makeDoor('DOOR-M1-01', 'T-01'));
      final juncId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': dId,
        'status': 'Inspected',
      });

      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: juncId,
        errorId: catId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'Behoben 1',
        resolutionStatus: 'behoben',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: juncId,
        errorId: catId2,
        errorCode: '1.2',
        quantity: 1,
        severity: 'medium',
        notes: 'Erledigt 2',
        resolutionStatus: 'erledigt',
      ));

      final summaries =
          await DatabaseService.getDoorErrorSummariesForInspection(inspId);
      final summary = summaries[dId];
      expect(summary, isNotNull);
      expect(
        summary!.openDefects,
        equals(0),
        reason:
            'M1: getDoorErrorSummariesForInspection counted "behoben"/"erledigt" as open defects!',
      );
      expect(
        summary.resolvedDefects,
        equals(2),
        reason:
            'M1: getDoorErrorSummariesForInspection failed to count "behoben"/"erledigt" as resolved!',
      );
    });
  });
}
