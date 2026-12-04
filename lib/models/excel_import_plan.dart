import 'dart:io';
import 'package:wartungstool/utils/building_section_helper.dart';

/// Classification of how the job number extracted from an Excel filename
/// compares against the inspection sheets found inside the workbook.
enum ExcelJobMatchScenario {
  /// Case 9: Workbook contains no valid inspection sheets (e.g. error catalog only).
  noValidSheets,

  /// Case 6: Single inspection sheet whose internal job number matches the filename
  /// and does not yet exist in the Master DB (safe to proceed automatically).
  singleSheetExactMatch,

  /// Case 2.1: Filename job number matches the most recent inspection sheet
  /// (with additional sheets in the workbook, or already present in Master DB).
  matchedMostRecent,

  /// Case 2.2: Filename job number matches an older (non-most-recent) inspection sheet.
  matchedOlder,

  /// Case 1: Filename contains a job number that does not match any sheet in the workbook.
  notFoundInFile,

  /// Case 3: Filename does not contain a recognizable job number.
  missingFileNameJobNumber,

  /// Case 5: Multiple sheets inside the workbook share the same internal job number.
  duplicateInternalJobNumbers,
}

/// How a newly created inspection (Option 1.2) clones data from the most recent sheet.
enum NewInspectionCloneMode {
  /// Regular Wartung: clones door/window master specs, clears notes & errors, status 'Pending'.
  wartung,

  /// Mängelbeseitigung / Reparatur: clones specs, preserves notes & open errors from latest sheet.
  reparatur,

  /// Verbatim copy of the most recent sheet's rows, statuses, notes, and errors under the new job number.
  exactCopy,
}

/// Batch shortcut for repeated Case 2 (matched filename job number) files in a folder migration.
enum BatchJobImportPreference {
  /// Ask per file (default).
  askEachFile,

  /// For subsequent matched files, automatically import only the job matching the filename.
  alwaysOnlyFilenameJob,

  /// For subsequent matched files, automatically import all inspections in the file.
  alwaysAllJobsInFile,
}

/// Metadata preview of one inspection sheet discovered inside an Excel workbook.
class ExcelSheetInspectionInfo {
  final String sheetName;
  final String internalJobNumber;
  final String date;
  final DateTime parsedDate;
  final String clientName;
  final String objectAddress;
  final String buildingSection;
  final String contactPerson;
  final String inspectorName;
  final int itemCount;
  final bool isMostRecent;
  final bool alreadyExistsInDb;
  final int? existingInspectionId;
  final bool hasDuplicateInternalJobNumber;

  const ExcelSheetInspectionInfo({
    required this.sheetName,
    required this.internalJobNumber,
    required this.date,
    required this.parsedDate,
    this.clientName = '',
    this.objectAddress = '',
    this.buildingSection = '',
    this.contactPerson = '',
    this.inspectorName = '',
    this.itemCount = 0,
    this.isMostRecent = false,
    this.alreadyExistsInDb = false,
    this.existingInspectionId,
    this.hasDuplicateInternalJobNumber = false,
  });

  bool get isMissingJobNumber => internalJobNumber.trim().isEmpty;

  ExcelSheetInspectionInfo copyWith({
    String? sheetName,
    String? internalJobNumber,
    String? date,
    DateTime? parsedDate,
    String? clientName,
    String? objectAddress,
    String? buildingSection,
    String? contactPerson,
    String? inspectorName,
    int? itemCount,
    bool? isMostRecent,
    bool? alreadyExistsInDb,
    int? existingInspectionId,
    bool? hasDuplicateInternalJobNumber,
  }) {
    return ExcelSheetInspectionInfo(
      sheetName: sheetName ?? this.sheetName,
      internalJobNumber: internalJobNumber ?? this.internalJobNumber,
      date: date ?? this.date,
      parsedDate: parsedDate ?? this.parsedDate,
      clientName: clientName ?? this.clientName,
      objectAddress: objectAddress ?? this.objectAddress,
      buildingSection: buildingSection ?? this.buildingSection,
      contactPerson: contactPerson ?? this.contactPerson,
      inspectorName: inspectorName ?? this.inspectorName,
      itemCount: itemCount ?? this.itemCount,
      isMostRecent: isMostRecent ?? this.isMostRecent,
      alreadyExistsInDb: alreadyExistsInDb ?? this.alreadyExistsInDb,
      existingInspectionId: existingInspectionId ?? this.existingInspectionId,
      hasDuplicateInternalJobNumber:
          hasDuplicateInternalJobNumber ?? this.hasDuplicateInternalJobNumber,
    );
  }
}

/// Result of scanning an Excel workbook prior to importing any records into SQLite.
class ExcelPreImportAnalysis {
  final File file;
  final String fileName;
  final String assetType; // 'door' | 'window' | 'rwa'
  final String projectNumber;
  final String canonicalObjectAddress;
  final String buildingSection;
  final String fileNameJobNumber;
  final List<ExcelSheetInspectionInfo> sheets; // Sorted newest-first
  final ExcelJobMatchScenario scenario;
  final List<String> matchedSheetNames;
  final List<String> nearMatchSheetNames;
  final bool fileNameJobAlreadyInDb;
  final bool hasDuplicateInternalJobNumbers;
  final bool hasMissingSheetJobNumbers;
  final bool suggestedIsReparatur;
  final List<String> warnings;

  const ExcelPreImportAnalysis({
    required this.file,
    required this.fileName,
    required this.assetType,
    this.projectNumber = '',
    this.canonicalObjectAddress = '',
    this.buildingSection = '',
    this.fileNameJobNumber = '',
    this.sheets = const [],
    required this.scenario,
    this.matchedSheetNames = const [],
    this.nearMatchSheetNames = const [],
    this.fileNameJobAlreadyInDb = false,
    this.hasDuplicateInternalJobNumbers = false,
    this.hasMissingSheetJobNumbers = false,
    this.suggestedIsReparatur = false,
    this.warnings = const [],
  });

  ExcelSheetInspectionInfo? get mostRecentSheet =>
      sheets.isNotEmpty ? sheets.first : null;

  bool get anySheetExistsInDb => sheets.any((s) => s.alreadyExistsInDb);

  /// True when the Manager should be prompted to confirm/choose how to import this file.
  ///
  /// Interactive job-number resolution applies exclusively to Doors (`'door'`).
  /// Windows (`'window'`), RWA-Anlagen (`'rwa'`), and Tore (`'tor'` / `'gate'` / `'schiebetor'`)
  /// always take the job number directly from the file name without prompting.
  bool get requiresUserDecision {
    if (assetType.trim().toLowerCase() != 'door') return false;
    if (scenario == ExcelJobMatchScenario.noValidSheets) return false;
    if (scenario == ExcelJobMatchScenario.singleSheetExactMatch &&
        !anySheetExistsInDb &&
        !hasDuplicateInternalJobNumbers &&
        !hasMissingSheetJobNumbers) {
      return false;
    }
    return true;
  }
}

/// User-selected (or default) execution plan passed into [ExcelDataImporter.importFromFile].
class ExcelImportPlan {
  /// Option 1.1 / Cancel: Skip migration of this file entirely.
  final bool skipMigration;

  /// Optional reason shown in the migration report when [skipMigration] is true.
  final String? skipReason;

  /// Sheet names to import from the workbook.
  /// `null` means import all valid inspection sheets in the workbook.
  /// An empty set means do not import any existing sheet directly (e.g. Option 1.2 "new only").
  final Set<String>? selectedSheetNames;

  /// Per-sheet job number overrides (sheetName -> effectiveJobNumber).
  /// Used for Option 1.3 (Replace), Case 4 (missing sheet job numbers),
  /// and Case 5 (disambiguating duplicate internal job numbers).
  final Map<String, String> sheetJobNumberOverrides;

  /// Option 1.2: Create a brand-new inspection cloned from the most recent sheet.
  final bool createNewFromMostRecent;

  /// Target job number for the newly created inspection (Option 1.2).
  final String? newInspectionJobNumber;

  /// Clone mode for Option 1.2 (Wartung, Reparatur, or ExactCopy).
  final NewInspectionCloneMode newInspectionCloneMode;

  /// Target ISO date (YYYY-MM-DD) for the newly created inspection (Option 1.2).
  final String? newInspectionDate;

  /// Case 7: When true, sheets whose effective job number already exists in Master DB are skipped.
  /// When false, existing inspections in Master DB are updated/merged.
  final bool skipExistingInDb;

  /// Optional user override for the building/section identifier (e.g. "Block 2", "Halle B-E").
  /// `null` means use the auto-detected buildingSection from filename/address.
  final String? buildingSectionOverride;

  /// Optional batch shortcut preference returned from the dialog for subsequent files.
  final BatchJobImportPreference batchPreferenceForMatched;

  const ExcelImportPlan({
    this.skipMigration = false,
    this.skipReason,
    this.selectedSheetNames,
    this.sheetJobNumberOverrides = const {},
    this.createNewFromMostRecent = false,
    this.newInspectionJobNumber,
    this.newInspectionCloneMode = NewInspectionCloneMode.wartung,
    this.newInspectionDate,
    this.skipExistingInDb = false,
    this.buildingSectionOverride,
    this.batchPreferenceForMatched = BatchJobImportPreference.askEachFile,
  });

  factory ExcelImportPlan.skip({String reason = 'Vom Benutzer übersprungen'}) {
    return ExcelImportPlan(
      skipMigration: true,
      skipReason: reason,
    );
  }

  /// Resolves the effective job number for a sheet after applying any override.
  String resolveJobNumberForSheet(String sheetName, String internalJobNumber) {
    final override = sheetJobNumberOverrides[sheetName]?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
    return internalJobNumber.trim();
  }

  /// Resolves the effective building section after applying any user override.
  String resolveBuildingSection(String detectedSection) {
    if (buildingSectionOverride != null) {
      return BuildingSectionHelper.normalize(buildingSectionOverride);
    }
    return BuildingSectionHelper.normalize(detectedSection);
  }

  ExcelImportPlan copyWith({
    bool? skipMigration,
    String? skipReason,
    Set<String>? selectedSheetNames,
    bool clearSelectedSheetNames = false,
    Map<String, String>? sheetJobNumberOverrides,
    bool? createNewFromMostRecent,
    String? newInspectionJobNumber,
    NewInspectionCloneMode? newInspectionCloneMode,
    String? newInspectionDate,
    bool? skipExistingInDb,
    String? buildingSectionOverride,
    bool clearBuildingSectionOverride = false,
    BatchJobImportPreference? batchPreferenceForMatched,
  }) {
    return ExcelImportPlan(
      skipMigration: skipMigration ?? this.skipMigration,
      skipReason: skipReason ?? this.skipReason,
      selectedSheetNames: clearSelectedSheetNames
          ? null
          : (selectedSheetNames ?? this.selectedSheetNames),
      sheetJobNumberOverrides:
          sheetJobNumberOverrides ?? this.sheetJobNumberOverrides,
      createNewFromMostRecent:
          createNewFromMostRecent ?? this.createNewFromMostRecent,
      newInspectionJobNumber:
          newInspectionJobNumber ?? this.newInspectionJobNumber,
      newInspectionCloneMode:
          newInspectionCloneMode ?? this.newInspectionCloneMode,
      newInspectionDate: newInspectionDate ?? this.newInspectionDate,
      skipExistingInDb: skipExistingInDb ?? this.skipExistingInDb,
      buildingSectionOverride: clearBuildingSectionOverride
          ? null
          : (buildingSectionOverride ?? this.buildingSectionOverride),
      batchPreferenceForMatched:
          batchPreferenceForMatched ?? this.batchPreferenceForMatched,
    );
  }
}
