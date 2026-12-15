typedef InspectionList = List<Map<String, dynamic>>;

class Inspection {
  final int? id;
  final String? clientName;
  final String? jobNumber;
  final String? projectNumber;
  final String? objectAddress;
  final String? date;
  final String? orderType;
  final String? repairDate;
  final int? doorCount;
  final int? windowCount;
  final int? rwaCount;
  final String? buildingSection;
  final String assetType;
  final dynamic isLocked;

  const Inspection({
    this.id,
    this.clientName,
    this.jobNumber,
    this.projectNumber,
    this.objectAddress,
    this.date,
    this.orderType,
    this.repairDate,
    this.doorCount,
    this.windowCount,
    this.rwaCount,
    this.buildingSection,
    this.assetType = 'door',
    this.isLocked,
  });

  bool get isDoorInspection => assetType.trim().toLowerCase() == 'door';
  bool get isWindowInspection => assetType.trim().toLowerCase() == 'window';
  bool get isRwaInspection {
    final t = assetType.trim().toLowerCase();
    return t == 'rwa' ||
        t == 'rwa-anlage' ||
        t.contains('smoke') ||
        t.contains('rauch');
  }

  factory Inspection.fromMap(Map<String, dynamic> map) {
    return Inspection(
      id: (map['id'] as num?)?.toInt() ?? (map['inspectionId'] as num?)?.toInt(),
      clientName: map['clientName']?.toString(),
      jobNumber:
          map['jobNumber']?.toString() ?? map['auftragsnummer']?.toString(),
      projectNumber: map['projectNumber']?.toString(),
      objectAddress: map['objectAddress']?.toString(),
      date: map['date']?.toString(),
      orderType: map['orderType']?.toString(),
      repairDate: map['repairDate']?.toString(),
      doorCount: (map['doorCount'] as num?)?.toInt(),
      windowCount: (map['windowCount'] as num?)?.toInt(),
      rwaCount: (map['rwaCount'] as num?)?.toInt(),
      buildingSection: map['buildingSection']?.toString(),
      assetType: map['assetType']?.toString() ?? 'door',
      isLocked: map['isLocked'],
    );
  }
}
