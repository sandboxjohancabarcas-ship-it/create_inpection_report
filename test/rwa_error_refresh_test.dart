import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/rwa_error_management_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    RwaOptionsService.setTestMode(true);
  });

  setUp(() async {
    await DatabaseService.clearDatabase();
    await DatabaseService.checkAndInitializeRwaCatalog(force: true);
  });

  tearDown(() async {
    await DatabaseService.closeDb();
  });

  testWidgets(
      'P0-4: RwaErrorManagementPage returns true via BackButton after adding a defect',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late int rwaId;
    late int inspId;
    late int inspRwaId;

    await tester.runAsync(() async {
      rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-P04-01',
        projectNumber: 'P-000404',
        systemType: 'elektromotorisch',
        objectAddress: 'Testweg 4',
      ));
      inspId = await DatabaseService.insertInspection({
        'clientName': 'P0-4 Kunde',
        'objectAddress': 'Testweg 4',
        'date': '07.12.2026',
        'jobNumber': '26-00404-AB',
        'assetType': 'rwa',
      });
      inspRwaId = await DatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Pending',
      });
    });

    bool? popResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                popResult = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RwaErrorManagementPage(
                      rwaSystemId: rwaId,
                      systemAlias: 'RWA-P04-01',
                      inspectionId: inspId,
                      inspectionRwaId: inspRwaId,
                      initialSettingName: 'Feuertaster',
                      isManagerMode: true,
                    ),
                  ),
                );
              },
              child: const Text('Open RWA Errors'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open RWA Errors'));
    for (int i = 0; i < 30; i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.text('Mangel erfassen').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    // Add a defect
    await tester.tap(find.text('Mangel erfassen'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Feuertaster Glas gebrochen (P0-4 Regression)',
    );
    await tester.tap(find.text('Speichern'));
    await tester.pump();
    for (int i = 0; i < 40; i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      if (find.byType(AlertDialog).evaluate().isEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.textContaining('Feuertaster Glas gebrochen').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pump(const Duration(milliseconds: 300));

    // Navigate back and verify result is `true`
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(popResult, isTrue);

    final savedErrors = await tester.runAsync(
      () => DatabaseService.getInspectionRwaErrors(inspRwaId),
    );
    expect(savedErrors, isNotNull);
    expect(savedErrors!.length, equals(1));
  });
}
