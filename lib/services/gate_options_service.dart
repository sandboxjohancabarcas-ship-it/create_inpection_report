import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' show join, dirname;
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

class GateChecklistSection {
  final String category;
  final List<String> items;

  const GateChecklistSection({
    required this.category,
    required this.items,
  });
}

/// Service to load and manage Tore (Gate) dropdown options, defaults, and checklist templates.
class GateOptionsService {
  static Map<String, dynamic> _options = {};
  static bool _loaded = false;
  static bool _isTestMode = false;

  static final Map<String, dynamic> _defaultFallbackOptions = {
    "gateCategories": {
      "options": [
        "Schiebetor",
        "Automatik-Schiebetor",
        "Kühlraumschiebetor",
        "Rolltor",
        "Roll- und Rollgittertor",
        "Schnelllauftor",
        "Sektionaltor"
      ],
      "default": "Schiebetor"
    },
    "manufacturers": {
      "options": [
        "EMS",
        "Gawron",
        "Teckentrup",
        "EFAFLEX",
        "Günther",
        "BeluTec",
        "Hörmann",
        "Novoferm"
      ],
      "default": ""
    },
    "gateTypes": {
      "options": [
        "Kühlraumschiebetor Automatik",
        "Schiebetor, Automatiktor",
        "Thermo Teck",
        "SST-L Premium",
        "BT404"
      ],
      "default": ""
    },
    "manufactureYears": {
      "options": ["1992", "2009", "2013", "2014", "2020", "2025"],
      "default": ""
    },
    "driveTypes": {
      "options": [
        "Wellenantrieb",
        "Zahnriemen",
        "Gurtband",
        "Antriebskette",
        "Federpaket mit Gurtband in Seitenprofilen"
      ],
      "default": ""
    },
    "controlTypes": {
      "options": [
        "Steuerung CS 300",
        "Automatik",
        "Totmannsteuerung",
        "Nicht auffindbar"
      ],
      "default": ""
    },
    "safetyEquipment": {
      "options": [
        "Kontaktleisten",
        "DW-System Schließkanten",
        "3D Lichtvorhang",
        "Lichtschranken",
        "Keine Druckleiste vorhanden"
      ],
      "default": ""
    },
    "optionalEquipment": {
      "options": [
        "Energiekette",
        "Tandemrollen",
        "Ampel",
        "Schlupftür"
      ],
      "default": ""
    },
    "checklists": {
      "schiebetor": [
        {
          "category": "Reinigung der Toranlagen",
          "items": [
            "Laufflächen in der Laufschiene, Rollapparate",
            "Fußboden im gesamten Torbereich",
            "Zahnstange und Getriebe"
          ]
        },
        {
          "category": "Antrieb und Elektrik",
          "items": [
            "Motor Sichtprüfung",
            "Kabel und Steckverbindung prüfen",
            "Steuerung"
          ]
        },
        {
          "category": "Funktionsprüfung",
          "items": [
            "Torblatt auf Beschädigung prüfen",
            "unteren Spalt im gesamten Torbereich prüfen",
            "Schließvorgang prüfen, ggf. Gewicht einstellen",
            "Schließgeschwindigkeit prüfen",
            "ggf. einstellen (>0,08 und <0,2 m/s)",
            "Radialdämpfer prüfen ggf. einstellen",
            "untere Führungsrolle prüfen",
            "Prüfung ggf. Nachziehen aller Befestigungen"
          ]
        },
        {
          "category": "Sicherheitseinrichtung",
          "items": ["Lichtschranken", "Kontaktleisten", "Notentriegelung"]
        },
        {
          "category": "Optionale Ausstattung / Sonstiges",
          "items": [
            "Optionale Ausstattung / Sonstiges",
            "Kennzeichnungsschild"
          ]
        }
      ],
      "rolltor": [
        {
          "category": "Torpanzer & Führung",
          "items": [
            "Lamellen, Profile, Gitter",
            "Seitenarretierung innen",
            "Befestigung des Panzers an der Welle",
            "Befestigung und Zustand der Konsolen",
            "Führungsschienen",
            "Führungsschienen-Gleitprofil",
            "Wickelwelle, Lagerung",
            "Sturmhaken, Sturmrollen",
            "Schlupftür, Verriegelung mit Antrieb"
          ]
        },
        {
          "category": "Antrieb & Elektrik",
          "items": [
            "Befestigung von Antrieb und Konsole",
            "Dichtheit des Getriebes",
            "Schmiermittelstand",
            "Bremswirkung",
            "Zustand der Elektrik",
            "Antriebskette",
            "Kettenradschutz"
          ]
        },
        {
          "category": "Steuerung",
          "items": [
            "Endschalter",
            "Notendschalter",
            "Motorschutzschalter",
            "Drucktaster, Schlüsselschalter",
            "Fernsteuerung mit Notabschaltung"
          ]
        },
        {
          "category": "Sicherheitseinrichtungen & Kraftmessung",
          "items": [
            "Kontaktleisten, DW-System Schließkanten",
            "Einzugssicherung",
            "Kraftbegrenzung Hubbewegung",
            "Totmannsteuerung",
            "Fangvorrichtung",
            "Befestigungen",
            "Sperrorgane (Klinken)",
            "Reibbeläge",
            "Federwelle",
            "Kraftmessung ASR 1.7"
          ]
        }
      ],
      "sektionaltor": [
        {
          "category": "Sektionen / Flügel",
          "items": [
            "Sektionen, Füllung",
            "Versatz der Sektionen",
            "Verbindungen Scharniere",
            "Dichtungen",
            "Aufhängung der Flügel",
            "Laufrollen, Rollapparate, Konsolen",
            "Führungsschienen",
            "Schlupftür, Verriegelung",
            "Dichtprofil-Bodensektion",
            "Dichtprofil-Topsektion"
          ]
        },
        {
          "category": "Antrieb",
          "items": [
            "Befestigung von Antrieb und Konsole",
            "Dichtheit des Getriebes",
            "Bremswirkung",
            "Zustand der Elektrik, Spiralkabel",
            "Antriebskette, Kettenschutz",
            "Rutschkupplung",
            "Torsionsfederwelle und Konsole",
            "Tragseile"
          ]
        },
        {
          "category": "Steuerung",
          "items": [
            "Endschalter",
            "Notendschalter",
            "Motorschutzschalter",
            "Drucktaster, Schlüsselschalter",
            "Notabschaltung"
          ]
        },
        {
          "category": "Sicherheitseinrichtungen",
          "items": [
            "Kontaktleisten, DW-System Schließkanten",
            "Einzugssicherung Lichtschranke",
            "Kraftbegrenzung Hubbewegung",
            "Totmannsteuerung",
            "Lichtschranken",
            "Ampel",
            "Fangvorrichtung, Federbruchsicherung",
            "Sperrorgane (Klinken, Rasten)",
            "Schlaffseilschalter",
            "Kraftmessung nach ASR A1.7"
          ]
        }
      ]
    }
  };

  static dynamic _deepCopy(dynamic value) {
    if (value is Map) {
      final copy = <String, dynamic>{};
      value.forEach((k, v) => copy[k.toString()] = _deepCopy(v));
      return copy;
    }
    if (value is List) {
      return value.map(_deepCopy).toList();
    }
    return value;
  }

  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    await load();
  }

  static Future<void> loadOptions() => ensureLoaded();

  static Future<void> load() async {
    if (_isTestMode) return;
    try {
      final dbPath = await getDatabasesPath();
      final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));

      if (kDebugMode) {
        final tempFile =
            File(join(externalDir.path, 'temp_gate_properties.json'));
        if (await tempFile.exists()) {
          final content = await tempFile.readAsString();
          _options = json.decode(content) as Map<String, dynamic>;
          _mergeFallbackDefaults(addMissingKeysOnly: true);
          _loaded = true;
          return;
        }
      }

      if (!kDebugMode) {
        final externalFile =
            File(join(externalDir.path, 'gate_options.json'));
        if (await externalFile.exists()) {
          final content = await externalFile.readAsString();
          _options = json.decode(content) as Map<String, dynamic>;
          _mergeFallbackDefaults(addMissingKeysOnly: true);
          _loaded = true;
          return;
        }
      }

      final projectFile =
          File(join(Directory.current.path, 'gate_options.json'));
      if (await projectFile.exists()) {
        final content = await projectFile.readAsString();
        _options = json.decode(content) as Map<String, dynamic>;
        _mergeFallbackDefaults();
        _loaded = true;
        return;
      }
    } catch (e) {
      debugPrint('[GateOptions] Error loading external options: $e');
    }

    try {
      final content = await rootBundle.loadString('gate_options.json');
      _options = json.decode(content) as Map<String, dynamic>;
      _mergeFallbackDefaults();
      _loaded = true;
      return;
    } catch (_) {}

    _options = _deepCopy(_defaultFallbackOptions) as Map<String, dynamic>;
    _loaded = true;
  }

  static void _mergeFallbackDefaults({bool addMissingKeysOnly = false}) {
    _defaultFallbackOptions.forEach((key, defaultVal) {
      if (!_options.containsKey(key)) {
        _options[key] = _deepCopy(defaultVal);
      } else if (!addMissingKeysOnly && key != 'checklists') {
        final currentEntry = _options[key];
        if (currentEntry is Map && defaultVal is Map) {
          final defaultOpts = defaultVal['options'];
          final currentOpts = currentEntry['options'];
          if (defaultOpts is List && currentOpts is List) {
            final existingSet =
                currentOpts.map((e) => e.toString().toLowerCase()).toSet();
            for (final dOpt in defaultOpts) {
              if (!existingSet.contains(dOpt.toString().toLowerCase())) {
                currentOpts.add(dOpt);
              }
            }
          }
        }
      }
    });
  }

  static void setTestMode(bool enabled, [Map<String, dynamic>? customOptions]) {
    _isTestMode = enabled;
    if (enabled) {
      _options = customOptions != null
          ? _deepCopy(customOptions) as Map<String, dynamic>
          : _deepCopy(_defaultFallbackOptions) as Map<String, dynamic>;
      _loaded = true;
    } else {
      _loaded = false;
    }
  }

  static List<String> getOptions(String fieldName) {
    if (!_loaded && !_isTestMode) {
      load();
    }
    final fieldData = _options[fieldName];
    if (fieldData is List) {
      return fieldData.map((e) => e.toString()).toList();
    }
    if (fieldData is Map && fieldData['options'] is List) {
      return (fieldData['options'] as List).map((e) => e.toString()).toList();
    }
    final fallback = _defaultFallbackOptions[fieldName];
    if (fallback is List) {
      return fallback.map((e) => e.toString()).toList();
    }
    if (fallback is Map && fallback['options'] is List) {
      return (fallback['options'] as List).map((e) => e.toString()).toList();
    }
    return [];
  }

  static String getDefault(String fieldName) {
    if (!_loaded && !_isTestMode) {
      load();
    }
    final fieldData = _options[fieldName];
    if (fieldData is Map && fieldData['default'] != null) {
      return fieldData['default'].toString();
    }
    final fallback = _defaultFallbackOptions[fieldName];
    if (fallback is Map && fallback['default'] != null) {
      return fallback['default'].toString();
    }
    return '';
  }

  /// Returns structured checklist sections for the given templateType ('schiebetor' | 'rolltor' | 'sektionaltor').
  static List<GateChecklistSection> getChecklistSections(String templateType) {
    if (!_loaded && !_isTestMode) {
      load();
    }
    final key = _normalizeTemplateKey(templateType);
    final checklists =
        (_options['checklists'] ?? _defaultFallbackOptions['checklists'])
            as Map<String, dynamic>?;
    final rawList = (checklists?[key] ??
        (_defaultFallbackOptions['checklists'] as Map<String, dynamic>)[key]) as List?;
    if (rawList == null) return [];

    return rawList.map((entry) {
      final m = entry as Map;
      final cat = m['category']?.toString() ?? 'Einrichtung';
      final items = (m['items'] as List? ?? []).map((e) => e.toString()).toList();
      return GateChecklistSection(category: cat, items: items);
    }).toList();
  }

  /// Returns a flat list of checklist item names for the given templateType.
  static List<String> getChecklistItemNames(String templateType) {
    final sections = getChecklistSections(templateType);
    return [
      for (final s in sections) ...s.items,
    ];
  }

  static String _normalizeTemplateKey(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.contains('schiebe') || lower.contains('kühlraum')) {
      return 'schiebetor';
    }
    if (lower.contains('roll') || lower.contains('schnelllauf')) {
      return 'rolltor';
    }
    return 'sektionaltor';
  }

  static void addOption(String key, String value) {
    final val = value.trim();
    if (val.isEmpty) return;

    if (!_loaded || _options.isEmpty) {
      _options = _deepCopy(_defaultFallbackOptions) as Map<String, dynamic>;
      _loaded = true;
    }

    if (!_options.containsKey(key)) {
      _options[key] = {
        "options": <String>[val],
        "default": val,
      };
      return;
    }

    final entry = _options[key];
    if (entry is Map) {
      final List<dynamic> currentList = List.from(entry['options'] ?? []);
      final exists = currentList
          .any((e) => e.toString().trim().toLowerCase() == val.toLowerCase());
      if (!exists) {
        currentList.add(val);
        entry['options'] = currentList;
      }
    } else if (entry is List) {
      final exists = entry
          .any((e) => e.toString().trim().toLowerCase() == val.toLowerCase());
      if (!exists) {
        entry.add(val);
      }
    }
  }

  static bool updateOption(String key, String oldValue, String newValue) {
    final oldVal = oldValue.trim();
    final newVal = newValue.trim();
    if (newVal.isEmpty || !_options.containsKey(key)) return false;

    final entry = _options[key];
    if (entry is Map && entry['options'] is List) {
      final List<dynamic> currentList = List.from(entry['options'] as List);
      int index = -1;
      for (int i = 0; i < currentList.length; i++) {
        if (currentList[i].toString().trim().toLowerCase() ==
            oldVal.toLowerCase()) {
          index = i;
          break;
        }
      }
      if (index != -1) {
        currentList[index] = newVal;
        entry['options'] = currentList;
        if (entry['default']?.toString().trim().toLowerCase() ==
            oldVal.toLowerCase()) {
          entry['default'] = newVal;
        }
        return true;
      }
    } else if (entry is List) {
      for (int i = 0; i < entry.length; i++) {
        if (entry[i].toString().trim().toLowerCase() == oldVal.toLowerCase()) {
          entry[i] = newVal;
          return true;
        }
      }
    }
    return false;
  }

  static bool removeOption(String key, String value) {
    final val = value.trim();
    if (val.isEmpty || !_options.containsKey(key)) return false;

    final entry = _options[key];
    if (entry is Map && entry['options'] is List) {
      final List<dynamic> currentList = List.from(entry['options'] as List);
      final beforeLength = currentList.length;
      currentList.removeWhere(
          (e) => e.toString().trim().toLowerCase() == val.toLowerCase());
      if (currentList.length < beforeLength) {
        entry['options'] = currentList;
        return true;
      }
    } else if (entry is List) {
      final beforeLength = entry.length;
      entry.removeWhere(
          (e) => e.toString().trim().toLowerCase() == val.toLowerCase());
      return entry.length < beforeLength;
    }
    return false;
  }

  static Future<void> addCustomOption(String fieldName, String value) async {
    final cleanValue = value.trim();
    if (cleanValue.isEmpty) return;
    final before = getOptions(fieldName).length;
    addOption(fieldName, cleanValue);
    if (getOptions(fieldName).length != before) {
      await saveOptions();
    }
  }

  static Future<void> saveOptions() async {
    if (_isTestMode) return;
    try {
      final dbPath = await getDatabasesPath();
      final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));
      if (!await externalDir.exists()) {
        await externalDir.create(recursive: true);
      }

      final fileName =
          kDebugMode ? 'temp_gate_properties.json' : 'gate_options.json';
      final file = File(join(externalDir.path, fileName));
      await file.writeAsString(const JsonEncoder.withIndent('  ').convert(_options));
    } catch (e) {
      debugPrint('[GateOptions] Error saving options: $e');
    }
  }

  static void resetToDefaults() {
    _options = _deepCopy(_defaultFallbackOptions) as Map<String, dynamic>;
    _loaded = true;
  }

  static Map<String, dynamic> get allOptions => Map.unmodifiable(_options);
}
