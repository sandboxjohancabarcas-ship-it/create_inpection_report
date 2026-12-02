import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/gate_options_service.dart';
import '../services/local_database_service.dart';
import '../widgets/barcode_scanner_dialog.dart';
import '../widgets/editable_dropdown_field.dart';
import '../widgets/master_portal_home_button.dart';
import 'gate_error_management_page.dart';

class GateInspectionPage extends StatefulWidget {
  final int gateSystemId;
  final int inspectionId;
  final bool isManagerMode;
  final bool isReadOnly;

  const GateInspectionPage({
    super.key,
    required this.gateSystemId,
    required this.inspectionId,
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<GateInspectionPage> createState() => _GateInspectionPageState();
}

class _GateInspectionPageState extends State<GateInspectionPage> {
  final _formKey = GlobalKey<FormState>();

  GateSystem? _gateSystem;
  int? _inspectionGateId;
  List<GateInspectionSetting> _settings = [];
  Map<String, int> _defectCountBySetting = {};
  int _totalDefects = 0;
  bool _isLoading = true;
  bool _isSaving = false;

  // Section 1: Inspektionsdaten (Metadata - identical to Door, Window, RWA)
  late TextEditingController _customerNameCtrl;
  late TextEditingController _customerAddressCtrl;
  late TextEditingController _contactPersonCtrl;
  late TextEditingController _jobNumberCtrl;
  late TextEditingController _projectNumberCtrl;
  late TextEditingController _inspectorNameCtrl;
  DateTime _inspectionDate = DateTime.now();

  // Section 2: Tor-System (Identification & Technical Specs)
  late TextEditingController _aliasCtrl;
  late TextEditingController _gateNumberCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _serialNumberCtrl;
  late TextEditingController _systemNotesCtrl;

  String _templateType = GateSystem.templateSchiebetor;
  String _gateCategory = '';
  String _manufacturer = '';
  String _gateType = '';
  String _manufactureYear = '';
  String _driveType = '';
  String _controlType = '';
  String _safetyEquipment = '';
  String _optionalEquipment = '';

  // Section 3: Einrichtung / Prüfcheckliste annotations keyed by row index key
  final Map<String, TextEditingController> _annotationControllers = {};

  bool get _canSave => !widget.isReadOnly;

  @override
  void initState() {
    super.initState();
    _customerNameCtrl = TextEditingController();
    _customerAddressCtrl = TextEditingController();
    _contactPersonCtrl = TextEditingController();
    _jobNumberCtrl = TextEditingController();
    _projectNumberCtrl = TextEditingController();
    _inspectorNameCtrl = TextEditingController();

    _aliasCtrl = TextEditingController();
    _gateNumberCtrl = TextEditingController();
    _locationCtrl = TextEditingController();
    _serialNumberCtrl = TextEditingController();
    _systemNotesCtrl = TextEditingController();

    _loadData();
  }

  @override
  void dispose() {
    _customerNameCtrl.dispose();
    _customerAddressCtrl.dispose();
    _contactPersonCtrl.dispose();
    _jobNumberCtrl.dispose();
    _projectNumberCtrl.dispose();
    _inspectorNameCtrl.dispose();

    _aliasCtrl.dispose();
    _gateNumberCtrl.dispose();
    _locationCtrl.dispose();
    _serialNumberCtrl.dispose();
    _systemNotesCtrl.dispose();

    for (final c in _annotationControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _controllerKey(int index, GateInspectionSetting s) =>
      '${index}_${s.settingName}';

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      await GateOptionsService.ensureLoaded();

      // 1. Load Inspection Metadata
      final insp = widget.isManagerMode
          ? await DatabaseService.getInspectionById(widget.inspectionId)
          : await LocalDatabaseService.getInspectionById(widget.inspectionId);

      if (insp != null) {
        _customerNameCtrl.text = (insp['clientName'] ?? '').toString();
        _customerAddressCtrl.text = (insp['objectAddress'] ?? '').toString();
        _contactPersonCtrl.text = (insp['contactPerson'] ?? '').toString();
        _jobNumberCtrl.text = (insp['jobNumber'] ?? '').toString();
        _projectNumberCtrl.text = (insp['projectNumber'] ?? '').toString();
        _inspectorNameCtrl.text = (insp['inspectorName'] ?? '').toString();
        final rawDate = insp['date']?.toString();
        if (rawDate != null && rawDate.isNotEmpty) {
          try {
            _inspectionDate = DateTime.parse(rawDate);
          } catch (_) {}
        }
      }

      // 2. Load Gate System & Junctions
      GateSystem? gate;
      List<Map<String, dynamic>> junctions = [];
      if (widget.isManagerMode) {
        gate = await DatabaseService.getGateSystemById(widget.gateSystemId);
        junctions = await DatabaseService.getInspectionGatesByInspectionId(
            widget.inspectionId);
      } else {
        gate =
            await LocalDatabaseService.getGateSystemById(widget.gateSystemId);
        junctions = await LocalDatabaseService.getInspectionGatesByInspectionId(
            widget.inspectionId);
      }

      if (gate != null) {
        _aliasCtrl.text = gate.gateAlias ?? '';
        _gateNumberCtrl.text = gate.gateNumber;
        if (_customerAddressCtrl.text.isEmpty &&
            gate.objectAddress.isNotEmpty) {
          _customerAddressCtrl.text = gate.objectAddress;
        }
        _locationCtrl.text = gate.location;
        _serialNumberCtrl.text = gate.serialNumber;
        _systemNotesCtrl.text = gate.notes;

        _templateType = gate.templateType;
        _gateCategory = gate.gateCategory.isNotEmpty
            ? gate.gateCategory
            : GateSystem.defaultCategoryForTemplate(_templateType);
        _manufacturer = gate.manufacturer;
        _gateType = gate.gateType;
        _manufactureYear = gate.manufactureYear;
        _driveType = gate.driveType;
        _controlType = gate.controlType;
        _safetyEquipment = gate.safetyEquipment;
        _optionalEquipment = gate.optionalEquipment;
      }

      // 3. Find or create inspection_gate junction
      final j = junctions
          .where((m) => m['gateSystemId'] == widget.gateSystemId)
          .firstOrNull;
      int junctionId;
      if (j != null) {
        junctionId = j['id'] as int;
      } else {
        final newJ = InspectionGate(
          inspectionId: widget.inspectionId,
          gateSystemId: widget.gateSystemId,
          status: 'InProgress',
          notes: '',
        );
        junctionId = widget.isManagerMode
            ? await DatabaseService.insertInspectionGate(newJ.toMap())
            : await LocalDatabaseService.insertInspectionGate(newJ.toMap());
      }

      // 4. Load checklist settings
      List<GateInspectionSetting> loadedSettings = widget.isManagerMode
          ? await DatabaseService.getGateInspectionSettings(junctionId)
          : await LocalDatabaseService.getGateInspectionSettings(junctionId);

      if (loadedSettings.isEmpty) {
        final sections = GateOptionsService.getChecklistSections(_templateType);
        int order = 0;
        for (final sec in sections) {
          for (final item in sec.items) {
            loadedSettings.add(GateInspectionSetting(
              inspectionGateId: junctionId,
              categoryName: sec.category,
              settingName: item,
              result: GateInspectionSetting.resultOk,
              rawResult: 'i.O.',
              annotation: '',
              sortOrder: order++,
            ));
          }
        }
        if (widget.isManagerMode) {
          await DatabaseService.saveGateInspectionSettings(
              junctionId, loadedSettings);
        } else {
          await LocalDatabaseService.saveGateInspectionSettings(
              junctionId, loadedSettings);
        }
      }

      // 5. Load defects
      final errors = widget.isManagerMode
          ? await DatabaseService.getInspectionGateErrors(junctionId)
          : await LocalDatabaseService.getInspectionGateErrors(junctionId);

      final counts = <String, int>{};
      for (final err in errors) {
        counts[err.settingName] = (counts[err.settingName] ?? 0) + 1;
      }

      // 6. Setup annotation controllers
      for (final c in _annotationControllers.values) {
        c.dispose();
      }
      _annotationControllers.clear();
      for (int i = 0; i < loadedSettings.length; i++) {
        final s = loadedSettings[i];
        _annotationControllers[_controllerKey(i, s)] =
            TextEditingController(text: s.annotation);
      }

      if (mounted) {
        setState(() {
          _gateSystem = gate;
          _inspectionGateId = junctionId;
          _settings = loadedSettings;
          _defectCountBySetting = counts;
          _totalDefects = errors.length;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Fehler beim Laden: $e'),
              backgroundColor: Colors.red),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _refreshDefectsOnly() async {
    final junctionId = _inspectionGateId;
    if (junctionId == null) return;
    try {
      final errors = widget.isManagerMode
          ? await DatabaseService.getInspectionGateErrors(junctionId)
          : await LocalDatabaseService.getInspectionGateErrors(junctionId);
      final counts = <String, int>{};
      for (final err in errors) {
        counts[err.settingName] = (counts[err.settingName] ?? 0) + 1;
      }
      if (mounted) {
        setState(() {
          _defectCountBySetting = counts;
          _totalDefects = errors.length;
        });
      }
    } catch (_) {}
  }

  Future<void> _updateSettingResult(int index, String newResult) async {
    if (widget.isReadOnly) return;
    final current = _settings[index];
    final updated = current.copyWith(
      result: newResult,
      rawResult: GateInspectionSetting.defaultRawResultFor(newResult),
    );

    setState(() {
      _settings[index] = updated;
    });

    final junctionId = _inspectionGateId;
    if (junctionId != null) {
      if (widget.isManagerMode) {
        await DatabaseService.saveGateInspectionSettings(junctionId, _settings);
      } else {
        await LocalDatabaseService.saveGateInspectionSettings(
            junctionId, _settings);
      }
    }

    if (newResult == GateInspectionSetting.resultDefect) {
      _openDefectManagement(current.settingName);
    }
  }

  Future<void> _saveAll() async {
    final junctionId = _inspectionGateId;
    if (widget.isReadOnly || junctionId == null) return;
    setState(() => _isSaving = true);
    try {
      // 1. Save Inspection Metadata
      final dateStr = DateFormat('yyyy-MM-dd').format(_inspectionDate);
      final inspectionData = <String, dynamic>{
        'inspectionId': widget.inspectionId,
        'clientName': _customerNameCtrl.text.trim(),
        'objectAddress': _customerAddressCtrl.text.trim(),
        'contactPerson': _contactPersonCtrl.text.trim(),
        'jobNumber': _jobNumberCtrl.text.trim(),
        'projectNumber': _projectNumberCtrl.text.trim(),
        'inspectorName': _inspectorNameCtrl.text.trim(),
        'date': dateStr,
      };
      if (widget.isManagerMode) {
        await DatabaseService.updateInspection(inspectionData);
      } else {
        await LocalDatabaseService.updateInspection(inspectionData);
      }

      // 2. Save Checklist Settings
      final updatedSettings = <GateInspectionSetting>[];
      bool hasDefects = false;
      for (int i = 0; i < _settings.length; i++) {
        final s = _settings[i];
        final ann =
            _annotationControllers[_controllerKey(i, s)]?.text.trim() ?? '';
        if (s.result == GateInspectionSetting.resultDefect) hasDefects = true;
        updatedSettings.add(s.copyWith(annotation: ann, sortOrder: i));
      }

      if (widget.isManagerMode) {
        await DatabaseService.saveGateInspectionSettings(
            junctionId, updatedSettings);
      } else {
        await LocalDatabaseService.saveGateInspectionSettings(
            junctionId, updatedSettings);
      }

      // 3. Save GateSystem properties
      if (_gateSystem != null) {
        final updatedGate = _gateSystem!.copyWith(
          gateAlias: _aliasCtrl.text.trim(),
          gateNumber: _gateNumberCtrl.text.trim(),
          objectAddress: _customerAddressCtrl.text.trim().isNotEmpty
              ? _customerAddressCtrl.text.trim()
              : _gateSystem!.objectAddress,
          location: _locationCtrl.text.trim(),
          templateType: _templateType,
          gateCategory: _gateCategory,
          manufacturer: _manufacturer,
          gateType: _gateType,
          manufactureYear: _manufactureYear,
          serialNumber: _serialNumberCtrl.text.trim(),
          driveType: _driveType,
          controlType: _controlType,
          safetyEquipment: _safetyEquipment,
          optionalEquipment: _optionalEquipment,
          notes: _systemNotesCtrl.text.trim(),
          gateFunctionOK: !hasDefects && _totalDefects == 0,
        );

        final newStatus =
            (!hasDefects && _totalDefects == 0) ? 'Geprüft' : 'Mängel';

        if (widget.isManagerMode) {
          await DatabaseService.updateGateSystem(updatedGate);
          await DatabaseService.updateInspectionGateStatus(
            inspectionId: widget.inspectionId,
            gateSystemId: widget.gateSystemId,
            status: newStatus,
            notes: _systemNotesCtrl.text.trim(),
          );
        } else {
          await LocalDatabaseService.updateGateSystem(updatedGate);
          await LocalDatabaseService.updateInspectionGateStatus(
            inspectionId: widget.inspectionId,
            gateSystemId: widget.gateSystemId,
            status: newStatus,
            notes: _systemNotesCtrl.text.trim(),
          );
        }
        _gateSystem = updatedGate;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tor-Prüfung erfolgreich gespeichert!'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Fehler beim Speichern: $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _openDefectManagement(String settingName) async {
    final junctionId = _inspectionGateId;
    if (junctionId == null) return;
    final gateId = _gateSystem?.id ?? widget.gateSystemId;
    final gateAlias = _gateSystem?.displayAlias ?? _aliasCtrl.text;

    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => GateErrorManagementPage(
          gateSystemId: gateId,
          gateAlias: gateAlias,
          templateType: _templateType,
          inspectionId: widget.inspectionId,
          inspectionGateId: junctionId,
          initialSettingName: settingName,
          isManagerMode: widget.isManagerMode,
          isReadOnly: widget.isReadOnly,
        ),
      ),
    );
    if (changed == true) {
      await _refreshDefectsOnly();
    }
  }

  Future<void> _scanBarcode() async {
    final scanned = await BarcodeScannerDialog.show(
      context,
      title: 'Tor-Barcode scannen',
    );
    if (scanned != null && scanned.trim().isNotEmpty) {
      setState(() {
        _aliasCtrl.text = scanned.trim();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final gate = _gateSystem;
    final title = gate?.displayAlias ?? 'Tor-Prüfung';

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          MasterPortalHomeButton(isManagerMode: widget.isManagerMode),
        ],
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Action Buttons (same layout as Door, Window, RWA)
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _canSave ? _saveAll : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            _canSave ? Colors.orange : Colors.grey.shade400,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Text(
                          widget.isReadOnly ? 'Schreibgeschützt' : 'Speichern'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => _openDefectManagement(''),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.report_problem_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(_totalDefects > 0
                              ? 'Mängel ($_totalDefects)'
                              : 'Fehler verwalten'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              if (_totalDefects > 0) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    border: Border.all(color: Colors.amber.shade400),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded,
                          color: Colors.amber.shade900, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Es wurden $_totalDefects Mängel an diesem Tor dokumentiert. Details siehe "Fehler verwalten".',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.amber.shade900,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),

              // ── 1. INSPEKTIONSDATEN ─────────────────────────────────────────
              const Text(
                'Inspektionsdaten',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),

              TextField(
                controller: _customerNameCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Kundenname',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              TextField(
                controller: _customerAddressCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Kundenadresse / Objektadresse',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              TextField(
                controller: _contactPersonCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Ansprechpartner',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              TextField(
                controller: _jobNumberCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Auftragsnummer',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              TextField(
                controller: _projectNumberCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Projektnummer',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              TextField(
                controller: _inspectorNameCtrl,
                enabled: widget.isManagerMode && !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Inspektor',
                  helperText: !widget.isManagerMode
                      ? 'Schreibgeschützt für Inspektor'
                      : null,
                ),
              ),
              ListTile(
                title: Text(
                  'Inspektionsdatum: ${DateFormat('dd.MM.yyyy').format(_inspectionDate)}',
                ),
                subtitle: !widget.isManagerMode
                    ? const Text('Schreibgeschützt für Inspektor',
                        style: TextStyle(fontSize: 12, color: Colors.grey))
                    : null,
                trailing: IconButton(
                  icon: const Icon(Icons.calendar_today),
                  onPressed: (widget.isManagerMode && !widget.isReadOnly)
                      ? () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _inspectionDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (picked != null) {
                            setState(() => _inspectionDate = picked);
                          }
                        }
                      : null,
                ),
              ),

              const SizedBox(height: 20),

              // ── 2. TOR-SYSTEM ───────────────────────────────────────────────
              const Text(
                'Tor-System',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),

              TextField(
                controller: _aliasCtrl,
                enabled: !widget.isReadOnly,
                decoration: InputDecoration(
                  labelText: 'Tor-Alias / Barcode',
                  helperText: 'Physischer Barcode / Kennzeichnung des Tors',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner,
                        color: Colors.deepPurple),
                    tooltip: 'Barcode / QR-Code scannen',
                    onPressed: widget.isReadOnly ? null : _scanBarcode,
                  ),
                ),
              ),
              TextField(
                controller: _gateNumberCtrl,
                enabled: !widget.isReadOnly,
                decoration: const InputDecoration(
                    labelText: 'Tor-Nr. (z.B. F0110, G040, C0322, 47)'),
              ),
              TextField(
                controller: _locationCtrl,
                enabled: !widget.isReadOnly,
                decoration:
                    const InputDecoration(labelText: 'Standort / Gebäude / Bereich'),
              ),
              const SizedBox(height: 12),

              EditableDropdownField(
                label: 'Tor-Kategorie',
                currentValue: _gateCategory,
                options: GateOptionsService.getOptions('gateCategories'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _gateCategory = val);
                        GateOptionsService.addCustomOption(
                            'gateCategories', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Hersteller',
                currentValue: _manufacturer,
                options: GateOptionsService.getOptions('manufacturers'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _manufacturer = val);
                        GateOptionsService.addCustomOption(
                            'manufacturers', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Tortyp / Modell',
                currentValue: _gateType,
                options: GateOptionsService.getOptions('gateTypes'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _gateType = val);
                        GateOptionsService.addCustomOption('gateTypes', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Baujahr',
                currentValue: _manufactureYear,
                options: GateOptionsService.getOptions('manufactureYears'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _manufactureYear = val);
                        GateOptionsService.addCustomOption(
                            'manufactureYears', val);
                      }
                    : (_) {},
              ),
              TextField(
                controller: _serialNumberCtrl,
                enabled: !widget.isReadOnly,
                decoration: const InputDecoration(
                    labelText: 'Herstell-Nr. / Serien-Nr.'),
              ),
              const SizedBox(height: 8),
              EditableDropdownField(
                label: 'Antriebsart',
                currentValue: _driveType,
                options: GateOptionsService.getOptions('driveTypes'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _driveType = val);
                        GateOptionsService.addCustomOption('driveTypes', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Steuerungstyp',
                currentValue: _controlType,
                options: GateOptionsService.getOptions('controlTypes'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _controlType = val);
                        GateOptionsService.addCustomOption('controlTypes', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Sicherheitseinrichtung',
                currentValue: _safetyEquipment,
                options: GateOptionsService.getOptions('safetyEquipment'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _safetyEquipment = val);
                        GateOptionsService.addCustomOption(
                            'safetyEquipment', val);
                      }
                    : (_) {},
              ),
              EditableDropdownField(
                label: 'Optionale Ausstattung',
                currentValue: _optionalEquipment,
                options: GateOptionsService.getOptions('optionalEquipment'),
                onChanged: !widget.isReadOnly
                    ? (val) {
                        setState(() => _optionalEquipment = val);
                        GateOptionsService.addCustomOption(
                            'optionalEquipment', val);
                      }
                    : (_) {},
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _systemNotesCtrl,
                enabled: !widget.isReadOnly,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Allgemeine Bemerkungen zum Tor',
                  hintText: 'Freie Notizen zum Tor, Standortbesonderheiten...',
                ),
              ),

              const SizedBox(height: 20),

              // ── 3. EINRICHTUNG / PRÜFCHECKLISTE (4 Status Buttons) ──────────
              const Text(
                'Einrichtung / Prüfcheckliste',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '${_settings.length} Prüfpunkte (${GateSystem.defaultCategoryForTemplate(_templateType)}) – Status: i.O. / Mangel / n.v. / n.e.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              ..._buildGroupedSettingsWidgets(),

              const SizedBox(height: 16),

              // Bottom Save Button
              if (!widget.isReadOnly) ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.save),
                    label: const Text('Speichern & Übernehmen'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _saveAll,
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGroupedSettingsWidgets() {
    final widgets = <Widget>[];
    String? lastCategory;
    for (int i = 0; i < _settings.length; i++) {
      final s = _settings[i];
      if (s.categoryName.isNotEmpty && s.categoryName != lastCategory) {
        lastCategory = s.categoryName;
        widgets.add(
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 10, bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              s.categoryName,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: Colors.black87,
              ),
            ),
          ),
        );
      }
      widgets.add(_buildSettingItem(s, i));
    }
    return widgets;
  }

  Widget _buildSettingItem(GateInspectionSetting setting, int index) {
    final defectCount = _defectCountBySetting[setting.settingName] ?? 0;
    final isDefect =
        setting.result == GateInspectionSetting.resultDefect || defectCount > 0;
    final isOk =
        setting.result == GateInspectionSetting.resultOk && defectCount == 0;
    final isNotPresent =
        setting.result == GateInspectionSetting.resultNotPresent;
    final isNotRequired =
        setting.result == GateInspectionSetting.resultNotRequired;

    final controller = _annotationControllers.putIfAbsent(
      _controllerKey(index, setting),
      () => TextEditingController(text: setting.annotation),
    );

    Color itemBorderColor = Colors.grey.shade300;
    Color itemBgColor = Colors.white;
    if (isDefect) {
      itemBorderColor = Colors.red.shade400;
      itemBgColor = Colors.red.shade50.withValues(alpha: 0.3);
    } else if (isOk) {
      itemBorderColor = Colors.green.shade400;
      itemBgColor = Colors.green.shade50.withValues(alpha: 0.2);
    } else if (isNotRequired) {
      itemBorderColor = Colors.blueGrey.shade300;
      itemBgColor = Colors.blueGrey.shade50.withValues(alpha: 0.25);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: itemBgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: itemBorderColor, width: isDefect ? 1.5 : 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Text(
                setting.settingName,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(width: 8),
              _buildSegmentButton(
                'i.O.',
                isOk,
                Colors.green,
                () => _updateSettingResult(index, GateInspectionSetting.resultOk),
              ),
              _buildSegmentButton(
                'Mangel',
                isDefect,
                Colors.red,
                () => _updateSettingResult(
                    index, GateInspectionSetting.resultDefect),
              ),
              _buildSegmentButton(
                'n.v.',
                isNotPresent,
                Colors.grey.shade700,
                () => _updateSettingResult(
                    index, GateInspectionSetting.resultNotPresent),
              ),
              _buildSegmentButton(
                'n.e.',
                isNotRequired,
                Colors.blueGrey,
                () => _updateSettingResult(
                    index, GateInspectionSetting.resultNotRequired),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  enabled: !widget.isReadOnly,
                  decoration: InputDecoration(
                    labelText:
                        'Anmerkungen (z.B. Messwerte, Ausstattung, Mangelbeschreibung)',
                    labelStyle: const TextStyle(fontSize: 11),
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Badge(
                  label: Text('$defectCount'),
                  isLabelVisible: defectCount > 0,
                  child: Icon(
                    Icons.warning_amber_rounded,
                    color: defectCount > 0 ? Colors.red : Colors.grey.shade600,
                  ),
                ),
                tooltip: 'Mängel für "${setting.settingName}" erfassen',
                onPressed: () => _openDefectManagement(setting.settingName),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentButton(
    String label,
    bool isSelected,
    Color activeColor,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: widget.isReadOnly ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.15)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? activeColor : Colors.grey.shade400,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? activeColor : Colors.grey.shade700,
          ),
        ),
      ),
    );
  }
}
