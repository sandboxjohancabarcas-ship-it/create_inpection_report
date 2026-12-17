import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/services/batch_migration_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

/// Creates a self-contained v16 legacy SQLite package in [dir] so all tests
/// execute deterministically without external binary fixtures.
Future<String> _createLegacyV16Fixture(Directory dir) async {
  final path = p.join(dir.path, 'legacy_v16_Hammerbrook_paket.db');
  final db = await openDatabase(
    path,
    version: 16,
    onCreate: (db, version) async {
      await db.execute('''
        CREATE TABLE doors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          pos INTEGER,
          doorAlias TEXT UNIQUE,
          doorNumber TEXT,
          floor TEXT,
          roomNumber TEXT,
          roomDesignation TEXT,
          doorType TEXT,
          wingCount INTEGER,
          material TEXT,
          manufacturer TEXT,
          dinConfiguration TEXT,
          closerType TEXT,
          closingSequenceSystem TEXT,
          lockDimensions TEXT,
          closerOnHingeSide INTEGER,
          closerOnOppositeSide INTEGER,
          lintelHeightUnder1m INTEGER DEFAULT 0,
          escapeDoorControl TEXT,
          accessControl TEXT,
          escapeRouteSituation INTEGER,
          escapeRouteSignage INTEGER,
          blindCylinder INTEGER,
          pzCylinder INTEGER,
          fittingType TEXT,
          panicFunction TEXT,
          escapeDirectionRespected INTEGER,
          fullPanicStandWing INTEGER,
          doorFunctionOK INTEGER,
          approvalNumber TEXT,
          manufacturerNumber TEXT,
          dopNumber TEXT,
          manufactureYear TEXT,
          notes TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE inspections (
          inspectionId INTEGER PRIMARY KEY AUTOINCREMENT,
          clientName TEXT,
          objectAddress TEXT,
          date TEXT,
          contactPerson TEXT,
          inspectorName TEXT,
          jobNumber TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE inspection_doors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          inspectionId INTEGER,
          doorId INTEGER,
          status TEXT,
          notes TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE inspection_door_errors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          inspectionDoorId INTEGER,
          errorId INTEGER,
          errorCode TEXT,
          quantity INTEGER,
          severity TEXT,
          notes TEXT,
          attachments TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE error_catalog (
          errorId INTEGER PRIMARY KEY AUTOINCREMENT,
          code TEXT UNIQUE,
          description TEXT,
          category TEXT,
          severity TEXT,
          status TEXT
        )
      ''');

      await db.insert('error_catalog', {
        'errorId': 1,
        'code': '1.1',
        'description': 'Türschließer defekt',
        'category': 'Schließer',
        'severity': 'high',
        'status': 'Approved',
      });

      await db.insert('inspections', {
        'inspectionId': 1,
        'clientName': 'Legacy GmbH',
        'objectAddress': 'Hammerbrookstraße 63-65, 20097 Hamburg',
        'date': '2025-05-15',
        'inspectorName': 'Altdaten Prüfer',
        'jobNumber': '25-14640-AB',
      });

      for (int i = 1; i <= 5; i++) {
        await db.insert('doors', {
          'id': i,
          'pos': i,
          'doorAlias': 'LEGACY-HAM-EG-0$i',
          'doorNumber': 'T-0$i',
          'floor': 'EG',
          'roomNumber': '0$i',
          'roomDesignation': 'Flur $i',
          'doorType': 'T30',
          'wingCount': 1,
          'material': 'Stahl',
          'manufacturer': 'Hörmann',
          'dinConfiguration': 'DIN L',
          'closerType': 'TS93',
          'closingSequenceSystem': 'Keine',
          'lockDimensions': 'PZ 72/65',
          'closerOnHingeSide': 1,
          'closerOnOppositeSide': 0,
          'lintelHeightUnder1m': 0,
          'escapeDoorControl': 'Nein',
          'accessControl': 'Nein',
          'escapeRouteSituation': 0,
          'escapeRouteSignage': 0,
          'blindCylinder': 0,
          'pzCylinder': 1,
          'fittingType': 'Drücker',
          'panicFunction': 'Nein',
          'escapeDirectionRespected': 1,
          'fullPanicStandWing': 0,
          'doorFunctionOK': i == 1 ? 0 : 1,
          'approvalNumber': '?',
          'manufacturerNumber': '?',
          'dopNumber': '?',
          'manufactureYear': '?',
          'notes': '',
        });

        await db.insert('inspection_doors', {
          'id': i,
          'inspectionId': 1,
          'doorId': i,
          'status': i == 1 ? 'Defective' : 'Passed',
          'notes': '',
        });
      }

      await db.insert('inspection_door_errors', {
        'id': 1,
        'inspectionDoorId': 1,
        'errorId': 1,
        'errorCode': '1.1',
        'quantity': 1,
        'severity': 'high',
        'notes': 'Legacy Mangel',
        'attachments': '',
      });
    },
  );
  await db.close();
  return path;
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Legacy Database Compatibility & Migration Audit Tests', () {
    late Directory tempDir;
    late String legacyFixturePath;

    setUp(() async {
      await DatabaseService.clearDatabase();
      await LocalDatabaseService.clearSyncedData();
      tempDir = await Directory.systemTemp.createTemp('legacy_compat_test_');
      legacyFixturePath = await _createLegacyV16Fixture(tempDir);
    });

    tearDown(() async {
      await DatabaseService.closeDb();
      await LocalDatabaseService.closeDb();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Fixture file exists and is valid SQLite database with schema v16',
        () async {
      final file = File(legacyFixturePath);
      expect(file.existsSync(), isTrue);

      final db = await openDatabase(file.absolute.path, readOnly: true);
      final verRes = await db.rawQuery('PRAGMA user_version');
      final version = verRes.first.values.first as int;
      expect(version, equals(16));

      final doors = await db.query('doors');
      expect(doors.length, equals(5));

      final inspections = await db.query('inspections');
      expect(inspections.length, equals(1));

      final tableInfo = await db.rawQuery('PRAGMA table_info(inspections)');
      final columnNames = tableInfo.map((r) => r['name'] as String).toSet();
      expect(columnNames.contains('orderType'), isFalse);
      expect(columnNames.contains('repairDate'), isFalse);

      await db.close();
    });

    test(
        'Master DB importAndMergePackage imports legacy fixture, preserves Wartung orderType, and generates LegacyMigrationAudit',
        () async {
      final report =
          await DatabaseService.importAndMergePackage(legacyFixturePath);

      expect(report.totalDoorsProcessed, equals(5));
      expect(report.totalErrorsImported, equals(1));
      expect(report.hasLegacyAudit, isTrue);

      final audit = report.legacyAudit;
      expect(audit, isNotNull);
      expect(audit!.packageVersion, equals(16));
      expect(
          audit.targetVersion, equals(LocalDatabaseService.currentDatabaseVersion));
      expect(audit.jobNumber, equals('25-14640-AB'));
      expect(audit.defaultOrderType, equals('Wartung'));
      expect(audit.newFeatures, isNotEmpty);
      expect(audit.convertedProperties, isNotEmpty);
      expect(audit.placeholderDoorProperties, isNotEmpty);
      expect(audit.placeholderSampleDoors, isNotEmpty);
      expect(audit.managerActionHints, isNotEmpty);

      final text = audit.generateFormattedReportText();
      expect(text, contains('ALTDATEN-KOMPATIBILITÄTS- & MIGRATIONSBERICHT'));
      expect(
          text,
          contains(
              'v16 (Legacy) ➔ Ziel-Version: v${LocalDatabaseService.currentDatabaseVersion} (Aktuell)'));
      expect(text, contains('Auftrag: 25-14640-AB'));
      expect(text, contains('Standard-Auftragsphase: Wartung'));
      expect(text, contains('1. NEUE FUNKTIONEN DER AKTUELLEN VERSION'));
      expect(text,
          contains('2. DURCHGEFÜHRTE ATTRIBUT-KONVERTIERUNGEN & WHITELISTING'));
      expect(text,
          contains('3. ZUR MANUELLEN PRÜFUNG / ERGÄNZUNG DURCH DEN MANAGER'));
      expect(text, contains('4. HANDLUNGSEMPFEHLUNGEN FÜR DEN MANAGER'));

      final masterDb = await DatabaseService.getDb();
      final masterInspections = await masterDb.query('inspections',
          where: 'jobNumber = ?', whereArgs: [audit.jobNumber]);
      expect(masterInspections.length, equals(1));
      expect(masterInspections.first['orderType'], equals('Wartung'));
    });

    test(
        'LocalDatabaseService imports legacy package, sets Wartung, and attaches LegacyMigrationAudit',
        () async {
      final report =
          await LocalDatabaseService.importAndMergePackage(legacyFixturePath);

      expect(report.totalDoorsProcessed, equals(5));
      expect(report.totalErrorsImported, equals(1));
      expect(report.hasLegacyAudit, isTrue);
      expect(report.legacyAudit!.packageVersion, equals(16));
      expect(report.legacyAudit!.targetVersion,
          equals(LocalDatabaseService.currentDatabaseVersion));

      final localDb = await LocalDatabaseService.getDb();
      final localInspections = await localDb.query('inspections',
          where: 'jobNumber = ?', whereArgs: [report.legacyAudit!.jobNumber]);
      expect(localInspections.length, equals(1));
      expect(localInspections.first['orderType'], equals('Wartung'));
    });

    test(
        'BatchMigrationService aggregates legacy audits correctly across file list',
        () async {
      final batchResult =
          await BatchMigrationService.migrateFiles([File(legacyFixturePath)]);

      expect(batchResult.compliantFilesProcessed, equals(1));
      expect(batchResult.aggregatedReport.hasLegacyAudit, isTrue);
      expect(batchResult.aggregatedReport.legacyAudits.length, equals(1));
      expect(batchResult.aggregatedReport.legacyAudits.first.jobNumber,
          equals('25-14640-AB'));
      expect(batchResult.aggregatedReport.totalDoorsProcessed, equals(5));
    });
  });
}
