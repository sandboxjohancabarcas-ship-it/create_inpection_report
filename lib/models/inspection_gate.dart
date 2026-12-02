class InspectionGate {
  final int? id;
  final int inspectionId;
  final int gateSystemId;
  final String status; // 'Pending' | 'InProgress' | 'Completed' | 'Defects'
  final String notes;
  final String? attachments; // Comma-separated photo paths
  final String? syncStatus;

  InspectionGate({
    this.id,
    required this.inspectionId,
    required this.gateSystemId,
    this.status = 'Pending',
    this.notes = '',
    this.attachments,
    this.syncStatus,
  });

  InspectionGate copyWith({
    int? id,
    int? inspectionId,
    int? gateSystemId,
    String? status,
    String? notes,
    String? attachments,
    String? syncStatus,
  }) {
    return InspectionGate(
      id: id ?? this.id,
      inspectionId: inspectionId ?? this.inspectionId,
      gateSystemId: gateSystemId ?? this.gateSystemId,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      attachments: attachments ?? this.attachments,
      syncStatus: syncStatus ?? this.syncStatus,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'inspectionId': inspectionId,
        'gateSystemId': gateSystemId,
        'status': status,
        'notes': notes,
        'attachments': attachments,
        'syncStatus': syncStatus,
      };

  factory InspectionGate.fromMap(Map<String, dynamic> map) => InspectionGate(
        id: map['id'],
        inspectionId: map['inspectionId'],
        gateSystemId: map['gateSystemId'],
        status: map['status'] ?? 'Pending',
        notes: map['notes'] ?? '',
        attachments: map['attachments'],
        syncStatus: map['syncStatus'],
      );

  @override
  String toString() =>
      'InspectionGate(id: $id, inspectionId: $inspectionId, gateSystemId: $gateSystemId, status: $status)';
}
