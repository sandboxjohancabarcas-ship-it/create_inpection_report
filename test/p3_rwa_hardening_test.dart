import 'package:flutter_test/flutter_test.dart';
import 'package:wartungstool/models/rwa_system.dart';

void main() {
  group('P3-4: RwaSystem.fromMap null systemFunctionOK default', () {
    test('defaults systemFunctionOK to true when null in legacy DB map', () {
      final rwa = RwaSystem.fromMap({
        'id': 1,
        'projectNumber': 'P-001',
        'systemAlias': 'RWA-LEGACY-01',
        'systemType': 'elektromotorisch',
        'objectAddress': 'Altweg 1',
        'systemFunctionOK': null,
      });
      expect(rwa.systemFunctionOK, isTrue);
    });

    test('respects explicit 0/false and 1/true values for systemFunctionOK', () {
      final defective = RwaSystem.fromMap({
        'id': 2,
        'projectNumber': 'P-001',
        'systemType': 'elektromotorisch',
        'objectAddress': 'Altweg 2',
        'systemFunctionOK': 0,
      });
      expect(defective.systemFunctionOK, isFalse);

      final ok = RwaSystem.fromMap({
        'id': 3,
        'projectNumber': 'P-001',
        'systemType': 'elektromotorisch',
        'objectAddress': 'Altweg 3',
        'systemFunctionOK': 1,
      });
      expect(ok.systemFunctionOK, isTrue);
    });
  });
}
