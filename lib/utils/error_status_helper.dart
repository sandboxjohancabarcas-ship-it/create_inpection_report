import 'dart:convert';
import 'dart:typed_data';

/// Shared helper for consistent defect resolution status, advisory notice
/// ("Hinweis") classification, and safe base64 photo decoding across
/// Doors, Windows, and RWA modules.
class ErrorStatusHelper {
  /// Canonical lowercase status strings considered resolved across SQL & Dart.
  static const List<String> resolvedStatusesLower = [
    'resolved',
    'gelöst',
    'geloest',
    'behoben',
    'beholfen',
    'erledigt',
  ];

  /// SQL `IN (...)` literal matching all resolved status variants (lowercase).
  static const String resolvedSqlInClause =
      "('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt')";

  static bool isResolved(String? status) {
    final normalized = (status ?? '').trim().toLowerCase();
    return resolvedStatusesLower.contains(normalized);
  }

  static bool isInProgress(String? status) {
    final normalized = (status ?? '').trim().toLowerCase();
    return normalized == 'in progress' ||
        normalized == 'in_progress' ||
        normalized == 'in bearbeitung';
  }

  static bool isOpen(String? status) {
    return !isResolved(status) && !isInProgress(status);
  }

  /// Returns `true` when an asset's junction status represents a completed/inspected
  /// check across Doors, Windows, and RWA modules.
  static bool isAssetProcessed(String? status) {
    final s = (status ?? '').trim().toLowerCase();
    return s == 'inspected' ||
        s == 'geprüft' ||
        s == 'geprueft' ||
        s == 'completed' ||
        s == 'passed' ||
        s == 'failed' ||
        s == 'done' ||
        s == 'bearbeitet' ||
        s == 'defects' ||
        s == 'haserrors' ||
        s == 'ok' ||
        s == 'in ordnung' ||
        s == 'mängel' ||
        s == 'maengel';
  }

  /// Normalizes any severity string (English/German/legacy) to canonical
  /// lowercase values: `'low'`, `'medium'`, `'high'`, `'critical'`
  /// (or `'Hinweis'` when [allowHinweis] is `true`).
  static String normalizeSeverity(String? raw, {bool allowHinweis = false}) {
    final s = (raw ?? '').trim().toLowerCase();
    switch (s) {
      case 'low':
      case 'niedrig':
      case 'minor':
      case 'gering':
        return 'low';
      case 'medium':
      case 'mittel':
      case 'mangel':
      case 'moderate':
        return 'medium';
      case 'high':
      case 'hoch':
      case 'major':
        return 'high';
      case 'critical':
      case 'kritisch':
      case 'gefahr':
        return 'critical';
      case 'hinweis':
      case 'notice':
        return allowHinweis ? 'Hinweis' : 'low';
      default:
        return 'medium';
    }
  }

  /// Returns `true` when an error/defect entry represents an informational
  /// advisory notice ("Hinweis" / "Empfehlung") rather than a blocking defect.
  static bool isNotice({
    String? errorCode,
    String? severity,
    String? category,
    String? description,
    String? notes,
    String? assetType,
  }) {
    final c = (errorCode ?? '').trim().toLowerCase();
    final s = (severity ?? '').trim().toLowerCase();
    final cat = (category ?? '').trim().toLowerCase();
    final d = (description ?? '').trim().toLowerCase();
    final n = (notes ?? '').trim().toLowerCase();
    final at = (assetType ?? '').trim().toLowerCase();

    // Holzfenster advisory notices 20.1–20.13 in window_error_catalog.json
    bool isHolzfensterNotice = false;
    if (at == 'window' && c.startsWith('20.')) {
      final suffix = int.tryParse(c.substring(3));
      if (suffix != null && suffix >= 1 && suffix <= 13) {
        isHolzfensterNotice = true;
      }
    }

    return isHolzfensterNotice ||
        s == 'hinweis' ||
        s == 'notice' ||
        cat == 'hinweis' ||
        cat.contains('hinweis') ||
        cat.contains('anmerkung') ||
        cat == 'empfehlung' ||
        c.startsWith('hinweis') ||
        c.startsWith('0.') ||
        c.startsWith('h-') ||
        d.startsWith('hinweis') ||
        n.contains('[hinweis]');
  }

  /// Strips optional `timestamp#` and `data:image/...;base64,` prefixes and
  /// decodes a base64 photo string safely, returning `null` on invalid data
  /// instead of throwing [FormatException].
  static Uint8List? tryDecodePhotoBase64(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;

    // Strip optional timestamp# prefix (e.g. "20261209_101500#<base64>")
    final hashIdx = cleaned.indexOf('#');
    if (hashIdx >= 0 && hashIdx < 64) {
      cleaned = cleaned.substring(hashIdx + 1).trim();
    }

    // Strip optional data URI prefix ("data:image/jpeg;base64,<payload>")
    final commaIdx = cleaned.indexOf(',');
    if (commaIdx >= 0 &&
        cleaned.substring(0, commaIdx).toLowerCase().contains('base64')) {
      cleaned = cleaned.substring(commaIdx + 1).trim();
    }

    if (cleaned.isEmpty) return null;
    try {
      final compact = cleaned.replaceAll(RegExp(r'\s+'), '');
      return base64Decode(base64.normalize(compact));
    } catch (_) {
      return null;
    }
  }
}
