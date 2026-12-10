/// Status of an inspection job relative to the Craftnote cloud integration.
enum CraftnoteSyncStatus {
  none, // Not linked to Craftnote
  readyForDownload, // Available in Craftnote cloud
  downloaded, // Downloaded and imported into local SQLite DB
  inProgress, // Inspection currently underway
  pendingUpload, // Inspection complete, enqueued for upload (e.g. offline)
  uploaded, // Successfully synced back to Craftnote
}

extension CraftnoteSyncStatusExt on CraftnoteSyncStatus {
  String toDbString() {
    return name;
  }

  static CraftnoteSyncStatus fromDbString(String? val) {
    if (val == null) return CraftnoteSyncStatus.none;
    final clean = val.trim();
    final lower = clean.toLowerCase();
    if (lower == 'synced' || lower == 'uploaded') {
      return CraftnoteSyncStatus.uploaded;
    }
    if (lower == 'queued' ||
        lower == 'pendingupload' ||
        lower == 'pending_upload') {
      return CraftnoteSyncStatus.pendingUpload;
    }
    for (final s in CraftnoteSyncStatus.values) {
      if (s.name == clean || s.name.toLowerCase() == lower) return s;
    }
    return CraftnoteSyncStatus.none;
  }
}

/// Represents a Craftnote Project.
class CraftnoteProject {
  final String id;
  final String name;
  final String orderNumber;
  final String street;
  final String zipcode;
  final String city;
  final String country;
  final String clientName;
  final String? clientEmail;
  final String? clientPhone;
  final String? statusId;
  final bool archived;
  final String? noteContent;

  const CraftnoteProject({
    required this.id,
    required this.name,
    this.orderNumber = '',
    this.street = '',
    this.zipcode = '',
    this.city = '',
    this.country = '',
    this.clientName = '',
    this.clientEmail,
    this.clientPhone,
    this.statusId,
    this.archived = false,
    this.noteContent,
  });

  String get fullAddress {
    final parts = [
      street.trim(),
      [zipcode.trim(), city.trim()].where((p) => p.isNotEmpty).join(' '),
      country.trim(),
    ].where((p) => p.isNotEmpty).toList();
    return parts.join(', ');
  }

  factory CraftnoteProject.fromJson(Map<String, dynamic> json) {
    String? nonEmptyStr(dynamic val) {
      if (val == null) return null;
      final s = val.toString().trim();
      return s.isEmpty ? null : s;
    }

    String? firstFromList(dynamic listVal) {
      if (listVal is! List) return null;
      for (final item in listVal) {
        if (item is Map) {
          final s = nonEmptyStr(item['value'] ??
              item['email'] ??
              item['phone'] ??
              item['number']);
          if (s != null) return s;
        } else {
          final s = nonEmptyStr(item);
          if (s != null) return s;
        }
      }
      return null;
    }

    String? contactName;
    String? contactEmail;
    String? contactPhone;
    final contacts = json['contacts'];
    if (contacts is List) {
      for (final c in contacts) {
        if (c is! Map) continue;
        contactName ??= nonEmptyStr(c['name']);
        contactEmail ??= firstFromList(c['emails']) ?? nonEmptyStr(c['email']);
        contactPhone ??= firstFromList(c['phones']) ?? nonEmptyStr(c['phone']);
        if (contactName != null &&
            contactEmail != null &&
            contactPhone != null) {
          break;
        }
      }
    }

    final resolvedClientName = nonEmptyStr(json['clientName']) ??
        nonEmptyStr(json['billingName']) ??
        contactName ??
        '';
    final resolvedClientEmail = nonEmptyStr(json['clientEmail']) ??
        nonEmptyStr(json['billingEmail']) ??
        contactEmail;
    final resolvedClientPhone = nonEmptyStr(json['clientPhone']) ??
        nonEmptyStr(json['billingPhone']) ??
        contactPhone;

    return CraftnoteProject(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      orderNumber: json['orderNumber']?.toString() ?? '',
      street: json['street']?.toString() ?? '',
      zipcode: json['zipcode']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      country: json['country']?.toString() ?? '',
      clientName: resolvedClientName,
      clientEmail: resolvedClientEmail,
      clientPhone: resolvedClientPhone,
      statusId: json['statusId']?.toString(),
      archived: json['archived'] == true,
      noteContent: json['noteContent']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'orderNumber': orderNumber,
      'street': street,
      'zipcode': zipcode,
      'city': city,
      'country': country,
      'clientName': clientName,
      'clientEmail': clientEmail,
      'clientPhone': clientPhone,
      'statusId': statusId,
      'archived': archived,
      'noteContent': noteContent,
    };
  }
}

/// Represents a file attached to a Craftnote project.
class CraftnoteFile {
  final String id;
  final String name;
  final String type; // e.g., 'DOCUMENT', 'IMAGE'
  final int? size;
  final int? creationTimestamp;
  final String? folderId;
  final String? downloadUrl;

  const CraftnoteFile({
    required this.id,
    required this.name,
    this.type = 'DOCUMENT',
    this.size,
    this.creationTimestamp,
    this.folderId,
    this.downloadUrl,
  });

  bool get isFolder => type.toUpperCase() == 'FOLDER';
  bool get isSqliteDatabase => name.toLowerCase().endsWith('.db');
  bool get isPdfReport => name.toLowerCase().endsWith('.pdf');

  String get formattedSize {
    if (size == null || size == 0) return '0 B';
    if (size! < 1024) return '$size B';
    if (size! < 1024 * 1024) return '${(size! / 1024).toStringAsFixed(1)} KB';
    return '${(size! / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  factory CraftnoteFile.fromJson(Map<String, dynamic> json) {
    return CraftnoteFile(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      type: json['type']?.toString() ?? 'DOCUMENT',
      size: (json['size'] as num?)?.toInt(),
      creationTimestamp: (json['creationTimestamp'] as num?)?.toInt(),
      folderId: json['folderId']?.toString(),
      downloadUrl: json['downloadUrl']?.toString() ?? json['url']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'size': size,
      'creationTimestamp': creationTimestamp,
      'folderId': folderId,
      if (downloadUrl != null) 'downloadUrl': downloadUrl,
    };
  }
}

/// Represents the authenticated user profile in Craftnote (/company/members/me).
class CraftnoteMember {
  final String id;
  final String name;
  final String lastname;
  final String email;
  final String? role;

  const CraftnoteMember({
    required this.id,
    required this.name,
    required this.lastname,
    required this.email,
    this.role,
  });

  String get displayName => '$name $lastname'.trim();

  factory CraftnoteMember.fromJson(Map<String, dynamic> json) {
    return CraftnoteMember(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      lastname: json['lastname']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      role: json['role']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'lastname': lastname,
      'email': email,
      'role': role,
    };
  }
}

/// Represents an item in the offline pending upload queue.
class CraftnoteUploadQueueItem {
  final int? id;
  final int? inspectionId;
  final String craftnoteProjectId;
  final String packageFilePath;
  final String? pdfFilePath;
  final String queuedAt;
  final int attempts;
  final String? lastError;
  final bool isTestMode;

  const CraftnoteUploadQueueItem({
    this.id,
    this.inspectionId,
    required this.craftnoteProjectId,
    required this.packageFilePath,
    this.pdfFilePath,
    required this.queuedAt,
    this.attempts = 0,
    this.lastError,
    this.isTestMode = false,
  });

  factory CraftnoteUploadQueueItem.fromMap(Map<String, dynamic> map) {
    final rawTestMode = map['isTestMode'];
    final parsedTestMode = rawTestMode == 1 || rawTestMode == true;
    return CraftnoteUploadQueueItem(
      id: (map['id'] as num?)?.toInt(),
      inspectionId: (map['inspectionId'] as num?)?.toInt(),
      craftnoteProjectId: map['craftnoteProjectId']?.toString() ?? '',
      packageFilePath: map['packageFilePath']?.toString() ?? '',
      pdfFilePath: map['pdfFilePath']?.toString(),
      queuedAt: map['queuedAt']?.toString() ?? DateTime.now().toIso8601String(),
      attempts: (map['attempts'] as num?)?.toInt() ?? 0,
      lastError: map['lastError']?.toString(),
      isTestMode: parsedTestMode,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'inspectionId': inspectionId,
      'craftnoteProjectId': craftnoteProjectId,
      'packageFilePath': packageFilePath,
      'pdfFilePath': pdfFilePath,
      'queuedAt': queuedAt,
      'attempts': attempts,
      'lastError': lastError,
      'isTestMode': isTestMode ? 1 : 0,
    };
  }

  CraftnoteUploadQueueItem copyWith({
    int? id,
    int? inspectionId,
    String? craftnoteProjectId,
    String? packageFilePath,
    String? pdfFilePath,
    String? queuedAt,
    int? attempts,
    String? lastError,
    bool? isTestMode,
  }) {
    return CraftnoteUploadQueueItem(
      id: id ?? this.id,
      inspectionId: inspectionId ?? this.inspectionId,
      craftnoteProjectId: craftnoteProjectId ?? this.craftnoteProjectId,
      packageFilePath: packageFilePath ?? this.packageFilePath,
      pdfFilePath: pdfFilePath ?? this.pdfFilePath,
      queuedAt: queuedAt ?? this.queuedAt,
      attempts: attempts ?? this.attempts,
      lastError: lastError ?? this.lastError,
      isTestMode: isTestMode ?? this.isTestMode,
    );
  }
}

/// Represents the result of an active-first project search with archive fallback.
class CraftnoteProjectSearchResult {
  final CraftnoteProject? activeProject;
  final CraftnoteProject? archivedProject;
  final bool isArchived;
  final String? errorMessage;

  const CraftnoteProjectSearchResult({
    this.activeProject,
    this.archivedProject,
    this.isArchived = false,
    this.errorMessage,
  });

  bool get hasActiveProject => activeProject != null && !isArchived;
  bool get notFound => activeProject == null && archivedProject == null;
}
