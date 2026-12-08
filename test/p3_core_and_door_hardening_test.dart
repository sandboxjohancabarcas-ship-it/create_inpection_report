import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/catalog_integrity_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/error_log_export_helper.dart';
import 'package:wartungstool/widgets/inspection_summary_card.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p3_core_door_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('P3-1: Compatibility targetVersion, exportDoorsPackage & similarity', () {
    test('checkPackageCompatibility defaults to currentDatabaseVersion with no false mismatch',
        () async {
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Version Kunde',
        'objectAddress': 'Teststr 1',
        'date': '2026-06-20',
        'jobNumber': '26-77701-AB',
        'assetType': 'door',
      });
      final pkgPath = p.join(tempDir.path, 'v_current_pkg.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [inspId], pkgPath);

      final compat =
          await ErrorLogExportHelper.checkPackageCompatibility(pkgPath);
      expect(compat.targetVersion, DatabaseService.currentDatabaseVersion);
      expect(compat.hasVersionMismatch, isFalse);
    });

    test('exportDoorsPackage throws clean validation error on empty doorIds',
        () async {
      await expectLater(
        DatabaseService.exportDoorsPackage([]),
        throwsA(isA<Exception>()),
      );
    });

    test('calculateDescriptionSimilarity never returns NaN for empty inputs',
        () {
      final bothEmpty =
          CatalogIntegrityService.calculateDescriptionSimilarity('', '');
      expect(bothEmpty.isNaN, isFalse);
      expect(bothEmpty, 1.0);

      final oneEmpty =
          CatalogIntegrityService.calculateDescriptionSimilarity('', 'Dichtung');
      expect(oneEmpty.isNaN, isFalse);
      expect(oneEmpty, 0.0);
    });

    test('ErrorCatalog preserves sourceInspectionRwaId across toMap/fromMap/copyWith',
        () {
      final item = ErrorCatalog(
        code: 'RWA-P3-01',
        description: 'RWA Test',
        category: 'Feuertaster',
        assetType: 'rwa',
        status: 'Pending',
        sourceInspectionRwaId: 42,
      );
      final map = item.toMap();
      expect(map['sourceInspectionRwaId'], 42);
      final restored = ErrorCatalog.fromMap(map);
      expect(restored.sourceInspectionRwaId, 42);
      expect(restored.copyWith(sourceInspectionRwaId: 99).sourceInspectionRwaId,
          99);
    });
  });

  group('P3-4: DoorErrorSummary.state & InspectionSummaryCard RWA count', () {
    test('DoorErrorSummary.state returns noticesOnly when only advisory notices exist',
        () {
      const summary = DoorErrorSummary(
        totalErrors: 1,
        openErrors: 1,
        resolvedErrors: 0,
        defectCount: 0,
        openDefects: 0,
        resolvedDefects: 0,
        noticeCount: 1,
        openNotices: 1,
      );
      expect(summary.isNoticesOnly, isTrue);
      expect(summary.state, DoorErrorState.noticesOnly);
    });

    test('LocalDatabaseService.getAllInspections returns windowCount and rwaCount',
        () async {
      final rwaInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Count Kunde',
        'objectAddress': 'Weg 5',
        'date': '2026-06-21',
        'jobNumber': '26-77702-RWA',
        'assetType': 'rwa',
      });
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-CNT-01',
        projectNumber: 'P-777',
        systemType: 'elektromotorisch',
        objectAddress: 'Weg 5',
      ));
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': rwaInspId,
        'rwaSystemId': rwaId,
        'status': 'Pending',
      });

      final all = await LocalDatabaseService.getAllInspections();
      expect(all.length, 1);
      expect((all.first['rwaCount'] as num).toInt(), 1);
      expect((all.first['doorCount'] as num).toInt(), 0);
    });

    testWidgets('InspectionSummaryCard displays RWA count instead of Türen gesamt: 0',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: InspectionSummaryCard(
            inspectionId: 1,
            clientName: 'RWA Kunde',
            jobNumber: '26-10001-RWA',
            date: '2026-06-21',
            assetType: 'rwa',
            doorCount: 0,
            rwaCount: 3,
          ),
        ),
      ));

      expect(find.text('RWA-Anlagen gesamt: 3'), findsOneWidget);
      expect(find.text('Türen gesamt: 0'), findsNothing);
    });
  });
}
