import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/local_database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('ExcelDataImporter Service Tests', () {
    setUp(() async {
      final db = await DatabaseService.getDb();
      await db.delete('inspections');
      await db.delete('doors');
      await db.delete('inspection_doors');
      await db.delete('inspection_door_errors');
      await db.delete('error_catalog');

      try {
        final localDb = await LocalDatabaseService.getDb();
        await localDb.delete('inspections');
        await localDb.delete('doors');
        await localDb.delete('inspection_doors');
        await localDb.delete('inspection_door_errors');
        await localDb.delete('error_catalog');
      } catch (_) {}
    });

    test(
        'Door.generateAlias generates distinct aliases when floor differs for same doorNumber',
        () {
      final egAlias = Door.generateAlias(
          projectNumber: 'P-100', pos: 1, floor: 'EG', doorNumber: '1');
      final ogAlias = Door.generateAlias(
          projectNumber: 'P-100', pos: 2, floor: '1.OG', doorNumber: '1');

      expect(egAlias, isNot(equals(ogAlias)));
      expect(egAlias, contains('EG'));
      expect(ogAlias, contains('1.OG'));
    });

    test(
        'Inserting doors with same doorNumber on different floors preserves both records',
        () async {
      final egDoor = Door(
        id: null,
        pos: 1,
        doorAlias: Door.generateAlias(
            projectNumber: 'P-100', pos: 1, floor: 'EG', doorNumber: '1'),
        doorNumber: '1',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Dorma',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: false,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: '',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: false,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: true,
      );

      final ogDoor = Door(
        id: null,
        pos: 2,
        doorAlias: Door.generateAlias(
            projectNumber: 'P-100', pos: 2, floor: '1.OG', doorNumber: '1'),
        doorNumber: '1',
        floor: '1.OG',
        roomNumber: '201',
        roomDesignation: 'Büro',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Dorma',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: false,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: '',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: false,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: true,
      );

      await DatabaseService.insertDoor(egDoor);
      await DatabaseService.insertDoor(ogDoor);

      final allDoors = await DatabaseService.getAllDoors();
      expect(allDoors.length, equals(2),
          reason: 'Both EG and 1.OG doors should exist without overwriting');
    });

    test('searchInspections matches inspections by doorAlias', () async {
      final doorId = await DatabaseService.insertDoor(Door(
        id: null,
        pos: 1,
        doorAlias: 'SPRIN-BIL40-UG-45',
        doorNumber: '45',
        floor: 'UG',
        roomNumber: '001',
        roomDesignation: 'Keller',
        doorType: 'T30',
        wingCount: 1,
        material: 'Stahl',
        manufacturer: 'Dorma',
        dinConfiguration: 'DIN L',
        closerType: 'TS93',
        closingSequenceSystem: '',
        lockDimensions: '',
        closerOnHingeSide: false,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: '',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: false,
        fittingType: '',
        panicFunction: '',
        escapeDirectionRespected: false,
        fullPanicStandWing: false,
        doorFunctionOK: true,
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Sprinkenhof',
        'objectAddress': 'Billstraße 40',
        'date': '2025-05-10',
        'jobNumber': '25-999-AB',
      });

      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Passed',
        'notes': 'Test',
      });

      final results =
          await DatabaseService.searchInspections('SPRIN-BIL40-UG-45');
      expect(results.length, equals(1));
      expect(results.first['inspectionId'], equals(inspId));
    });

    test('_sanitizeDoorNumber filters out summary and footer text', () {
      final sanitized =
          ExcelDataImporter.sanitizeDoorNumberForTest('Gesamtzahl Türen: 45');
      expect(sanitized.startsWith('TÜR-'), isTrue);
    });

    test('formatNotesForTest cleans and formats raw Excel notes properly', () {
      final rawInput =
          "  Tür schließt schwer.\r\n   Schließblech nachstellen.  \r\n\r\n\r\nDichtung defekt.  ";
      final formatted = ExcelDataImporter.formatNotesForTest(rawInput);
      expect(
          formatted,
          equals(
              "Tür schließt schwer.\nSchließblech nachstellen.\n\nDichtung defekt."));
    });

    test(
        'Importing Hammerbrookstraße file provides clear discrepancy explanation for Schlossabmessungen',
        () async {
      var file = File(
          r'test/test_data/Türen/26-14640-AB P-000331 Hammerbrookstraße 63-65, Türliste Mängelbeseitigung.xlsm');
      if (!file.existsSync()) {
        file = File(
            r'test/test_data/Türen/26-14640-AB P-000331 Hammerbrookstraße_63-65_20097_Hamburg.xlsm');
      }
      if (!file.existsSync()) {
        fail('Test file not found: ${file.path}');
      }

      await DatabaseService.checkAndInitializeCatalog();
      final result = await ExcelDataImporter.importFromFile(file);

      print(
          'Hammerbrookstraße door conflicts count: ${result.doorConflicts.length}');
      for (final conflict in result.doorConflicts) {
        print(
            'Conflict: Door=${conflict.incomingDoor.doorAlias} (${conflict.incomingDoor.doorNumber}), Type=${conflict.type}, Field=${conflict.fieldName} (${conflict.fieldLabel}), Incoming="${conflict.incomingValue}", Existing/Standard="${conflict.existingValue}", Message=${conflict.message}');
      }

      final lockConflicts = result.doorConflicts
          .where((c) => c.fieldName == 'lockDimensions')
          .toList();
      expect(lockConflicts, isNotEmpty,
          reason:
              'Custom lock format 65/72/9/24x235/FR differs from catalog 65/72/9/24-235FR');

      final firstLockConflict = lockConflicts.first;
      expect(firstLockConflict.incomingValue, equals('65/72/9/24x235/FR'));
      expect(firstLockConflict.existingValue, equals('65/72/9/24-235FR'));
      expect(firstLockConflict.message,
          contains('Standardwert im Katalog ist: "65/72/9/24-235FR"'));
      expect(firstLockConflict.message, contains('65/72/9/24x235/FR'));
      expect(firstLockConflict.message, contains('Türlisten'));
    });
  });
}
