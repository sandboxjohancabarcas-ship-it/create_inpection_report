import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wartungstool/pages/door_options_manager_page.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/gate_options_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';
import 'package:wartungstool/services/window_options_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DoorOptionsService.setMockOptions({
      'doorType': {
        'options': ['?', 'T30-1 RS'],
        'default': '?'
      }
    });
    WindowOptionsService.setMockOptions({
      'windowType': {
        'options': ['?', 'DKR'],
        'default': '?'
      }
    });
    RwaOptionsService.setTestMode(true);
    GateOptionsService.setTestMode(true);
  });

  group('RwaOptionsService CRUD', () {
    test('addOption, updateOption, and removeOption work without mutating defaults', () {
      RwaOptionsService.addOption('centralType', 'D+H CPS-M');
      expect(RwaOptionsService.getOptions('centralType'), contains('D+H CPS-M'));

      final updated = RwaOptionsService.updateOption(
          'centralType', 'D+H CPS-M', 'D+H CPS-M1');
      expect(updated, isTrue);
      expect(RwaOptionsService.getOptions('centralType'), contains('D+H CPS-M1'));
      expect(RwaOptionsService.getOptions('centralType'), isNot(contains('D+H CPS-M')));

      final removed =
          RwaOptionsService.removeOption('centralType', 'D+H CPS-M1');
      expect(removed, isTrue);
      expect(RwaOptionsService.getOptions('centralType'),
          isNot(contains('D+H CPS-M1')));

      // Resetting restores clean defaults
      RwaOptionsService.resetToDefaults();
      expect(RwaOptionsService.getOptions('centralType'),
          contains('Essmann TRZ Plus 2A'));
      expect(RwaOptionsService.getOptions('centralType'),
          isNot(contains('D+H CPS-M1')));
    });
  });

  testWidgets(
      'DoorOptionsManagerPage supports viewing, adding, editing, and deleting RWA-Anlagen options',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: DoorOptionsManagerPage(initialAssetType: 'rwa')),
    );
    await tester.pumpAndSettle();

    // Verify RWA-Anlagen header, FAB, and default options
    expect(find.text('RWA-Anlagen-Stammdaten'), findsOneWidget);
    expect(find.text('Neue RWA-Option'), findsOneWidget);
    expect(find.text('RWA-Anlagen (12)'), findsOneWidget);
    expect(find.text('elektromotorisch / CO2'), findsOneWidget);

    // Switch category to Zentrale Typ
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zentrale Typ').last);
    await tester.pumpAndSettle();
    expect(find.text('Essmann TRZ Plus 2A'), findsOneWidget);

    // Add a new RWA option
    await tester.tap(find.text('Neue RWA-Option'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Test-Zentrale 9000',
    );
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(RwaOptionsService.getOptions('centralType'),
        contains('Test-Zentrale 9000'));

    // Search for the newly added option
    await tester.enterText(
      find.widgetWithText(TextField, 'Einträge durchsuchen (RWA-Anlage)'),
      'Test-Zentrale',
    );
    await tester.pumpAndSettle();
    expect(find.text('Test-Zentrale 9000'), findsOneWidget);

    // Edit the option
    await tester.tap(find.byTooltip('Bearbeiten'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Test-Zentrale 9001',
    );
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(RwaOptionsService.getOptions('centralType'),
        contains('Test-Zentrale 9001'));
    expect(find.text('Test-Zentrale 9001'), findsOneWidget);

    // Delete the option
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Löschen'));
    await tester.pumpAndSettle();
    expect(RwaOptionsService.getOptions('centralType'),
        isNot(contains('Test-Zentrale 9001')));
  });
}
