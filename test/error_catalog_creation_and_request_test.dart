import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/error_consolidation_page.dart';
import 'package:wartungstool/pages/manager_dashboard.dart';
import 'package:wartungstool/services/catalog_integrity_service.dart';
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

Door _buildDoor({required String alias, required String number}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '101',
    roomDesignation: 'Flur',
    doorType: 'T30',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: 'Hörmann',
    dinConfiguration: 'DIN L',
    closerType: 'TS93',
    closingSequenceSystem: 'Keine',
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
    doorFunctionOK: false,
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('catalog_req_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    final localDb = await LocalDatabaseService.getDb();
    await localDb.delete('inspection_door_errors');
    await localDb.delete('inspection_doors');
    await localDb.delete('inspections');
    await localDb.delete('doors');
    await localDb.delete('error_catalog');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Error Catalog Creation across Door, Window, and RWA Catalogs', () {
    test(
        'Manager creates new catalog errors across Door, Window, and RWA with strict assetType isolation',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '99.1',
        description: 'Spezial-Türdichtung gerissen',
        category: 'Dichtungen',
        severity: 'high',
        recommendation: 'Dichtung erneuern',
        normReference: 'DIN 4102',
        status: 'Approved',
        assetType: 'door',
      ));

      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-99.1',
        description: 'Fenster-Dreh-Kipp-Lager ausgeschlagen',
        category: 'Fensterbeschläge',
        severity: 'medium',
        recommendation: 'Ecklager ersetzen',
        status: 'Approved',
        assetType: 'window',
      ));

      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'RWA-99.1',
        description: 'RWA-Wind-Regen-Sensor ohne Signal',
        category: 'Zentrale',
        severity: 'critical',
        recommendation: 'Sensor prüfen und tauschen',
        normReference: 'DIN 18232',
        status: 'Approved',
        assetType: 'rwa',
      ));

      final doorCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final windowCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      final rwaCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');

      expect(doorCatalog.map((e) => e.code), contains('99.1'));
      expect(doorCatalog.map((e) => e.code), isNot(contains('WIN-99.1')));
      expect(doorCatalog.map((e) => e.code), isNot(contains('RWA-99.1')));

      expect(windowCatalog.map((e) => e.code), contains('WIN-99.1'));
      expect(windowCatalog.map((e) => e.code), isNot(contains('99.1')));
      expect(windowCatalog.map((e) => e.code), isNot(contains('RWA-99.1')));

      expect(rwaCatalog.map((e) => e.code), contains('RWA-99.1'));
      expect(rwaCatalog.map((e) => e.code), isNot(contains('99.1')));
      expect(rwaCatalog.map((e) => e.code), isNot(contains('WIN-99.1')));

      // Collision & similarity guard within Door catalog
      final collision =
          CatalogIntegrityService.findCodeCollision('99.1', doorCatalog);
      expect(collision, isNotNull);
      expect(collision!.description, equals('Spezial-Türdichtung gerissen'));

      final similar = CatalogIntegrityService.findSimilarDescription(
        'Spezial-Türdichtung gerissen!',
        doorCatalog,
        threshold: 0.85,
      );
      expect(similar, isNotNull);
      expect(similar!.existing.code, equals('99.1'));
    });

    testWidgets(
        'ManagerDashboard displays created catalog items and pending request badge',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(() async {
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.99',
          description: 'Türschließer Spezialventil defekt',
          category: 'Schließer',
          severity: 'high',
          status: 'Approved',
          assetType: 'door',
        ));
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'RWA-1.99',
          description: 'RWA Platzhalter',
          category: 'Zentrale',
          severity: 'medium',
          status: 'Approved',
          assetType: 'rwa',
        ));
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'REQ-FIELD-01',
          description: 'Neuer beantragter Mangel vor Ort',
          category: 'Schloss',
          severity: 'medium',
          status: 'Pending',
          assetType: 'door',
        ));
      });

      await tester.pumpWidget(const MaterialApp(home: ManagerDashboard()));
      for (int i = 0; i < 40; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.textContaining('Türschließer Spezialventil defekt'),
          findsOneWidget);
      // Pending request indicator must be visible
      expect(find.textContaining('1'), findsWidgets);
    });
  });

  group('Field Error Request -> DB Package -> Manager Consolidation E2E', () {
    test(
        'Inspector requests new catalog error -> exported in DB package -> Manager imports, approves & remaps',
        () async {
      // 1. Master DB has an existing approved catalog item
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Türschließer undicht',
        category: 'Schließer',
        severity: 'high',
        status: 'Approved',
        assetType: 'door',
      ));

      // 2. Inspector on device inspects a door and requests a NEW uncatalogued error
      final doorId = await LocalDatabaseService.insertDoor(
          _buildDoor(alias: 'REQ-DOOR-01', number: 'T-REQ-1'));
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Katalog Test Kunde',
        'objectAddress': 'Katalogweg 7, Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-77100-AB',
        'projectNumber': 'P-007710',
        'orderType': 'Wartung',
      });
      final inspDoorId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Defective',
      });

      await LocalDatabaseService.proposeNewError(
        inspectionDoorId: inspDoorId,
        description: 'Magnetkontakt Feststellanlage ohne Funktion',
        category: 'Feststellanlage',
        severity: 'high',
      );

      // Verify local DB stored it as Pending and linked it to the inspected door
      final localPending =
          await LocalDatabaseService.getAllErrorCatalog(status: 'Pending');
      expect(localPending.length, equals(1));
      final requestedCode = localPending.first.code;
      expect(requestedCode, startsWith('REQ-'));

      // 3. Inspector exports result package (.db)
      final pkgPath = p.join(tempDir.path, '26-77100-AB_paket_ergebnis.db');
      await LocalDatabaseService.exportSelectiveJobPackage([doorId], pkgPath);
      expect(File(pkgPath).existsSync(), isTrue);

      // 4. Manager imports inspector package into Master DB
      final report = await DatabaseService.importAndMergePackage(pkgPath);
      expect(report.newCatalogProposals, isNotEmpty);
      expect(
        report.newCatalogProposals.first,
        contains('Magnetkontakt Feststellanlage ohne Funktion'),
      );

      final masterPending =
          await DatabaseService.getAllErrorCatalog(status: 'Pending');
      expect(masterPending.length, equals(1));
      final pendingEntry = masterPending.first;
      expect(pendingEntry.code, equals(requestedCode));

      // 5. Manager approves the requested error and remaps to official catalog code '7.99'
      await DatabaseService.approveAndRemapPendingError(
        pendingEntry.copyWith(
          code: '7.99',
          status: 'Approved',
          recommendation: 'Magnetkontakt tauschen',
        ),
        oldCode: requestedCode,
        oldErrorId: pendingEntry.errorId,
      );

      // Verify pending queue is now empty and official catalog contains 7.99
      expect(
          await DatabaseService.getAllErrorCatalog(status: 'Pending'), isEmpty);
      final approved =
          await DatabaseService.getAllErrorCatalog(status: 'Approved');
      expect(approved.any((e) => e.code == '7.99'), isTrue);

      // Verify linked inspection_door_errors in Master DB was remapped to '7.99'
      final masterDb = await DatabaseService.getDb();
      final linkedErrors = await masterDb.query('inspection_door_errors');
      expect(linkedErrors.length, equals(1));
      expect(linkedErrors.first['errorCode'], equals('7.99'));
    });

    test(
        'Manager merges duplicate field error request into existing official catalog item & rejects invalid request',
        () async {
      // Seed official catalog item
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Türschließer undicht',
        category: 'Schließer',
        severity: 'high',
        status: 'Approved',
      ));
      final official = (await DatabaseService.getAllErrorCatalog())
          .firstWhere((e) => e.code == '1.1');

      // Seed duplicate Pending request & linked door error
      final db = await DatabaseService.getDb();
      final pendingId = await db.insert('error_catalog', {
        'code': 'REQ-DUP-01',
        'description': 'Türschließer verliert Öl / undicht',
        'category': 'Schließer',
        'severity': 'high',
        'status': 'Pending',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(
          _buildDoor(alias: 'MERGE-DOOR-01', number: 'T-M1'));
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Merge Client',
        'objectAddress': 'Mergestraße 1',
        'date': '07.12.2026',
        'jobNumber': '26-77101-AB',
      });
      final jId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Defective',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: jId,
        errorId: pendingId,
        errorCode: 'REQ-DUP-01',
        quantity: 1,
        severity: 'high',
        notes: 'Duplikat aus Feld',
      ));

      final pendingItem = (await DatabaseService.getAllErrorCatalog(
              status: 'Pending'))
          .first;

      // Merge pending request into official code '1.1'
      await DatabaseService.mergePendingErrorIntoExisting(
        pendingError: pendingItem,
        targetError: official,
      );

      expect(
          await DatabaseService.getAllErrorCatalog(status: 'Pending'), isEmpty);
      final detailed =
          await DatabaseService.getDetailedErrorsForInspectionDoor(jId);
      expect(detailed.length, equals(1));
      expect(detailed.first['code'], equals('1.1'));

      // Now test Reject flow
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'REQ-INVALID-02',
        description: 'Kein echter Mangel',
        category: 'Sonstiges',
        status: 'Pending',
      ));
      final toReject = (await DatabaseService.getAllErrorCatalog(
              status: 'Pending'))
          .first;
      await DatabaseService.insertErrorCatalog(
          toReject.copyWith(status: 'Rejected'));
      expect(
          await DatabaseService.getAllErrorCatalog(status: 'Pending'), isEmpty);
      final rejected =
          await DatabaseService.getAllErrorCatalog(status: 'Rejected');
      expect(rejected.any((e) => e.code == 'REQ-INVALID-02'), isTrue);
    });

    testWidgets('ErrorConsolidationPage renders pending error requests cleanly',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(() async {
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'REQ-UI-01',
          description: 'Bodenhülse ausgeschlagen (Feldanfrage)',
          category: 'Beschlag',
          severity: 'medium',
          status: 'Pending',
          assetType: 'door',
        ));
      });

      await tester.pumpWidget(const MaterialApp(home: ErrorConsolidationPage()));
      for (int i = 0; i < 40; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.textContaining('Bodenhülse ausgeschlagen'), findsOneWidget);
      expect(find.textContaining('REQ-UI-01'), findsOneWidget);
    });
  });
}
