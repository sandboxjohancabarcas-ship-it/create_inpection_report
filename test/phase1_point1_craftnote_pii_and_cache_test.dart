import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:wartungstool/models/craftnote_models.dart';

/// Phase 1 — Point 1 (C15 + H15):
/// Verifies security/build hygiene around Craftnote project cache bundling
/// and accurate parsing of real Craftnote API/cache JSON fields.
void main() {
  group('Phase 1 Point 1: Craftnote PII Bundling (C15) & Cache Parsing (H15)',
      () {
    test(
        '[P1-1.1 / C15] pubspec.yaml must NOT bundle gitignored craftnote_projects_cache.json as a release asset',
        () {
      // Description:
      // Reads pubspec.yaml and inspects all active (non-commented) asset entries
      // under the flutter section.
      //
      // Expected Result:
      // `craftnote_projects_cache.json` must NOT be declared in pubspec.yaml assets,
      // so live customer PII (names, emails, phones, billing addresses, notes) is
      // never compiled into Android APKs / Windows EXEs and clean git clones build
      // without missing-asset failures.
      final pubspecFile = File('pubspec.yaml');
      expect(pubspecFile.existsSync(), isTrue,
          reason: 'pubspec.yaml must exist in project root');

      final activeAssetLines = pubspecFile
          .readAsLinesSync()
          .map((line) => line.trim())
          .where((line) => line.startsWith('- ') && !line.startsWith('#'))
          .toList();

      final bundlesCraftnoteCache = activeAssetLines
          .any((line) => line.contains('craftnote_projects_cache.json'));

      expect(
        bundlesCraftnoteCache,
        isFalse,
        reason:
            'C15: pubspec.yaml currently bundles gitignored craftnote_projects_cache.json '
            '(11 MB of live customer PII) into compiled app assets.',
      );
    });

    test(
        '[P1-1.2 / H15] CraftnoteProject.fromJson maps real Craftnote billingName, billingEmail, and contacts[] fields',
        () {
      // Description:
      // Deserializes two realistic Craftnote project JSON payloads matching the
      // actual Craftnote API/cache schema (using `billingName`, `billingEmail`,
      // and `contacts: [{name, emails, phones}]` instead of `clientName`/`clientEmail`/`clientPhone`).
      //
      // Expected Result:
      // 1) When `billingName` and `billingEmail` are present, `clientName` and
      //    `clientEmail` resolve from them and `clientPhone` resolves from `contacts[0].phones[0]`.
      // 2) When `billingName`/`billingEmail` are omitted or empty, `clientName`,
      //    `clientEmail`, and `clientPhone` fall back to the first contact entry.
      final payloadWithBilling = <String, dynamic>{
        'id': 'proj-uuid-001',
        'name': '26-15493-AB An der Alster 45',
        'orderNumber': '26-15493-AB',
        'street': 'An der Alster 45',
        'zipcode': '20099',
        'city': 'Hamburg',
        'country': 'Deutschland',
        'billingName': 'Muster Immobilien GmbH',
        'billingEmail': 'rechnung@muster-immobilien.de',
        'contacts': [
          {
            'name': 'Erika Mustermann',
            'emails': ['erika@muster-immobilien.de'],
            'phones': ['+49 40 1234567'],
          }
        ],
        'archived': false,
      };

      final parsedWithBilling = CraftnoteProject.fromJson(payloadWithBilling);
      expect(parsedWithBilling.clientName, equals('Muster Immobilien GmbH'),
          reason: 'clientName must fall back to billingName');
      expect(parsedWithBilling.clientEmail,
          equals('rechnung@muster-immobilien.de'),
          reason: 'clientEmail must fall back to billingEmail');
      expect(parsedWithBilling.clientPhone, equals('+49 40 1234567'),
          reason: 'clientPhone must fall back to contacts[0].phones[0]');

      final payloadContactOnly = <String, dynamic>{
        'id': 'proj-uuid-002',
        'name': '26-15500-AB Kontakt-Projekt',
        'orderNumber': '26-15500-AB',
        'billingName': '',
        'billingEmail': null,
        'contacts': [
          {
            'name': 'Max Verwalter',
            'emails': ['max@verwalter.de'],
            'phones': ['+49 170 9876543'],
          }
        ],
        'archived': false,
      };

      final parsedContactOnly = CraftnoteProject.fromJson(payloadContactOnly);
      expect(parsedContactOnly.clientName, equals('Max Verwalter'),
          reason: 'clientName must fall back to contacts[0].name when billingName is empty');
      expect(parsedContactOnly.clientEmail, equals('max@verwalter.de'),
          reason: 'clientEmail must fall back to contacts[0].emails[0]');
      expect(parsedContactOnly.clientPhone, equals('+49 170 9876543'),
          reason: 'clientPhone must fall back to contacts[0].phones[0]');
    });
  });
}
