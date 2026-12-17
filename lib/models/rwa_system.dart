class RwaSystem {
  final int? id;
  final String?
      systemAlias; // e.g. "Anlage 1 - M-PIC-Ost", physical barcode or assigned alias
  final String?
      provisionalAlias; // Auto-generated alias: RWA-[ProjectNumber]-[Number]
  final String projectNumber;
  final String
      systemType; // "elektromotorisch / CO2", "CO2", "elektromotorisch", etc.
  final String objectAddress; // e.g. "Hohe-Schar-Str. 36, 21107 Hamburg"
  final String building; // e.g. "Gebäude G", "Gebäude C"
  final String floor; // e.g. "Dach", "EG", "1.OG"
  final String room; // e.g. "Treppenhaus 2", "Town Hall", "Lubes-Blending"
  final String centralType; // Zentrale Fabrikat / Typ
  final String fireButtonSpec; // Feuertaster Spezifikation / Anzahl
  final String smokeDetectorSpec; // Rauch/Wärmemelder Spezifikation
  final String actuatorSpec; // Antriebe Spezifikation
  final String ventilationButtonSpec; // Lüftungstaster Spezifikation
  final String emergencyPowerSpec; // Notstrombatterie Spezifikation
  final String co2BottleSpec; // CO2- Flaschen Spezifikation
  final String thermalBottleSpec; // Thermoflasche Spezifikation
  final String rwaFlapSpec; // RWA-Klappen Spezifikation
  final String ventilationFlapSpec; // Lüftungsklappen Spezifikation
  final String damperSpec; // Dämpfer Spezifikation
  final bool systemFunctionOK; // Anlage in Ordnung (Gesamtstatus)
  final String notes;

  RwaSystem({
    this.id,
    this.systemAlias,
    this.provisionalAlias,
    required this.projectNumber,
    required this.systemType,
    required this.objectAddress,
    this.building = '',
    this.floor = '',
    this.room = '',
    this.centralType = '',
    this.fireButtonSpec = '',
    this.smokeDetectorSpec = '',
    this.actuatorSpec = '',
    this.ventilationButtonSpec = '',
    this.emergencyPowerSpec = '',
    this.co2BottleSpec = '',
    this.thermalBottleSpec = '',
    this.rwaFlapSpec = '',
    this.ventilationFlapSpec = '',
    this.damperSpec = '',
    this.systemFunctionOK = true,
    this.notes = '',
  });

  RwaSystem copyWith({
    int? id,
    String? systemAlias,
    String? provisionalAlias,
    String? projectNumber,
    String? systemType,
    String? objectAddress,
    String? building,
    String? floor,
    String? room,
    String? centralType,
    String? fireButtonSpec,
    String? smokeDetectorSpec,
    String? actuatorSpec,
    String? ventilationButtonSpec,
    String? emergencyPowerSpec,
    String? co2BottleSpec,
    String? thermalBottleSpec,
    String? rwaFlapSpec,
    String? ventilationFlapSpec,
    String? damperSpec,
    bool? systemFunctionOK,
    String? notes,
  }) {
    return RwaSystem(
      id: id ?? this.id,
      systemAlias: systemAlias ?? this.systemAlias,
      provisionalAlias: provisionalAlias ?? this.provisionalAlias,
      projectNumber: projectNumber ?? this.projectNumber,
      systemType: systemType ?? this.systemType,
      objectAddress: objectAddress ?? this.objectAddress,
      building: building ?? this.building,
      floor: floor ?? this.floor,
      room: room ?? this.room,
      centralType: centralType ?? this.centralType,
      fireButtonSpec: fireButtonSpec ?? this.fireButtonSpec,
      smokeDetectorSpec: smokeDetectorSpec ?? this.smokeDetectorSpec,
      actuatorSpec: actuatorSpec ?? this.actuatorSpec,
      ventilationButtonSpec:
          ventilationButtonSpec ?? this.ventilationButtonSpec,
      emergencyPowerSpec: emergencyPowerSpec ?? this.emergencyPowerSpec,
      co2BottleSpec: co2BottleSpec ?? this.co2BottleSpec,
      thermalBottleSpec: thermalBottleSpec ?? this.thermalBottleSpec,
      rwaFlapSpec: rwaFlapSpec ?? this.rwaFlapSpec,
      ventilationFlapSpec: ventilationFlapSpec ?? this.ventilationFlapSpec,
      damperSpec: damperSpec ?? this.damperSpec,
      systemFunctionOK: systemFunctionOK ?? this.systemFunctionOK,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'systemAlias': systemAlias,
        'provisionalAlias': provisionalAlias,
        'projectNumber': projectNumber,
        'systemType': systemType,
        'objectAddress': objectAddress,
        'building': building,
        'floor': floor,
        'room': room,
        'centralType': centralType,
        'fireButtonSpec': fireButtonSpec,
        'smokeDetectorSpec': smokeDetectorSpec,
        'actuatorSpec': actuatorSpec,
        'ventilationButtonSpec': ventilationButtonSpec,
        'emergencyPowerSpec': emergencyPowerSpec,
        'co2BottleSpec': co2BottleSpec,
        'thermalBottleSpec': thermalBottleSpec,
        'rwaFlapSpec': rwaFlapSpec,
        'ventilationFlapSpec': ventilationFlapSpec,
        'damperSpec': damperSpec,
        'systemFunctionOK': systemFunctionOK ? 1 : 0,
        'notes': notes,
      };

  static int? _parseNullableInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString().trim());
  }

  static String _asStr(dynamic val) => val == null ? '' : val.toString();

  static String? _asNullableStr(dynamic val) {
    if (val == null) return null;
    final s = val.toString();
    return s;
  }

  factory RwaSystem.fromMap(Map<String, dynamic> map) => RwaSystem(
        id: _parseNullableInt(map['id']),
        systemAlias: _asNullableStr(map['systemAlias']),
        provisionalAlias: _asNullableStr(map['provisionalAlias']),
        projectNumber: _asStr(map['projectNumber']),
        systemType: _asStr(map['systemType']),
        objectAddress: _asStr(map['objectAddress']),
        building: _asStr(map['building']),
        floor: _asStr(map['floor']),
        room: _asStr(map['room']),
        centralType: _asStr(map['centralType']),
        fireButtonSpec: _asStr(map['fireButtonSpec']),
        smokeDetectorSpec: _asStr(map['smokeDetectorSpec']),
        actuatorSpec: _asStr(map['actuatorSpec']),
        ventilationButtonSpec: _asStr(map['ventilationButtonSpec']),
        emergencyPowerSpec: _asStr(map['emergencyPowerSpec']),
        co2BottleSpec: _asStr(map['co2BottleSpec']),
        thermalBottleSpec: _asStr(map['thermalBottleSpec']),
        rwaFlapSpec: _asStr(map['rwaFlapSpec']),
        ventilationFlapSpec: _asStr(map['ventilationFlapSpec']),
        damperSpec: _asStr(map['damperSpec']),
        systemFunctionOK: map['systemFunctionOK'] == null
            ? true
            : (map['systemFunctionOK'] == 1 ||
                map['systemFunctionOK'] == true ||
                map['systemFunctionOK'] == '1' ||
                map['systemFunctionOK']?.toString().toLowerCase() == 'true'),
        notes: _asStr(map['notes']),
      );

  String get effectiveAlias {
    final sys = systemAlias?.trim() ?? '';
    if (sys.isNotEmpty) return sys;
    final prov = provisionalAlias?.trim() ?? '';
    if (prov.isNotEmpty) return prov;
    return id != null ? 'RWA-$id' : 'RWA';
  }

  String get displayAlias => effectiveAlias;

  /// Generates a clean, stable provisional alias for an RWA system from
  /// non-changing asset parameters:
  /// `[ProjektNr]-[StraßeHausNr]-[Gebäude]-[Geschoss]-[Raum]`
  ///
  /// - Uses only the Project Number (dropping `P-`), never the Auftragsnummer (`...-AB`).
  /// - Always includes the compacted street + house number when [objectAddress] is provided.
  /// - Never adds `RWA` or `Kunde`.
  /// - Example: `000623-Deichstr21`, `000893-HoheScharStr36-G-MPICOst`.
  static String generateAlias({
    String projectNumber = '',
    String objectAddress = '',
    String building = '',
    String floor = '',
    String room = '',
  }) {
    final projPart = cleanProjectNumber(projectNumber);
    final addrPart = cleanAddressToken(objectAddress);
    final buildingPart = cleanBuildingToken(building);
    final floorPart = cleanAliasToken(floor);
    final roomPart = cleanRoomToken(room);

    final parts = <String>[];
    if (projPart.isNotEmpty) parts.add(projPart);
    if (addrPart.isNotEmpty) parts.add(addrPart);
    if (buildingPart.isNotEmpty) parts.add(buildingPart);
    if (floorPart.isNotEmpty) parts.add(floorPart);
    if (roomPart.isNotEmpty) parts.add(roomPart);

    return parts.join('-');
  }

  /// Extracts and cleans the project number (dropping leading `P-`), e.g.
  /// `"P-000893"` -> `"000893"`, `"26-14517-AB P-000893"` -> `"000893"`,
  /// `"P-0000623"` -> `"000623"`.
  /// Never returns an Auftragsnummer containing `AB`.
  static String cleanProjectNumber(String rawProj) {
    String trimmed = rawProj.trim();
    if (trimmed.isEmpty) return '';

    final pMatch =
        RegExp(r'\bP-(\d+)\b', caseSensitive: false).firstMatch(trimmed);
    if (pMatch != null) {
      String digits = pMatch.group(1)!;
      // Normalize accidental extra leading zeros (e.g. P-0000623 -> 000623)
      while (digits.length > 6 && digits.startsWith('0')) {
        digits = digits.substring(1);
      }
      return digits;
    }

    // Never treat an Auftragsnummer (e.g. 26-14517-AB) as a project number
    if (RegExp(r'\b\d{2}-\d+.*AB\b', caseSensitive: false).hasMatch(trimmed) ||
        trimmed.toUpperCase().endsWith('-AB')) {
      return '';
    }

    if (trimmed.toLowerCase().startsWith('p-')) {
      trimmed = trimmed.substring(2).trim();
    }
    final cleaned = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    if (cleaned.isEmpty || cleaned.toUpperCase() == 'RWA') {
      return '';
    }
    return cleaned;
  }

  /// Extracts a compact street + house number token from [rawAddress], e.g.
  /// `"Deichstraße 21, 20457 Hamburg"` -> `"Deichstr21"`,
  /// `"PAE-Labor, Gebäude \"G\"...\nHohe-Schar-Str. 36, 21107 Hamburg"` -> `"HoheScharStr36"`.
  static String cleanAddressToken(String rawAddress) {
    final lines = rawAddress
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';

    final streetIndicator = RegExp(
      r'(str\.|straße|strasse|weg|allee|platz|damm|ring|gasse|chaussee|kamp|stieg|ufer|berg|hof|twiete|brücke|tor)\b|,\s*\d{5}\b',
      caseSensitive: false,
    );

    String chosen = lines.first;
    for (final line in lines) {
      if (streetIndicator.hasMatch(line)) {
        chosen = line;
      }
    }

    // Strip postal code & city (e.g. ", 20457 Hamburg" or ", Hamburg")
    chosen = chosen.replaceFirst(RegExp(r',\s*\d{5}.*$'), '');
    if (chosen.contains(',')) {
      final beforeComma = chosen.split(',').first.trim();
      if (RegExp(r'\d').hasMatch(beforeComma)) {
        chosen = beforeComma;
      }
    }

    // Abbreviate common German street suffixes cleanly
    chosen = chosen.replaceAllMapped(
      RegExp(r'stra(?:ß|ss)e', caseSensitive: false),
      (m) {
        final text = m.group(0)!;
        return text.startsWith('S') ? 'Str' : 'str';
      },
    );
    chosen = chosen.replaceAllMapped(
      RegExp(r'[-\s]+str\.?(?=\s|\d|$)', caseSensitive: false),
      (_) => 'Str',
    );

    return chosen
        .replaceAll(RegExp(r'[\s.\-\"' "'" ']+'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß]'), '');
  }

  /// Cleans building label, stripping redundant "Gebäude" prefix (e.g. `"Gebäude G"` -> `"G"`).
  static String cleanBuildingToken(String raw) {
    String trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '?') return '';
    final stripped = trimmed
        .replaceFirst(
            RegExp(r'^Geb(?:äude|\.?)\s*["' "'" ']?', caseSensitive: false), '')
        .trim();
    final effective = stripped.isNotEmpty ? stripped : trimmed;
    return effective
        .replaceAll(RegExp(r'[\s\"' "'" ']+'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß]'), '');
  }

  /// Cleans room / area label, shortening `"Treppenhaus"` -> `"TH"` (e.g. `"Treppenhaus 2"` -> `"TH2"`).
  static String cleanRoomToken(String raw) {
    String trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '?') return '';
    trimmed = trimmed.replaceAll(
      RegExp(r'Treppenhaus', caseSensitive: false),
      'TH',
    );
    return trimmed
        .replaceAll(RegExp(r'[\s\-]+'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß]'), '');
  }

  /// Cleans generic alias tokens (e.g. floor), collapsing whitespace and stripping special characters.
  static String cleanAliasToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '?') return '';
    return trimmed
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß.]'), '');
  }

  @override
  String toString() =>
      'RwaSystem(id: $id, alias: $effectiveAlias, type: $systemType, address: $objectAddress)';
}
