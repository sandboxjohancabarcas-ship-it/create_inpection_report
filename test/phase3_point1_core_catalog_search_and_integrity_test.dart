import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

Door _makeDoor({
  required String alias,
  required String number,
  String floor = 'EG',
  String room = '101',
  String? provisionalAlias,
}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    provisionalAlias: provisionalAlias,
    doorNumber: number,
    floor: floor,
    roomNumber: room,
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

/// Phase 3 — Point 1 (H2, H3, H4, H8, H14) [Target branch: feature/general-inspection-core]:
/// Verifies catalog shadowing prevention, full RWA clearDatabase + FK-preserving
/// window catalog reset, multi-building verifyIntegrity safety, normalized client
/// Master search filtering, and removal of hardcoded real customer PII fallbacks.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p1_core_');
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

  group('Phase 3 Point 1 (Core): Catalog, Search, Integrity & PII Removal', () {
    test(
        '[P3-1.1 / H2] checkAndInitializeCatalog does NOT shadow window_error_catalog.json entries or pollute Door catalog with RWA 17.* codes',
        () async {
      // Description:
      // Runs checkAndInitializeCatalog() on a clean Master DB and inspects
      // seeded Window catalog code '9.1' (comparing against window_error_catalog.json
      // recommendation/description) and checks that Door catalog does NOT contain
      // RWA codes '17.1'–'17.5'.
      //
      // Expected Result:
      // 1) Window catalog code '9.1' has the authoritative non-empty recommendation
      //    from window_error_catalog.json (NOT shadowed with empty recommendation
      //    from error_catalog.json).
      // 2) Door catalog contains zero '17.*' RWA entries.
      await DatabaseService.checkAndInitializeCatalog(force: true);
      final db = await DatabaseService.getDb();

      final win91 = await db.query(
        'error_catalog',
        where: "code = '9.1' AND LOWER(COALESCE(assetType, 'door')) = 'window'",
      );
      expect(win91, isNotEmpty,
          reason: 'Window catalog code 9.1 must be seeded');
      final recommendation = (win91.first['recommendation'] ?? '').toString().trim();
      expect(
        recommendation,
        isNotEmpty,
        reason:
            'H2: error_catalog.json shadowed window_error_catalog.json for code 9.1, leaving recommendation empty!',
      );

      final door17 = await db.query(
        'error_catalog',
        where: "code LIKE '17.%' AND LOWER(COALESCE(assetType, 'door')) = 'door'",
      );
      expect(
        door17,
        isEmpty,
        reason:
            'H2: RWA 17.* entries from error_catalog.json must NOT pollute the Door error catalog!',
      );
    });

    test(
        '[P3-1.2 / H8] clearDatabase clears all 4 RWA tables & resetWindowCatalog preserves existing window errorId FKs',
        () async {
      // Description:
      // 1) Seeds Window catalog + a window defect linked to code '9.1's errorId,
      //    then runs DatabaseService.resetWindowCatalog() and checks if the
      //    original errorId still exists in error_catalog for code '9.1'.
      // 2) Checks that DatabaseService.clearDatabase() explicitly deletes all 4
      //    RWA tables (inspection_rwa_errors, rwa_inspection_settings,
      //    inspection_rwa, rwa_systems) before closing.
      //
      // Expected Result:
      // - resetWindowCatalog() updates window catalog entries in-place so the
      //   original errorId referenced by inspection_window_errors remains valid.
      // - clearDatabase() deletes all 4 RWA tables.
      await DatabaseService.checkAndInitializeWindowCatalog(force: true);
      final db = await DatabaseService.getDb();
      final beforeRows = await db.query(
        'error_catalog',
        where: "code = '9.1' AND LOWER(COALESCE(assetType, 'door')) = 'window'",
      );
      expect(beforeRows, isNotEmpty);
      final originalErrorId = beforeRows.first['errorId'] as int;

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'FK Kunde',
        'objectAddress': 'FK-Str 1',
        'date': '2026-12-09',
        'jobNumber': '26-H8-01',
        'assetType': 'window',
      });
      final winId = await DatabaseService.insertWindow(Window(
        windowAlias: 'WIN-H8-01',
        windowNumber: 'F-01',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Holz',
        fittings: 'Schüco',
        wingDimensions: '1200x900',
        windowFunctionOK: false,
      ));
      final juncId = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Mängel',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: juncId,
        errorId: originalErrorId,
        errorCode: '9.1',
        quantity: 1,
        severity: 'high',
        notes: 'FK Check',
        resolutionStatus: 'Open',
      ));

      await DatabaseService.resetWindowCatalog();

      final afterRows = await db.query(
        'error_catalog',
        where: 'errorId = ?',
        whereArgs: [originalErrorId],
      );
      expect(
        afterRows,
        isNotEmpty,
        reason:
            'H8: resetWindowCatalog() ran DELETE + re-INSERT with new errorIds, breaking existing inspection_window_errors.errorId=$originalErrorId!',
      );

      final dbSource = File('lib/services/database_service.dart').readAsStringSync();
      final clearMatch = RegExp(
        r'static Future<void> clearDatabase\(\) async \{([\s\S]*?)\n  \}',
      ).firstMatch(dbSource);
      expect(clearMatch, isNotNull);
      final clearBody = clearMatch!.group(1)!;
      expect(
        clearBody.contains("delete('rwa_systems')") &&
            clearBody.contains("delete('inspection_rwa')") &&
            clearBody.contains("delete('rwa_inspection_settings')") &&
            clearBody.contains("delete('inspection_rwa_errors')"),
        isTrue,
        reason: 'H8: DatabaseService.clearDatabase() must delete all 4 RWA tables!',
      );
    });

    test(
        '[P3-1.3 / H3] verifyIntegrity preserves distinct doors across building sections and preserves scanned physical barcodes',
        () async {
      // Description:
      // Creates two inspections for the SAME projectNumber ('P-000500') in two
      // different building sections ('Haus A' vs 'Haus B'), each with doorNumber
      // 'T-01' on 'EG'. One door also has a scanned physical barcode 'SCAN-BC-999'.
      // Runs DatabaseService.verifyIntegrity().
      //
      // Expected Result:
      // 1) Both distinct doors survive (total doors == 2; NOT merged into 1!).
      // 2) The scanned physical barcode 'SCAN-BC-999' is NOT overwritten by
      //    alias regeneration.
      final inspA = await DatabaseService.insertInspection({
        'clientName': 'MultiBau GmbH',
        'objectAddress': 'Campusweg 1',
        'projectNumber': 'P-000500',
        'buildingSection': 'Haus A',
        'date': '2026-12-09',
        'jobNumber': '26-H3-A',
        'assetType': 'door',
      });
      final inspB = await DatabaseService.insertInspection({
        'clientName': 'MultiBau GmbH',
        'objectAddress': 'Campusweg 1',
        'projectNumber': 'P-000500',
        'buildingSection': 'Haus B',
        'date': '2026-12-09',
        'jobNumber': '26-H3-B',
        'assetType': 'door',
      });

      final doorAId = await DatabaseService.insertDoor(_makeDoor(
        alias: 'SCAN-BC-999',
        provisionalAlias: '000500-HAUSA-1-EG-T01',
        number: 'T-01',
        floor: 'EG',
      ));
      final doorBId = await DatabaseService.insertDoor(_makeDoor(
        alias: '000500-HAUSB-1-EG-T01',
        provisionalAlias: '000500-HAUSB-1-EG-T01',
        number: 'T-01',
        floor: 'EG',
      ));

      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspA,
        'doorId': doorAId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspB,
        'doorId': doorBId,
        'status': 'Inspected',
      });

      await DatabaseService.verifyIntegrity();

      final allDoors = await DatabaseService.getAllDoors();
      expect(
        allDoors.length,
        equals(2),
        reason:
            'H3: verifyIntegrity() omitted buildingSection and destructively merged distinct doors from Haus A and Haus B!',
      );
      final doorA = await DatabaseService.getDoorById(doorAId);
      expect(
        doorA?.doorAlias,
        equals('SCAN-BC-999'),
        reason:
            'H3: verifyIntegrity() overwrote a scanned physical barcode with a regenerated provisional alias!',
      );
    });

    test(
        '[P3-1.4 / H4] getAllMasterClients() values match Master search filters for clients with legal suffixes (e.g. GmbH)',
        () async {
      // Description:
      // Inserts a Door inspection, a Window inspection, and an RWA inspection
      // with clientName = 'Sprinkenhof GmbH'. Fetches client options from
      // DatabaseService.getAllMasterClients(), then passes that returned client
      // string into searchMasterDoorsDetailed, searchMasterWindowsDetailed, and
      // searchMasterRwaDetailed.
      //
      // Expected Result:
      // Selecting the client returned by getAllMasterClients() returns the
      // matching Door, Window, and RWA records (NOT 0 results!).
      final doorInsp = await DatabaseService.insertInspection({
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Burchardstr. 8',
        'projectNumber': 'P-H4-1',
        'date': '2026-12-09',
        'jobNumber': '26-H4-D',
        'assetType': 'door',
      });
      final dId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'DOOR-H4-01', number: 'T-01'));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': doorInsp,
        'doorId': dId,
        'status': 'Inspected',
      });

      final winInsp = await DatabaseService.insertInspection({
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Burchardstr. 8',
        'projectNumber': 'P-H4-2',
        'date': '2026-12-09',
        'jobNumber': '26-H4-W',
        'assetType': 'window',
      });
      final wId = await DatabaseService.insertWindow(Window(
        windowAlias: 'WIN-H4-01',
        windowNumber: 'F-01',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Holz',
        fittings: 'Schüco',
        wingDimensions: '1200x900',
        windowFunctionOK: true,
      ));
      await DatabaseService.insertInspectionWindow({
        'inspectionId': winInsp,
        'windowId': wId,
        'status': 'Inspected',
      });

      final rwaInsp = await DatabaseService.insertInspection({
        'clientName': 'Sprinkenhof GmbH',
        'objectAddress': 'Burchardstr. 8',
        'projectNumber': 'P-H4-3',
        'date': '2026-12-09',
        'jobNumber': '26-H4-R',
        'assetType': 'rwa',
      });
      final rId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-H4-01',
        projectNumber: 'P-H4-3',
        systemType: 'elektrisch',
        objectAddress: 'Burchardstr. 8',
        systemFunctionOK: true,
      ));
      await DatabaseService.insertInspectionRwa({
        'inspectionId': rwaInsp,
        'rwaSystemId': rId,
        'status': 'Completed',
      });

      final clients = await DatabaseService.getAllMasterClients();
      expect(clients, isNotEmpty);
      final selectedClient = clients.first;

      final doors = await DatabaseService.searchMasterDoorsDetailed(
          clientFilter: selectedClient);
      final windows = await DatabaseService.searchMasterWindowsDetailed(
          clientFilter: selectedClient);
      final rwas = await DatabaseService.searchMasterRwaDetailed(
          clientFilter: selectedClient);

      expect(
        doors.length,
        equals(1),
        reason:
            'H4: searchMasterDoorsDetailed(clientFilter: "$selectedClient") returned 0 rows against stored "Sprinkenhof GmbH"!',
      );
      expect(
        windows.length,
        equals(1),
        reason:
            'H4: searchMasterWindowsDetailed(clientFilter: "$selectedClient") returned 0 rows against stored "Sprinkenhof GmbH"!',
      );
      expect(
        rwas.length,
        equals(1),
        reason:
            'H4: searchMasterRwaDetailed(clientFilter: "$selectedClient") returned 0 rows against stored "Sprinkenhof GmbH"!',
      );
    });

    test(
        '[P3-1.5 / H14] Excel importers contain NO hardcoded real customer/staff PII fallbacks',
        () {
      // Description:
      // Inspects excel_data_importer.dart and rwa_excel_importer.dart for
      // hardcoded real customer/staff fallback strings ('Stadt Geesthacht',
      // 'Fam. Zentrum Regenbogen', 'Herr Basau', 'Gert', and fallback
      // 'Sprinkenhof' on empty client).
      //
      // Expected Result:
      // None of the hardcoded real customer/staff PII fallback literals appear
      // in excel_data_importer.dart or rwa_excel_importer.dart.
      final excelSrc =
          File(p.join('lib', 'services', 'excel_data_importer.dart'))
              .readAsStringSync();
      final rwaSrc = File(p.join('lib', 'services', 'rwa_excel_importer.dart'))
          .readAsStringSync();

      for (final forbidden in const [
        "'Stadt Geesthacht'",
        "'Fam. Zentrum Regenbogen'",
        "'Herr Basau'",
        "'Gert'",
        ": 'Sprinkenhof'",
      ]) {
        expect(
          excelSrc.contains(forbidden),
          isFalse,
          reason:
              'H14: excel_data_importer.dart still contains hardcoded PII fallback $forbidden!',
        );
        expect(
          rwaSrc.contains(forbidden),
          isFalse,
          reason:
              'H14: rwa_excel_importer.dart still contains hardcoded PII fallback $forbidden!',
        );
      }
    });
  });
}
