import 'package:flutter/material.dart';
import 'package:wartungstool/models/excel_import_plan.dart';
import 'package:wartungstool/models/import_report.dart';
import 'package:wartungstool/utils/date_format_helper.dart';

enum _ResolutionAction {
  skip,
  onlyMatched,
  importAll,
  customSheets,
  createNew,
  replaceSheet,
}

/// Interactive Manager dialog shown before importing an Excel workbook whenever
/// user input is required to resolve job numbers (Cases 1–8).
class ExcelJobResolutionDialog extends StatefulWidget {
  final ExcelPreImportAnalysis analysis;
  final bool hasMoreFilesInBatch;

  const ExcelJobResolutionDialog({
    super.key,
    required this.analysis,
    this.hasMoreFilesInBatch = false,
  });

  static Future<ExcelImportPlan?> show(
    BuildContext context, {
    required ExcelPreImportAnalysis analysis,
    bool hasMoreFilesInBatch = false,
  }) {
    return showDialog<ExcelImportPlan>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ExcelJobResolutionDialog(
        analysis: analysis,
        hasMoreFilesInBatch: hasMoreFilesInBatch,
      ),
    );
  }

  @override
  State<ExcelJobResolutionDialog> createState() =>
      _ExcelJobResolutionDialogState();
}

class _ExcelJobResolutionDialogState extends State<ExcelJobResolutionDialog> {
  late _ResolutionAction _action;

  // Option 1.2 state
  late TextEditingController _newJobController;
  late TextEditingController _buildingSectionController;
  late DateTime _newDate;
  late NewInspectionCloneMode _cloneMode;
  bool _createNewIncludeAllSheets = false;

  // Option 1.3 state
  String? _replaceTargetSheet;
  bool _replaceIncludeOtherSheets = false;

  // Custom sheet selection state
  late Set<String> _customSelectedSheets;

  // Per-sheet override text controllers (for Case 4 missing / Case 5 duplicate / manual edits)
  final Map<String, TextEditingController> _sheetOverrideControllers = {};

  // Case 7 DB existing handling
  bool _skipExistingInDb = true;

  // Batch shortcut (Case 2)
  bool _applyToSubsequentMatched = false;

  @override
  void initState() {
    super.initState();
    final a = widget.analysis;

    // Initialize default action based on scenario
    switch (a.scenario) {
      case ExcelJobMatchScenario.notFoundInFile:
        _action = _ResolutionAction.createNew;
        break;
      case ExcelJobMatchScenario.matchedMostRecent:
      case ExcelJobMatchScenario.matchedOlder:
      case ExcelJobMatchScenario.singleSheetExactMatch:
        _action = _ResolutionAction.onlyMatched;
        break;
      case ExcelJobMatchScenario.missingFileNameJobNumber:
      case ExcelJobMatchScenario.duplicateInternalJobNumbers:
        _action = _ResolutionAction.importAll;
        break;
      case ExcelJobMatchScenario.noValidSheets:
        _action = _ResolutionAction.skip;
        break;
    }

    _newJobController = TextEditingController(text: a.fileNameJobNumber);
    _buildingSectionController = TextEditingController(text: a.buildingSection);
    _newDate = DateTime.now();
    _cloneMode = a.suggestedIsReparatur
        ? NewInspectionCloneMode.reparatur
        : NewInspectionCloneMode.wartung;

    // Default sheet to replace in Option 1.3: near-match if found, else most recent sheet
    if (a.nearMatchSheetNames.isNotEmpty) {
      _replaceTargetSheet = a.nearMatchSheetNames.first;
    } else if (a.sheets.isNotEmpty) {
      _replaceTargetSheet = a.sheets.first.sheetName;
    }

    _customSelectedSheets = a.matchedSheetNames.isNotEmpty
        ? a.matchedSheetNames.toSet()
        : a.sheets.map((s) => s.sheetName).toSet();

    for (final s in a.sheets) {
      String initialVal = s.internalJobNumber;
      // Helpful default for missing job number on newest sheet if filename has one
      if (initialVal.isEmpty &&
          s.isMostRecent &&
          a.fileNameJobNumber.isNotEmpty &&
          a.matchedSheetNames.isEmpty) {
        initialVal = a.fileNameJobNumber;
      }
      _sheetOverrideControllers[s.sheetName] =
          TextEditingController(text: initialVal);
    }

    // If the checkbox is not shown (no sheet or filename job exists in DB),
    // never silently default to skipExistingInDb = true.
    if (!a.anySheetExistsInDb && !a.fileNameJobAlreadyInDb) {
      _skipExistingInDb = false;
    } else {
      // If all matched sheets are already in DB and user opened dialog, default skipExistingInDb=true
      // except if singleSheetExactMatch already in DB where user might want to re-import/update.
      _skipExistingInDb =
          !(a.scenario == ExcelJobMatchScenario.singleSheetExactMatch &&
              a.anySheetExistsInDb);
    }
  }

  @override
  void dispose() {
    _newJobController.dispose();
    _buildingSectionController.dispose();
    for (final c in _sheetOverrideControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _toIsoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool get _isCase1NotFound =>
      widget.analysis.scenario == ExcelJobMatchScenario.notFoundInFile;

  bool get _isCase2Matched =>
      widget.analysis.scenario == ExcelJobMatchScenario.matchedMostRecent ||
      widget.analysis.scenario == ExcelJobMatchScenario.matchedOlder ||
      widget.analysis.scenario == ExcelJobMatchScenario.singleSheetExactMatch;

  String? _validateSelection() {
    if (_action == _ResolutionAction.skip) return null;

    final a = widget.analysis;
    final Set<String> targetSheets = _computeSelectedSheets() ??
        a.sheets.map((s) => s.sheetName).toSet();

    if (_action == _ResolutionAction.customSheets && targetSheets.isEmpty) {
      return 'Bitte mindestens ein Arbeitsblatt zum Import auswählen.';
    }

    final Map<String, String> overrides = _buildOverridesMap();
    final Set<String> seenJobs = {};

    if (_action == _ResolutionAction.createNew) {
      final newJob = _newJobController.text.trim();
      if (newJob.isEmpty) {
        return 'Bitte eine gültige Auftragsnummer für den neuen Auftrag eingeben.';
      }
      seenJobs.add(newJob.toLowerCase());
    }

    if (_action == _ResolutionAction.replaceSheet) {
      if (_replaceTargetSheet == null) {
        return 'Bitte ein Arbeitsblatt zum Ersetzen auswählen.';
      }
      if (a.fileNameJobNumber.isEmpty) {
        return 'Keine Auftragsnummer im Dateinamen zum Ersetzen vorhanden.';
      }
    }

    // Check for colliding effective job numbers among selected sheets
    for (final s in a.sheets) {
      if (!targetSheets.contains(s.sheetName)) continue;
      final bool isReplaceTarget =
          _action == _ResolutionAction.replaceSheet &&
              _replaceTargetSheet == s.sheetName &&
              a.fileNameJobNumber.isNotEmpty;
      final ctrl = _sheetOverrideControllers[s.sheetName];
      final String effJob;
      if (isReplaceTarget) {
        effJob = a.fileNameJobNumber.trim();
      } else if (ctrl != null &&
          (s.isMissingJobNumber || s.hasDuplicateInternalJobNumber)) {
        effJob = ctrl.text.trim();
        if (effJob.isEmpty && s.hasDuplicateInternalJobNumber) {
          return 'Bitte für das Blatt "${s.sheetName}" eine eindeutige Auftragsnummer eingeben.';
        }
      } else {
        effJob = (overrides[s.sheetName] ?? s.internalJobNumber).trim();
      }
      if (effJob.isNotEmpty) {
        final low = effJob.toLowerCase();
        if (seenJobs.contains(low)) {
          return 'Doppelte Ziel-Auftragsnummer "$effJob" bei mehreren ausgewählten Blättern. Bitte eindeutige Nummern vergeben.';
        }
        seenJobs.add(low);
      }
    }
    return null;
  }

  Set<String>? _computeSelectedSheets() {
    final a = widget.analysis;
    switch (_action) {
      case _ResolutionAction.skip:
        return {};
      case _ResolutionAction.onlyMatched:
        return a.matchedSheetNames.toSet();
      case _ResolutionAction.importAll:
        return null; // All sheets
      case _ResolutionAction.customSheets:
        return Set<String>.from(_customSelectedSheets);
      case _ResolutionAction.createNew:
        return _createNewIncludeAllSheets ? null : <String>{};
      case _ResolutionAction.replaceSheet:
        if (_replaceIncludeOtherSheets) return null;
        return _replaceTargetSheet != null ? {_replaceTargetSheet!} : <String>{};
    }
  }

  Map<String, String> _buildOverridesMap() {
    final a = widget.analysis;
    final Map<String, String> overrides = {};

    for (final s in a.sheets) {
      final ctrl = _sheetOverrideControllers[s.sheetName];
      if (ctrl != null) {
        final edited = ctrl.text.trim();
        if (edited.isNotEmpty && edited != s.internalJobNumber.trim()) {
          overrides[s.sheetName] = edited;
        }
      }
    }

    if (_action == _ResolutionAction.replaceSheet &&
        _replaceTargetSheet != null &&
        a.fileNameJobNumber.isNotEmpty) {
      overrides[_replaceTargetSheet!] = a.fileNameJobNumber;
    }

    return overrides;
  }

  void _confirm() {
    if (_action == _ResolutionAction.skip) {
      Navigator.of(context).pop(
        ExcelImportPlan.skip(reason: 'Vom Benutzer übersprungen'),
      );
      return;
    }

    final validationError = _validateSelection();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(validationError),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    BatchJobImportPreference batchPref = BatchJobImportPreference.askEachFile;
    if (_isCase2Matched && _applyToSubsequentMatched) {
      if (_action == _ResolutionAction.onlyMatched) {
        batchPref = BatchJobImportPreference.alwaysOnlyFilenameJob;
      } else if (_action == _ResolutionAction.importAll) {
        batchPref = BatchJobImportPreference.alwaysAllJobsInFile;
      }
    }

    final enteredSection = _buildingSectionController.text.trim();
    final String? sectionOverride =
        enteredSection != widget.analysis.buildingSection.trim()
            ? enteredSection
            : null;

    final plan = ExcelImportPlan(
      skipMigration: false,
      selectedSheetNames: _computeSelectedSheets(),
      sheetJobNumberOverrides: _buildOverridesMap(),
      createNewFromMostRecent: _action == _ResolutionAction.createNew,
      newInspectionJobNumber: _action == _ResolutionAction.createNew
          ? _newJobController.text.trim()
          : null,
      newInspectionCloneMode: _cloneMode,
      newInspectionDate: _toIsoDate(_newDate),
      skipExistingInDb: _skipExistingInDb,
      buildingSectionOverride: sectionOverride,
      batchPreferenceForMatched: batchPref,
    );

    Navigator.of(context).pop(plan);
  }

  Future<void> _pickNewDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _newDate,
      firstDate: DateTime(2015),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) {
      setState(() => _newDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.analysis;
    final assetPlural = AssetTypeHelper.getLabel(a.assetType, plural: true);
    final validationError = _validateSelection();

    Color headerColor;
    IconData headerIcon;
    String headerTitle;
    String bannerText;

    switch (a.scenario) {
      case ExcelJobMatchScenario.notFoundInFile:
        headerColor = Colors.orange.shade800;
        headerIcon = Icons.warning_amber_rounded;
        headerTitle = 'Auftragsnummer nicht in Datei gefunden';
        bannerText =
            'Die Auftragsnummer "${a.fileNameJobNumber}" aus dem Dateinamen wurde in keinem der ${a.sheets.length} Arbeitsblätter gefunden.';
        break;
      case ExcelJobMatchScenario.duplicateInternalJobNumbers:
        headerColor = Colors.red.shade700;
        headerIcon = Icons.error_outline;
        headerTitle = 'Doppelte Auftragsnummern in Datei erkannt';
        bannerText =
            'Mehrere Arbeitsblätter innerhalb dieser Excel-Datei verwenden dieselbe Auftragsnummer. Bitte korrigieren Sie die betroffenen Felder, um Überschreibungen zu verhindern.';
        break;
      case ExcelJobMatchScenario.missingFileNameJobNumber:
        headerColor = Colors.amber.shade800;
        headerIcon = Icons.help_outline;
        headerTitle = 'Keine Auftragsnummer im Dateinamen';
        bannerText =
            'Im Dateinamen konnte keine Auftragsnummer erkannt werden. In der Datei wurden ${a.sheets.length} Inspektion(en) gefunden.';
        break;
      case ExcelJobMatchScenario.matchedMostRecent:
        headerColor = Colors.blue.shade700;
        headerIcon = Icons.fact_check_outlined;
        headerTitle = 'Mehrere Inspektionen in Datei gefunden';
        bannerText =
            'Die Auftragsnummer "${a.fileNameJobNumber}" aus dem Dateinamen stimmt mit der neuesten Inspektion überein. Die Datei enthält insgesamt ${a.sheets.length} Inspektionen.';
        break;
      case ExcelJobMatchScenario.matchedOlder:
        headerColor = Colors.indigo.shade700;
        headerIcon = Icons.history;
        headerTitle = 'Auftragsnummer entspricht älterer Inspektion';
        final latestJob = a.mostRecentSheet?.internalJobNumber ?? 'Unbekannt';
        bannerText =
            'Die Auftragsnummer "${a.fileNameJobNumber}" stimmt mit einer älteren Inspektion überein (neueste Inspektion in der Datei: "$latestJob").';
        break;
      case ExcelJobMatchScenario.singleSheetExactMatch:
        headerColor = Colors.blue.shade700;
        headerIcon = Icons.info_outline;
        headerTitle = 'Auftrag bereits vorhanden';
        bannerText =
            'Die Auftragsnummer "${a.fileNameJobNumber}" stimmt mit dem Arbeitsblatt überein, existiert jedoch bereits in der Datenbank.';
        break;
      case ExcelJobMatchScenario.noValidSheets:
        headerColor = Colors.grey.shade700;
        headerIcon = Icons.block;
        headerTitle = 'Keine gültigen Inspektionsblätter';
        bannerText = 'Diese Datei enthält keine gültigen Inspektionsblätter.';
        break;
    }

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: headerColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(headerIcon, color: headerColor, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headerTitle,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  a.fileName,
                  style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.normal),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Metadata summary strip
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: headerColor.withValues(alpha: 0.06),
                  border: Border.all(color: headerColor.withValues(alpha: 0.25)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bannerText,
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _buildInfoChip(
                          Icons.badge_outlined,
                          'Dateiname-Auftrag: ${a.fileNameJobNumber.isNotEmpty ? a.fileNameJobNumber : "Nicht erkannt"}',
                          a.fileNameJobNumber.isNotEmpty
                              ? Colors.blue.shade800
                              : Colors.orange.shade800,
                        ),
                        if (a.projectNumber.isNotEmpty)
                          _buildInfoChip(
                            Icons.folder_outlined,
                            'Projekt: ${a.projectNumber}',
                            Colors.teal.shade800,
                          ),
                        if (a.buildingSection.isNotEmpty)
                          _buildInfoChip(
                            Icons.domain_outlined,
                            'Gebäudeteil: ${a.buildingSection}',
                            Colors.deepPurple.shade700,
                          ),
                        _buildInfoChip(
                          AssetTypeHelper.getIcon(a.assetType),
                          'Typ: $assetPlural',
                          Colors.blueGrey.shade700,
                        ),
                        if (a.fileNameJobAlreadyInDb)
                          _buildInfoChip(
                            Icons.storage,
                            'Dateiname-Auftrag bereits in DB',
                            Colors.purple.shade700,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _buildingSectionController,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: 'Gebäudeteil / Block / Halle (optional)',
                        hintText: 'z. B. Block 2, Halle B-E, Gebäude F',
                        prefixIcon: const Icon(Icons.domain_outlined, size: 18),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    if (a.nearMatchSheetNames.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Hinweis: Ähnliche Auftragsnummer gefunden in: ${a.nearMatchSheetNames.join(", ")}',
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.amber.shade900,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 14),
              Text(
                'Enthaltene Inspektionen in der Datei (${a.sheets.length}):',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),

              // Inspection sheets list
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: a.sheets.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final s = entry.value;
                    final isMatched = a.matchedSheetNames.contains(s.sheetName);
                    final isNearMatch =
                        a.nearMatchSheetNames.contains(s.sheetName);
                    final showInlineEditor = s.isMissingJobNumber ||
                        s.hasDuplicateInternalJobNumber;

                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isMatched
                            ? Colors.green.shade50.withValues(alpha: 0.6)
                            : (idx.isEven
                                ? Colors.white
                                : Colors.grey.shade50),
                        border: idx > 0
                            ? Border(
                                top: BorderSide(color: Colors.grey.shade200))
                            : null,
                      ),
                      child: Row(
                        children: [
                          if (_action == _ResolutionAction.customSheets)
                            Checkbox(
                              value:
                                  _customSelectedSheets.contains(s.sheetName),
                              onChanged: (val) {
                                setState(() {
                                  if (val == true) {
                                    _customSelectedSheets.add(s.sheetName);
                                  } else {
                                    _customSelectedSheets.remove(s.sheetName);
                                  }
                                });
                              },
                            ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      s.sheetName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13),
                                    ),
                                    if (s.isMostRecent)
                                      _buildMiniBadge(
                                          'Neueste', Colors.blue.shade700),
                                    if (isMatched)
                                      _buildMiniBadge(
                                          'Treffer', Colors.green.shade700),
                                    if (isNearMatch)
                                      _buildMiniBadge(
                                          'Ähnlich', Colors.amber.shade800),
                                    if (s.alreadyExistsInDb)
                                      _buildMiniBadge('Bereits in DB',
                                          Colors.purple.shade700),
                                    if (s.hasDuplicateInternalJobNumber)
                                      _buildMiniBadge(
                                          'Duplikat', Colors.red.shade700),
                                    if (s.isMissingJobNumber)
                                      _buildMiniBadge('Fehlt',
                                          Colors.deepOrange.shade700),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Datum: ${DateFormatHelper.formatDate(s.date)}  •  ${s.itemCount} $assetPlural'
                                  '${s.inspectorName.isNotEmpty ? "  •  Monteur: ${s.inspectorName}" : ""}',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.grey.shade700),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (showInlineEditor)
                            SizedBox(
                              width: 155,
                              child: TextField(
                                controller:
                                    _sheetOverrideControllers[s.sheetName],
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  isDense: true,
                                  labelText: 'Auftragsnr.',
                                  hintText: 'z. B. 26-15464-AB',
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 8),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(6)),
                                ),
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.blueGrey.shade50,
                                borderRadius: BorderRadius.circular(6),
                                border:
                                    Border.all(color: Colors.blueGrey.shade200),
                              ),
                              child: Text(
                                s.internalJobNumber,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'monospace'),
                              ),
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),

              const SizedBox(height: 16),
              const Text(
                'Wie möchten Sie fortfahren?',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),

              // Scenario-specific action options
              if (_isCase1NotFound) ..._buildCase1Options(),
              if (_isCase2Matched) ..._buildCase2Options(),
              if (!_isCase1NotFound && !_isCase2Matched)
                ..._buildCase3Or5Options(),

              // Case 7: Existing in DB toggle
              if (a.anySheetExistsInDb || a.fileNameJobAlreadyInDb) ...[
                const Divider(height: 20),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _skipExistingInDb,
                  onChanged: (v) =>
                      setState(() => _skipExistingInDb = v ?? true),
                  title: const Text(
                    'Bereits in der Datenbank vorhandene Aufträge überspringen',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(
                    _skipExistingInDb
                        ? 'Sicherer Modus: Bestehende Aufträge bleiben unverändert.'
                        : 'Achtung: Bestehende Aufträge werden mit den Daten aus der Datei aktualisiert.',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: _skipExistingInDb
                            ? Colors.grey.shade700
                            : Colors.orange.shade800),
                  ),
                ),
              ],

              // Batch shortcut for Case 2
              if (_isCase2Matched &&
                  widget.hasMoreFilesInBatch &&
                  (_action == _ResolutionAction.onlyMatched ||
                      _action == _ResolutionAction.importAll)) ...[
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _applyToSubsequentMatched,
                  onChanged: (v) =>
                      setState(() => _applyToSubsequentMatched = v ?? false),
                  title: const Text(
                    'Diese Auswahl für weitere passende Dateien in diesem Durchlauf anwenden',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ],

              if (validationError != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error, size: 16, color: Colors.red.shade700),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          validationError,
                          style: TextStyle(
                              fontSize: 12, color: Colors.red.shade900),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(
            ExcelImportPlan.skip(reason: 'Vom Benutzer abgebrochen'),
          ),
          child: const Text('Überspringen'),
        ),
        ElevatedButton.icon(
          onPressed: validationError == null ? _confirm : null,
          icon: Icon(
            _action == _ResolutionAction.skip
                ? Icons.skip_next
                : Icons.check_circle_outline,
            size: 18,
          ),
          label: Text(_action == _ResolutionAction.skip
              ? 'Datei überspringen'
              : 'Auswahl ausführen'),
          style: ElevatedButton.styleFrom(
            backgroundColor: _action == _ResolutionAction.skip
                ? Colors.orange.shade700
                : Colors.blue.shade700,
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildCase1Options() {
    final a = widget.analysis;
    final latest = a.mostRecentSheet;

    return [
      // Option 1.1: Skip
      _buildOptionCard(
        value: _ResolutionAction.skip,
        title: '1. Migration überspringen',
        subtitle:
            'Datei nicht importieren (z. B. falls der Dateiname versehentlich geändert wurde).',
      ),
      const SizedBox(height: 8),

      // Option 1.2: Create new inspection from most recent
      _buildOptionCard(
        value: _ResolutionAction.createNew,
        title: '2. Neuen Auftrag aus neuester Inspektion erstellen',
        subtitle: latest != null
            ? 'Erstellt einen neuen Auftrag auf Basis von "${latest.sheetName}" (${latest.internalJobNumber.isNotEmpty ? latest.internalJobNumber : "ohne Nr."}, ${DateFormatHelper.formatDate(latest.date)}).'
            : 'Erstellt einen neuen Auftrag aus der neuesten Inspektion.',
        extraContent: _action == _ResolutionAction.createNew
            ? _buildCreateNewSubControls()
            : null,
      ),
      const SizedBox(height: 8),

      // Option 1.3: Replace existing sheet job number
      _buildOptionCard(
        value: _ResolutionAction.replaceSheet,
        title:
            '3. Auftragsnummer eines Arbeitsblatts durch "${a.fileNameJobNumber}" ersetzen',
        subtitle:
            'Ersetzt die Auftragsnummer des gewählten Blatts beim Import (die Excel-Datei bleibt unverändert).',
        extraContent: _action == _ResolutionAction.replaceSheet
            ? _buildReplaceSubControls()
            : null,
      ),
    ];
  }

  List<Widget> _buildCase2Options() {
    final a = widget.analysis;
    return [
      _buildOptionCard(
        value: _ResolutionAction.onlyMatched,
        title: 'Nur Auftrag "${a.fileNameJobNumber}" importieren',
        subtitle:
            'Importiert ausschließlich das zur Dateinamen-Auftragsnummer passende Arbeitsblatt (${a.matchedSheetNames.join(", ")}).',
      ),
      if (a.sheets.length > 1) ...[
        const SizedBox(height: 8),
        _buildOptionCard(
          value: _ResolutionAction.importAll,
          title: 'Alle ${a.sheets.length} Inspektionen aus der Datei importieren',
          subtitle:
              'Importiert jede enthaltene Inspektion unter ihrer eigenen Auftragsnummer (vollständige Historie).',
        ),
        const SizedBox(height: 8),
        _buildOptionCard(
          value: _ResolutionAction.customSheets,
          title: 'Bestimmte Arbeitsblätter manuell auswählen',
          subtitle: 'Aktivieren Sie oben in der Liste die gewünschten Blätter.',
        ),
      ],
      const SizedBox(height: 8),
      _buildOptionCard(
        value: _ResolutionAction.skip,
        title: 'Migration für diese Datei überspringen',
        subtitle: 'Es werden keine Daten aus dieser Datei importiert.',
      ),
    ];
  }

  List<Widget> _buildCase3Or5Options() {
    final a = widget.analysis;
    return [
      _buildOptionCard(
        value: _ResolutionAction.importAll,
        title: 'Alle ${a.sheets.length} Inspektionen aus der Datei importieren',
        subtitle:
            'Importiert alle Arbeitsblätter unter ihren jeweiligen (ggf. oben korrigierten) Auftragsnummern.',
      ),
      const SizedBox(height: 8),
      _buildOptionCard(
        value: _ResolutionAction.customSheets,
        title: 'Bestimmte Arbeitsblätter auswählen',
        subtitle: 'Wählen Sie oben in der Liste gezielt einzelne Blätter aus.',
      ),
      const SizedBox(height: 8),
      _buildOptionCard(
        value: _ResolutionAction.createNew,
        title: 'Neuen Auftrag aus neuester Inspektion erstellen',
        subtitle:
            'Vergeben Sie eine neue Auftragsnummer und übernehmen Sie die Daten der neuesten Inspektion.',
        extraContent: _action == _ResolutionAction.createNew
            ? _buildCreateNewSubControls()
            : null,
      ),
      const SizedBox(height: 8),
      _buildOptionCard(
        value: _ResolutionAction.skip,
        title: 'Migration für diese Datei überspringen',
        subtitle: 'Es werden keine Daten aus dieser Datei importiert.',
      ),
    ];
  }

  Widget _buildCreateNewSubControls() {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _newJobController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'Neue Auftragsnummer',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: InkWell(
                  onTap: _pickNewDate,
                  child: InputDecorator(
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Datum',
                      suffixIcon: const Icon(Icons.calendar_today, size: 16),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6)),
                    ),
                    child: Text(
                      DateFormatHelper.formatDate(_newDate),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<NewInspectionCloneMode>(
            initialValue: _cloneMode,
            isExpanded: true,
            isDense: true,
            decoration: InputDecoration(
              labelText: 'Datenübernahme für neuen Auftrag',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
            ),
            items: const [
              DropdownMenuItem(
                value: NewInspectionCloneMode.wartung,
                child: Text(
                  'Wartung (Stammdaten klonen, 0 Mängel, Status Offen)',
                  style: TextStyle(fontSize: 12.5),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              DropdownMenuItem(
                value: NewInspectionCloneMode.reparatur,
                child: Text(
                  'Reparatur / Mängelbeseitigung (inkl. offener Mängel & Notizen)',
                  style: TextStyle(fontSize: 12.5),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              DropdownMenuItem(
                value: NewInspectionCloneMode.exactCopy,
                child: Text(
                  '1:1 Kopie der neuesten Inspektion',
                  style: TextStyle(fontSize: 12.5),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _cloneMode = v);
            },
          ),
          const SizedBox(height: 8),
          RadioGroup<bool>(
            groupValue: _createNewIncludeAllSheets,
            onChanged: (v) =>
                setState(() => _createNewIncludeAllSheets = v ?? false),
            child: Column(
              children: [
                const RadioListTile<bool>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  title: Text('Nur den neu erstellten Auftrag importieren',
                      style: TextStyle(fontSize: 12.5)),
                ),
                RadioListTile<bool>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: true,
                  title: Text(
                      'Neuen Auftrag + alle ${widget.analysis.sheets.length} vorhandenen Inspektionen aus der Datei importieren',
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReplaceSubControls() {
    final a = widget.analysis;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _replaceTargetSheet,
            isExpanded: true,
            isDense: true,
            decoration: InputDecoration(
              labelText: 'Arbeitsblatt, dessen Auftragsnummer ersetzt wird',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
            ),
            items: a.sheets.map((s) {
              final jobText = s.internalJobNumber.isNotEmpty
                  ? s.internalJobNumber
                  : 'ohne Nr.';
              return DropdownMenuItem<String>(
                value: s.sheetName,
                child: Text(
                  '${s.sheetName}  ($jobText → ${a.fileNameJobNumber})',
                  style: const TextStyle(fontSize: 12.5),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: (v) => setState(() => _replaceTargetSheet = v),
          ),
          const SizedBox(height: 8),
          RadioGroup<bool>(
            groupValue: _replaceIncludeOtherSheets,
            onChanged: (v) =>
                setState(() => _replaceIncludeOtherSheets = v ?? false),
            child: Column(
              children: [
                const RadioListTile<bool>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  title: Text('Nur den ersetzten Auftrag importieren',
                      style: TextStyle(fontSize: 12.5)),
                ),
                if (a.sheets.length > 1)
                  RadioListTile<bool>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    title: Text(
                        'Ersetzten Auftrag + alle anderen ${a.sheets.length - 1} Inspektionen aus der Datei importieren',
                        style: const TextStyle(fontSize: 12.5)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionCard({
    required _ResolutionAction value,
    required String title,
    required String subtitle,
    Widget? extraContent,
  }) {
    final bool selected = _action == value;
    return Material(
      color: selected
          ? Colors.blue.shade50.withValues(alpha: 0.55)
          : Colors.white,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: selected ? Colors.blue.shade500 : Colors.grey.shade300,
          width: selected ? 1.5 : 1,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _action = value),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RadioGroup<_ResolutionAction>(
                    groupValue: _action,
                    onChanged: (v) {
                      if (v != null) setState(() => _action = v);
                    },
                    child: Radio<_ResolutionAction>(
                      value: value,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? Colors.blue.shade900
                                : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                              fontSize: 11.5, color: Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (extraContent != null)
                Padding(
                  padding: const EdgeInsets.only(left: 28),
                  child: extraContent,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoChip(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: TextStyle(
                  fontSize: 11.5, color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style:
            TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.bold),
      ),
    );
  }
}
