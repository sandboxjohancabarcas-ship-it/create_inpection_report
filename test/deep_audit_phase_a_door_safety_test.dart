import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/door.dart';
import 'package:wartungstool/models/door_conflict.dart';
import 'package:wartungstool/pages/DoorListPage.dart';
import 'package:wartungstool/pages/new_door_page.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/door_validator.dart';
import 'package:wartungstool/services/local_database_service.dart';

Door _baseDoor({
  int? id = 1,
  String? doorAlias = '000100-1-EG-01',
  String doorNumber = '01',
  String floor = 'EG',
  String doorType = 'MZT-1',
  int wingCount = 1,
  String closerType = 'Do TS 93',
  String closingSequenceSystem = '?',
  String escapeDoorControl = 'Nein',
  bool escapeRouteSituation = false,
  bool escapeRouteSignage = false,
  String panicFunction = 'Nein',
  bool escapeDirectionRespected = false,
}) {
  return Door(
    id: id,
    pos: 1,
    doorAlias: doorAlias,
    doorNumber: doorNumber,
    floor: floor,
    roomNumber: '101',
    roomDesignation: 'Flur',
    doorType: doorType,
    wingCount: wingCount,
    material: 'Stahlblech',
    manufacturer: 'Hörmann-St.',
    dinConfiguration: 'DIN L',
    closerType: closerType,
    closingSequenceSystem: closingSequenceSystem,
    lockDimensions: '35/92/9-20 U',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    escapeDoorControl: escapeDoorControl,
    accessControl: 'Nein',
    escapeRouteSituation: escapeRouteSituation,
    escapeRouteSignage: escapeRouteSignage,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'D-D',
    panicFunction: panicFunction,
    escapeDirectionRespected: escapeDirectionRespected,
    fullPanicStandWing: false,
    doorFunctionOK: true,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Phase A3 — Door Model & Safety Validation', () {
    test('Door.fromMap does NOT invert lintelHeightUnder1m into lintelHeightInsideOver1m', () {
      final door = Door.fromMap({
        'pos': '5',
        'doorNumber': 42,
        'floor': '1.OG',
        'wingCount': '2',
        'lintelHeightInsideOver1m': 0,
        'lintelHeightUnder1m': 1,
        'doorFunctionOK': 1,
      });

      expect(door.lintelHeightInsideOver1m, isFalse,
          reason: 'Legacy lintelHeightUnder1m means <=1m, never >1m');
      expect(door.pos, equals(5));
      expect(door.doorNumber, equals('42'));
      expect(door.wingCount, equals(2));
      expect(door.id, isNull);
      expect(door.toMap().containsKey('id'), isFalse,
          reason: 'toMap() should omit id when id == null');
    });

    test('DoorValidator.detectConflicts treats panicFunction change as safetyFlagChange', () {
      final existing = _baseDoor(panicFunction: 'B');
      final incoming = _baseDoor(panicFunction: 'Nein');

      final conflicts = DoorValidator.detectConflicts(incoming, existing);
      final panicConflict =
          conflicts.where((c) => c.fieldName == 'panicFunction').toList();

      expect(panicConflict, hasLength(1));
      expect(panicConflict.first.type, equals(DoorConflictType.safetyFlagChange));
      expect(panicConflict.first.compliance?.norm, contains('DIN EN 1125'));
      expect(panicConflict.first.resolution,
          equals(DoorResolutionAction.keepExisting));
    });

    test('DoorValidator.validateDoor fixes V01, V02, V04, V07, V09 rules and severities', () {
      // V09 & V01 must NOT trigger when panicFunction is '?' or 'Nein'
      final benignDoor = _baseDoor(
        panicFunction: '?',
        escapeDirectionRespected: false,
        escapeDoorControl: 'Nein',
        doorType: 'Forster-Standard', // contains 'rs' substring, NOT standalone RS
      );
      final benignIssues = DoorValidator.validateDoor(benignDoor);
      expect(benignIssues.any((i) => i.ruleCode == 'V01'), isFalse);
      expect(benignIssues.any((i) => i.ruleCode == 'V07'), isFalse,
          reason: '"Forster-Standard" must not falsely match Rauchschutz "RS"');
      expect(benignIssues.any((i) => i.ruleCode == 'V09'), isFalse);

      // True panic violations must emit ValidationSeverity.critical
      final criticalDoor = _baseDoor(
        panicFunction: 'B',
        escapeDoorControl: 'Nein',
        escapeDirectionRespected: false,
        wingCount: 2,
        closingSequenceSystem: '?',
        doorType: 'T30-2 RS',
      );
      final issues = DoorValidator.validateDoor(criticalDoor);
      final v01 = issues.firstWhere((i) => i.ruleCode == 'V01');
      final v04 = issues.firstWhere((i) => i.ruleCode == 'V04');
      final v07 = issues.firstWhere((i) => i.ruleCode == 'V07');
      final v09 = issues.firstWhere((i) => i.ruleCode == 'V09');

      expect(v01.severity, equals(ValidationSeverity.warning));
      expect(v04.ruleCode, equals('V04'));
      expect(v07.ruleCode, equals('V07'));
      expect(v09.severity, equals(ValidationSeverity.critical));

      // V02 emits warning when escapeDoorControl active without escapeRouteSituation
      final v02Door = _baseDoor(
        escapeDoorControl: 'DORMA',
        escapeRouteSituation: false,
      );
      final v02 = DoorValidator.validateDoor(v02Door)
          .firstWhere((i) => i.ruleCode == 'V02');
      expect(v02.severity, equals(ValidationSeverity.warning));
    });

    test('DoorValidator.findClosestOption uses proportional threshold & detectDropdownOptionConflicts checks closerType', () {
      DoorOptionsService.setMockOptions({
        'doorType': {
          'options': ['?', 'T30-1', 'T90-2 RS', 'Alurohrrahmen'],
          'default': '?',
        },
        'closerType': {
          'options': [
            {'value': '?', 'label': '?'},
            {'value': 'Do TS 93', 'label': 'Dorma TS 93'},
          ],
          'default': '?',
        },
      });

      // Short unrelated code must not falsely match T30-1
      expect(DoorValidator.findClosestOption('doorType', 'XY'), isNull);
      // Long near-typo still matches
      expect(
        DoorValidator.findClosestOption('doorType', 'Alurohrrahmn'),
        equals('Alurohrrahmen'),
      );

      final doorWithCustomCloser = _baseDoor(closerType: 'GEZE TS 5500 Custom');
      final dropdownConflicts =
          DoorValidator.detectDropdownOptionConflicts(doorWithCustomCloser);
      expect(
        dropdownConflicts.any((c) => c.fieldName == 'closerType'),
        isTrue,
        reason: 'closerType must be checked in detectDropdownOptionConflicts',
      );
      DoorOptionsService.reset();
    });
  });

  group('Phase B4 — DoorOptionsService & JSON Catalog Cleanup', () {
    tearDown(() {
      DoorOptionsService.reset();
    });

    test('DoorOptionsService updates closerType label+value, preserves Map format, updates default, skips disk write in test mode', () async {
      DoorOptionsService.setMockOptions({
        'closerType': {
          'options': [
            {'value': '?', 'label': '?'},
            {'value': 'Do TS 93', 'label': 'Dorma TS 93'},
          ],
          'default': 'Do TS 93',
        },
      });

      expect(DoorOptionsService.addOption('closerType', 'Do TS 93'), isFalse);
      expect(DoorOptionsService.addOption('closerType', 'GEZE Boxer'), isTrue);
      final addedMap = DoorOptionsService.getOptions('closerType').last;
      expect(addedMap, isA<Map>());
      expect((addedMap as Map)['value'], equals('GEZE Boxer'));
      expect(addedMap['label'], equals('GEZE Boxer'));

      expect(
        DoorOptionsService.updateOption('closerType', 'Do TS 93', 'Do TS 93G'),
        isTrue,
      );
      final updated = DoorOptionsService.getMapOptions('closerType')
          .firstWhere((m) => m['value'] == 'Do TS 93G');
      expect(updated['label'], equals('Do TS 93G'));
      expect(DoorOptionsService.getDefault('closerType'), equals('Do TS 93G'));

      expect(DoorOptionsService.removeOption('closerType', 'Do TS 93G'), isTrue);
      expect(DoorOptionsService.getDefault('closerType'), equals('?'));

      // saveOptions skips disk I/O cleanly in test mode
      expect(await DoorOptionsService.saveOptions(), isTrue);
    });

    test('DoorOptionsService.syncFromDoor includes closerType, escapeDoorControl and lintel heights', () {
      DoorOptionsService.setMockOptions({
        'closerType': {'options': [{'value': '?', 'label': '?'}], 'default': '?'},
        'escapeDoorControl': {'options': ['Nein'], 'default': 'Nein'},
        'lintelHeightInsideValue': {'options': ['?'], 'default': '?'},
        'lintelHeightOutsideValue': {'options': ['?'], 'default': '?'},
      });

      final door = _baseDoor(
        closerType: 'CustomCloser-X',
        escapeDoorControl: 'CustomControl-Y',
      ).copyWith(
        lintelHeightInsideValue: '2.5m',
        lintelHeightOutsideValue: '3.2m',
      );
      DoorOptionsService.syncFromDoor(door);

      expect(DoorOptionsService.getStringOptions('closerType'),
          contains('CustomCloser-X'));
      expect(DoorOptionsService.getStringOptions('escapeDoorControl'),
          contains('CustomControl-Y'));
      expect(DoorOptionsService.getStringOptions('lintelHeightInsideValue'),
          contains('2.5m'));
      expect(DoorOptionsService.getStringOptions('lintelHeightOutsideValue'),
          contains('3.2m'));
    });

    test('error_catalog.json has zero Window/Raffstore/RWA entries and door_options.json has no duplicate/typo', () {
      final catalogMap = json.decode(
        File('error_catalog.json').readAsStringSync(),
      ) as Map<String, dynamic>;

      final forbiddenPrefixes = RegExp(r'^(9|14|17|20)\.');
      final leakedKeys =
          catalogMap.keys.where((k) => forbiddenPrefixes.hasMatch(k)).toList();
      expect(leakedKeys, isEmpty,
          reason: 'Window (9.*, 20.*), Raffstore (14.*), and RWA (17.*) codes must be removed from error_catalog.json');
      expect(catalogMap.containsKey('0.10'), isTrue);

      final optionsMap = json.decode(
        File('door_options.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final closingSeq =
          List<String>.from(optionsMap['closingSequenceSystem']['options']);
      expect(closingSeq, isNot(contains('GSR-RF 1')));
      expect(closingSeq, contains('GSR-RF1'));

      final lockDims =
          List<String>.from(optionsMap['lockDimensions']['options']);
      expect(lockDims, isNot(contains('30/92/9/24-270Ff')));
      expect(lockDims, contains('30/92/9/24-270F'));
    });
  });

  group('Phase B4 — Door UI Safety & Date Preservation', () {
    setUp(() async {
      final db = await LocalDatabaseService.getDb();
      await db.delete('inspection_door_errors');
      await db.delete('inspection_doors');
      await db.delete('doors');
      await db.delete('inspections');
      await db.delete('craftnote_upload_queue');
    });

    testWidgets('DoorListPage prunes selection on filter change and blocks deleting locked inspections', (tester) async {
      late int lockedInspId;
      late int unlockedInspId;

      await tester.runAsync(() async {
        lockedInspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Alpha Kunde',
          'objectAddress': 'Alpha Str 1',
          'date': '2024-05-01', // Previous year -> locked
          'jobNumber': '24-11111-AB',
          'assetType': 'door',
          'isLocked': 1,
        });
        unlockedInspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Beta Kunde',
          'objectAddress': 'Beta Str 2',
          'date': '2026-06-01',
          'jobNumber': '26-22222-AB',
          'assetType': 'door',
          'isLocked': 0,
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      await tester.pumpWidget(const MaterialApp(home: DoorListPage()));
      for (int i = 0; i < 15; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
        if (find.text('Alpha Kunde').evaluate().isNotEmpty) break;
      }

      // Long-press the locked Alpha Kunde inspection card to select it
      final alphaCard = find.text('Alpha Kunde').last;
      await tester.longPress(alphaCard);
      await tester.pumpAndSettle();

      // Switch client filter to Beta Kunde -> selection must be cleared
      await tester.tap(find.widgetWithText(ChoiceChip, 'Beta Kunde'));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
      }

      // Selection mode AppBar title should be gone
      expect(find.text('1 ausgewählt'), findsNothing);

      // Even if user selects locked Alpha Kunde directly and presses Delete, it must stay in DB
      await tester.tap(find.widgetWithText(ChoiceChip, 'Alle'));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
        if (find.text('Alpha Kunde').evaluate().length >= 2) break;
      }

      await tester.longPress(find.text('Alpha Kunde').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Auswahl löschen'));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
      }

      late Map<String, dynamic>? lockedAfter;
      late Map<String, dynamic>? unlockedAfter;
      await tester.runAsync(() async {
        lockedAfter = await LocalDatabaseService.getInspectionById(lockedInspId);
        unlockedAfter =
            await LocalDatabaseService.getInspectionById(unlockedInspId);
      });
      expect(lockedAfter, isNotNull,
          reason: 'Locked inspection must never be deleted by Inspector');
      expect(unlockedAfter, isNotNull);
    });

    testWidgets('DoorInspectionForm Inspector Fehler verwalten draft path preserves German date without calling updateInspection', (tester) async {
      late int inspId;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Datum Kunde',
          'objectAddress': 'Teststr 9',
          'date': '15.03.2026', // German DD.MM.YYYY date
          'jobNumber': '26-99999-AB',
          'assetType': 'door',
          'isLocked': 0,
        });
      });

      DoorOptionsService.setMockOptions({
        'doorType': {'options': ['?', 'T30-1'], 'default': '?'},
        'wingCount': {'options': [1, 2], 'default': 1},
        'material': {'options': ['?', 'Stahlblech'], 'default': '?'},
        'manufacturer': {'options': ['?', 'Schüco'], 'default': '?'},
        'dinConfiguration': {'options': ['?', 'DIN L'], 'default': '?'},
        'closerType': {'options': [{'value': '?', 'label': '?'}], 'default': '?'},
        'closingSequenceSystem': {'options': ['?', 'Nein'], 'default': '?'},
        'lockDimensions': {'options': ['?'], 'default': '?'},
        'escapeDoorControl': {'options': ['Nein'], 'default': 'Nein'},
        'accessControl': {'options': ['Nein'], 'default': 'Nein'},
        'fittingType': {'options': ['Nein'], 'default': 'Nein'},
        'panicFunction': {'options': ['Nein'], 'default': 'Nein'},
        'approvalNumber': {'options': ['?'], 'default': '?'},
        'manufacturerNumber': {'options': ['?'], 'default': '?'},
        'lintelHeightInsideValue': {'options': ['?'], 'default': '?'},
        'lintelHeightOutsideValue': {'options': ['?'], 'default': '?'},
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: DoorInspectionForm(
          inspectionId: inspId,
          isManagerMode: false,
        ),
      ));
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      // Tap "Fehler verwalten" on unsaved draft door
      final fehlerBtn = find.text('Fehler verwalten');
      expect(fehlerBtn, findsOneWidget);
      await tester.tap(fehlerBtn);
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      late Map<String, dynamic>? inspAfter;
      await tester.runAsync(() async {
        inspAfter = await LocalDatabaseService.getInspectionById(inspId);
      });
      expect(inspAfter?['date'], equals('15.03.2026'),
          reason: 'Inspector draft path must not overwrite inspection German date');
      DoorOptionsService.reset();
    });
  });
}
