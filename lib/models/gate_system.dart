class GateSystem {
  static const String templateSchiebetor = 'schiebetor';
  static const String templateRolltor = 'rolltor';
  static const String templateSektionaltor = 'sektionaltor';

  final int? id;
  final String? gateAlias; // Physical barcode or assigned alias
  final String? provisionalAlias; // Auto-generated alias: TOR-[ProjectNumber]-[Number]
  final String projectNumber;
  final String gateNumber; // e.g. 'F0110', 'G040', 'C0322', 'C400', '47', 'F0150'
  final String gateCategory; // e.g. 'Schiebetor', 'Kühlraumschiebetor', 'Rolltor', 'Sektionaltor'
  final String templateType; // Canonical template: 'schiebetor' | 'rolltor' | 'sektionaltor'
  final String objectAddress;
  final String location; // Building / hall / zone e.g. 'Gebäude F, Rollenprüfstand 2'
  final String manufacturer; // e.g. 'EMS', 'Gawron', 'Teckentrup', 'EFAFLEX', 'Günther', 'BeluTec'
  final String gateType; // Model / type e.g. 'Thermo Teck', 'SST-L Premium', 'BT404'
  final String manufactureYear; // e.g. '1992', '2009', '2013', '2014'
  final String serialNumber; // e.g. '885142', '8000088982', '01-337535-125-001-001'
  final String driveType; // e.g. 'Wellenantrieb', 'Zahnriemen', 'Gurtband'
  final String controlType; // e.g. 'Steuerung CS 300', 'Automatik', 'Totmannsteuerung'
  final String safetyEquipment; // e.g. '3D Lichtvorhang', 'Kontaktleisten'
  final String optionalEquipment; // e.g. 'Energiekette', 'Tandemrollen'
  final bool gateFunctionOK;
  final String notes;

  GateSystem({
    this.id,
    this.gateAlias,
    this.provisionalAlias,
    this.projectNumber = '',
    this.gateNumber = '',
    this.gateCategory = '',
    this.templateType = templateSchiebetor,
    this.objectAddress = '',
    this.location = '',
    this.manufacturer = '',
    this.gateType = '',
    this.manufactureYear = '',
    this.serialNumber = '',
    this.driveType = '',
    this.controlType = '',
    this.safetyEquipment = '',
    this.optionalEquipment = '',
    this.gateFunctionOK = true,
    this.notes = '',
  });

  static String defaultCategoryForTemplate(String templateType) {
    switch (templateType.trim().toLowerCase()) {
      case templateRolltor:
        return 'Rolltor';
      case templateSektionaltor:
        return 'Sektionaltor';
      case templateSchiebetor:
      default:
        return 'Schiebetor';
    }
  }

  static String resolveTemplateType({
    String? templateType,
    String? gateCategory,
  }) {
    final t = (templateType ?? '').trim().toLowerCase();
    if (t == templateSchiebetor ||
        t == templateRolltor ||
        t == templateSektionaltor) {
      return t;
    }
    final c = (gateCategory ?? '').trim().toLowerCase();
    if (c.contains('schiebe') || c.contains('kühlraum')) {
      return templateSchiebetor;
    }
    if (c.contains('roll') || c.contains('schnelllauf')) {
      return templateRolltor;
    }
    if (c.contains('sektional')) {
      return templateSektionaltor;
    }
    return templateSchiebetor;
  }

  GateSystem copyWith({
    int? id,
    String? gateAlias,
    String? provisionalAlias,
    String? projectNumber,
    String? gateNumber,
    String? gateCategory,
    String? templateType,
    String? objectAddress,
    String? location,
    String? manufacturer,
    String? gateType,
    String? manufactureYear,
    String? serialNumber,
    String? driveType,
    String? controlType,
    String? safetyEquipment,
    String? optionalEquipment,
    bool? gateFunctionOK,
    String? notes,
  }) {
    return GateSystem(
      id: id ?? this.id,
      gateAlias: gateAlias ?? this.gateAlias,
      provisionalAlias: provisionalAlias ?? this.provisionalAlias,
      projectNumber: projectNumber ?? this.projectNumber,
      gateNumber: gateNumber ?? this.gateNumber,
      gateCategory: gateCategory ?? this.gateCategory,
      templateType: templateType ?? this.templateType,
      objectAddress: objectAddress ?? this.objectAddress,
      location: location ?? this.location,
      manufacturer: manufacturer ?? this.manufacturer,
      gateType: gateType ?? this.gateType,
      manufactureYear: manufactureYear ?? this.manufactureYear,
      serialNumber: serialNumber ?? this.serialNumber,
      driveType: driveType ?? this.driveType,
      controlType: controlType ?? this.controlType,
      safetyEquipment: safetyEquipment ?? this.safetyEquipment,
      optionalEquipment: optionalEquipment ?? this.optionalEquipment,
      gateFunctionOK: gateFunctionOK ?? this.gateFunctionOK,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'gateAlias': gateAlias,
        'provisionalAlias': provisionalAlias,
        'projectNumber': projectNumber,
        'gateNumber': gateNumber,
        'gateCategory': gateCategory,
        'templateType': templateType,
        'objectAddress': objectAddress,
        'location': location,
        'manufacturer': manufacturer,
        'gateType': gateType,
        'manufactureYear': manufactureYear,
        'serialNumber': serialNumber,
        'driveType': driveType,
        'controlType': controlType,
        'safetyEquipment': safetyEquipment,
        'optionalEquipment': optionalEquipment,
        'gateFunctionOK': gateFunctionOK ? 1 : 0,
        'notes': notes,
      };

  factory GateSystem.fromMap(Map<String, dynamic> map) {
    final gCat = (map['gateCategory'] ?? '').toString();
    final tType = resolveTemplateType(
      templateType: map['templateType']?.toString(),
      gateCategory: gCat,
    );
    return GateSystem(
      id: map['id'],
      gateAlias: map['gateAlias'],
      provisionalAlias: map['provisionalAlias'],
      projectNumber: map['projectNumber'] ?? '',
      gateNumber: map['gateNumber'] ?? '',
      gateCategory: gCat.isNotEmpty ? gCat : defaultCategoryForTemplate(tType),
      templateType: tType,
      objectAddress: map['objectAddress'] ?? '',
      location: map['location'] ?? '',
      manufacturer: map['manufacturer'] ?? '',
      gateType: map['gateType'] ?? '',
      manufactureYear: map['manufactureYear'] ?? '',
      serialNumber: map['serialNumber'] ?? '',
      driveType: map['driveType'] ?? '',
      controlType: map['controlType'] ?? '',
      safetyEquipment: map['safetyEquipment'] ?? '',
      optionalEquipment: map['optionalEquipment'] ?? '',
      gateFunctionOK:
          map['gateFunctionOK'] == 1 || map['gateFunctionOK'] == true,
      notes: map['notes'] ?? '',
    );
  }

  String get effectiveAlias =>
      (gateAlias != null && gateAlias!.trim().isNotEmpty)
          ? gateAlias!
          : (provisionalAlias != null && provisionalAlias!.trim().isNotEmpty
              ? provisionalAlias!
              : (gateNumber.isNotEmpty ? 'Tor $gateNumber' : 'TOR-$id'));

  String get displayAlias => effectiveAlias;

  @override
  String toString() =>
      'GateSystem(id: $id, alias: $effectiveAlias, category: $gateCategory, template: $templateType, address: $objectAddress)';
}
