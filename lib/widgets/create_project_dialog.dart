import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../utils/building_section_helper.dart';

/// Dialog enabling the Manager or Inspector to create a new Project or prepare a new Auftrag
/// ("Wartung" or "Reparatur"), pre-filled with door/window specifications from the
/// latest inspection or as a blank template.
class CreateProjectDialog extends StatefulWidget {
  final String? initialProjectNumber;
  final String? initialObjectAddress;
  final String? initialBuildingSection;
  final String? initialClientName;
  final String initialOrderType;
  final String initialAssetType;
  final bool isInspectorMode;
  final int? sourceInspectionId;

  const CreateProjectDialog({
    super.key,
    this.initialProjectNumber,
    this.initialObjectAddress,
    this.initialBuildingSection,
    this.initialClientName,
    this.initialOrderType = 'Wartung',
    this.initialAssetType = 'door',
    this.isInspectorMode = false,
    this.sourceInspectionId,
  });

  /// Static helper to display the dialog easily and return boolean success
  static Future<bool?> show(
    BuildContext context, {
    String? initialProjectNumber,
    String? initialObjectAddress,
    String? initialBuildingSection,
    String? initialClientName,
    String initialOrderType = 'Wartung',
    String initialAssetType = 'door',
    bool isInspectorMode = false,
    int? sourceInspectionId,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => CreateProjectDialog(
        initialProjectNumber: initialProjectNumber,
        initialObjectAddress: initialObjectAddress,
        initialBuildingSection: initialBuildingSection,
        initialClientName: initialClientName,
        initialOrderType: initialOrderType,
        initialAssetType: initialAssetType,
        isInspectorMode: isInspectorMode,
        sourceInspectionId: sourceInspectionId,
      ),
    );
  }

  @override
  State<CreateProjectDialog> createState() => _CreateProjectDialogState();
}

class _CreateProjectDialogState extends State<CreateProjectDialog> {
  final _formKey = GlobalKey<FormState>();
  final _projectNumberController = TextEditingController();
  final _objectAddressController = TextEditingController();
  final _buildingSectionController = TextEditingController();
  final _clientNameController = TextEditingController();
  final _jobNumberController = TextEditingController();
  final _contactPersonController = TextEditingController();
  final _inspectorNameController = TextEditingController();

  DateTime _selectedDate = DateTime.now();
  DateTime _selectedRepairDate = DateTime.now();
  String _orderType = 'Wartung'; // 'Wartung' or 'Reparatur'
  String _assetType = 'door';
  bool _clonePreviousDoors = true;
  bool _exportImmediately = true;
  bool _isSaving = false;
  List<Map<String, String>> _existingProjects = [];
  List<String> _existingSections = [];
  bool _hasExistingInspection = false;

  @override
  void initState() {
    super.initState();
    _projectNumberController.text = widget.initialProjectNumber ?? '';
    _objectAddressController.text = widget.initialObjectAddress ?? '';
    _buildingSectionController.text = widget.initialBuildingSection ?? '';
    _clientNameController.text = widget.initialClientName ?? '';
    _orderType = widget.initialOrderType;
    final initialLower = widget.initialAssetType.trim().toLowerCase();
    _assetType = (initialLower == 'window')
        ? 'window'
        : (initialLower == 'rwa' ? 'rwa' : 'door');
    _clonePreviousDoors = widget.initialProjectNumber != null ||
        widget.sourceInspectionId != null;
    if (widget.isInspectorMode) {
      _exportImmediately = false;
    }
    _loadExistingProjects();
  }

  Future<void> _loadExistingProjects() async {
    try {
      if (widget.isInspectorMode) {
        final projects = await LocalDatabaseService.getAllLocalProjects();
        Map<String, dynamic>? baseInsp;
        if (widget.sourceInspectionId != null) {
          baseInsp = await LocalDatabaseService.getInspectionById(
              widget.sourceInspectionId!);
        }

        if (mounted) {
          setState(() {
            _existingProjects = projects;
            _exportImmediately = false;
            if (baseInsp != null) {
              _projectNumberController.text =
                  baseInsp['projectNumber']?.toString() ?? '';
              _objectAddressController.text =
                  baseInsp['objectAddress']?.toString() ?? '';
              if (_buildingSectionController.text.trim().isEmpty) {
                _buildingSectionController.text =
                    baseInsp['buildingSection']?.toString() ?? '';
              }
              _clientNameController.text =
                  baseInsp['clientName']?.toString() ?? '';
              _contactPersonController.text =
                  baseInsp['contactPerson']?.toString() ?? '';
              _inspectorNameController.text =
                  baseInsp['inspectorName']?.toString() ?? '';
              if (baseInsp['assetType'] != null &&
                  baseInsp['assetType'].toString().isNotEmpty) {
                final aType = baseInsp['assetType'].toString().toLowerCase();
                _assetType = aType == 'window' ? 'window' : (aType == 'rwa' ? 'rwa' : 'door');
              }
              _hasExistingInspection = true;
              _clonePreviousDoors = true;
            } else {
              _hasExistingInspection = false;
              _clonePreviousDoors = false;
            }
          });
        }
      } else {
        final projects = await DatabaseService.getAllMasterProjects();
        Map<String, dynamic>? baseInsp;
        if (widget.sourceInspectionId != null) {
          baseInsp = await DatabaseService.getInspectionById(
              widget.sourceInspectionId!);
        }
        if (mounted) {
          setState(() {
            _existingProjects = projects;
            if (baseInsp != null) {
              if (_buildingSectionController.text.trim().isEmpty) {
                _buildingSectionController.text =
                    baseInsp['buildingSection']?.toString() ?? '';
              }
              if (baseInsp['assetType'] != null &&
                  baseInsp['assetType'].toString().trim().isNotEmpty) {
                final aType = baseInsp['assetType'].toString().trim().toLowerCase();
                _assetType = aType == 'window'
                    ? 'window'
                    : (aType == 'rwa' ? 'rwa' : 'door');
              }
            }
            _checkIfProjectExists();
          });
        }
      }
      await _loadExistingSectionsForProject();
    } catch (_) {}
  }

  Future<void> _loadExistingSectionsForProject() async {
    final pNum = _projectNumberController.text.trim();
    if (pNum.isEmpty) {
      if (mounted && _existingSections.isNotEmpty) {
        setState(() => _existingSections = []);
      }
      return;
    }
    try {
      final sections = widget.isInspectorMode
          ? await LocalDatabaseService.getExistingBuildingSectionsForProject(pNum)
          : await DatabaseService.getExistingBuildingSectionsForProject(pNum);
      if (mounted) {
        setState(() => _existingSections = sections);
      }
    } catch (_) {}
  }

  void _checkIfProjectExists() {
    if (widget.isInspectorMode) return;
    final pNum = _projectNumberController.text.trim();
    final addr = _objectAddressController.text.trim();
    final match = _existingProjects.any((p) {
      final pAsset = (p['assetType'] ?? '').toString().trim().toLowerCase();
      final assetMatches = pAsset.isEmpty || pAsset == _assetType;
      if (!assetMatches) return false;
      return (pNum.isNotEmpty && p['projectNumber'] == pNum) ||
          (addr.isNotEmpty && p['objectAddress'] == addr);
    });
    setState(() {
      _hasExistingInspection = match || widget.sourceInspectionId != null;
      if (!_hasExistingInspection && widget.initialProjectNumber == null) {
        _clonePreviousDoors = false;
      } else if (_hasExistingInspection) {
        _clonePreviousDoors = true;
      }
    });
    _loadExistingSectionsForProject();
  }

  @override
  void dispose() {
    _projectNumberController.dispose();
    _objectAddressController.dispose();
    _buildingSectionController.dispose();
    _clientNameController.dispose();
    _jobNumberController.dispose();
    _contactPersonController.dispose();
    _inspectorNameController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && picked != _selectedDate && mounted) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  Future<void> _pickRepairDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedRepairDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && picked != _selectedRepairDate && mounted) {
      setState(() {
        _selectedRepairDate = picked;
      });
    }
  }

  Future<void> _saveAndCreate() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      final normalizedSection =
          BuildingSectionHelper.normalize(_buildingSectionController.text);
      final DateTime effectiveDate =
          _orderType == 'Reparatur' ? _selectedRepairDate : _selectedDate;
      final int inspectionId;
      if (widget.isInspectorMode) {
        inspectionId =
            await LocalDatabaseService.createAuftragFromLatestInspection(
          projectNumber: _projectNumberController.text.trim(),
          objectAddress: _objectAddressController.text.trim(),
          buildingSection: normalizedSection,
          clientName: _clientNameController.text.trim(),
          jobNumber: _jobNumberController.text.trim(),
          date: effectiveDate,
          orderType: _orderType,
          assetType: _assetType,
          repairDate: _orderType == 'Reparatur' ? _selectedRepairDate : null,
          contactPerson: _contactPersonController.text.trim(),
          inspectorName: _inspectorNameController.text.trim(),
          cloneDoors: _clonePreviousDoors,
          sourceInspectionId: widget.sourceInspectionId,
        );
      } else {
        inspectionId = await DatabaseService.createAuftragFromLatestInspection(
          projectNumber: _projectNumberController.text.trim(),
          objectAddress: _objectAddressController.text.trim(),
          buildingSection: normalizedSection,
          clientName: _clientNameController.text.trim(),
          jobNumber: _jobNumberController.text.trim(),
          date: effectiveDate,
          orderType: _orderType,
          assetType: _assetType,
          repairDate: _orderType == 'Reparatur' ? _selectedRepairDate : null,
          contactPerson: _contactPersonController.text.trim(),
          inspectorName: _inspectorNameController.text.trim(),
          cloneDoors: _clonePreviousDoors,
          sourceInspectionId: widget.sourceInspectionId,
        );
      }

      String? exportPath;
      if (_exportImmediately && !widget.isInspectorMode) {
        exportPath = await DatabaseService.exportJobPackage([inspectionId]);
      }

      if (mounted) {
        setState(() => _isSaving = false);
        Navigator.of(context).pop(true);
        final assetTitle = _assetType == 'window'
            ? 'Fenster'
            : (_assetType == 'rwa' ? 'RWA-Systeme' : 'Türen');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              exportPath != null
                  ? 'Neuer Auftrag ($_orderType - $assetTitle) angelegt & exportiert:\n$exportPath'
                  : 'Neuer Auftrag ($_orderType - $assetTitle) erfolgreich angelegt.',
            ),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        final msg = e
            .toString()
            .replaceAll('Invalid argument(s): ', '')
            .replaceAll('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Anlegen: $msg'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('dd.MM.yyyy');
    final isInspectorInherited =
        widget.isInspectorMode && _hasExistingInspection;
    final bool isWindow = _assetType == 'window';
    final bool isRwa = _assetType == 'rwa';
    final String assetLabel =
        isWindow ? 'Fenster' : (isRwa ? 'RWA-Anlagen' : 'Türen');
    final String singularAsset =
        isWindow ? 'Fenster' : (isRwa ? 'RWA-Anlage' : 'Tür');

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            isWindow
                ? Icons.window
                : (isRwa
                    ? Icons.air
                    : (_orderType == 'Reparatur'
                        ? Icons.handyman_outlined
                        : Icons.domain_add)),
            color: _orderType == 'Reparatur'
                ? Colors.orange.shade700
                : (isWindow
                    ? Colors.teal
                    : (isRwa ? Colors.deepOrange : Colors.blueAccent)),
            size: 28,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _hasExistingInspection
                      ? (widget.isInspectorMode
                          ? 'Neuen Folge-Auftrag anlegen'
                          : 'Neuen Auftrag vorbereiten')
                      : (widget.isInspectorMode
                          ? 'Neuen Auftrag anlegen'
                          : 'Neues Projekt / Auftrag anlegen'),
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Text(
                  _orderType == 'Reparatur'
                      ? 'Reparatur-Auftrag mit bestehenden Mängeln als Leitfaden'
                      : (_clonePreviousDoors
                          ? 'Wartung: $assetLabel & Eigenschaften übernehmen (gelöste Mängel bereinigt)'
                          : 'Leervorlage (0 $assetLabel) anlegen'),
                  style: const TextStyle(
                      fontSize: 12,
                      color: Colors.grey,
                      fontWeight: FontWeight.normal),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Prüfobjekt (Gegenstand) Switcher
                const Text('Prüfobjekt (Gegenstand):',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment<String>(
                      value: 'door',
                      icon: Icon(Icons.sensor_door, color: Colors.blueAccent),
                      label: Text('Türen'),
                    ),
                    ButtonSegment<String>(
                      value: 'window',
                      icon: Icon(Icons.window, color: Colors.teal),
                      label: Text('Fenster'),
                    ),
                    ButtonSegment<String>(
                      value: 'rwa',
                      icon: Icon(Icons.fire_extinguisher, color: Colors.deepOrange),
                      label: Text('RWA'),
                    ),
                  ],
                  selected: {_assetType},
                  onSelectionChanged: widget.sourceInspectionId != null
                      ? null
                      : (val) {
                          setState(() {
                            _assetType = val.first;
                          });
                          _checkIfProjectExists();
                        },
                ),
                if (widget.sourceInspectionId != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Prüfobjekt wird vom Quell-Auftrag übernommen.',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    ),
                  ),
                const SizedBox(height: 14),

                // Phase / Auftrags-Typ Switcher
                const Text('Auftrags-Typ / Phase:',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment<String>(
                      value: 'Wartung',
                      icon: const Icon(Icons.build_circle_outlined,
                          color: Colors.blue),
                      label: const Text('Wartung (Prüfung)'),
                    ),
                    ButtonSegment<String>(
                      value: 'Reparatur',
                      icon: Icon(Icons.handyman_outlined,
                          color: Colors.orange.shade800),
                      label: const Text('Reparatur (Instandsetzung)'),
                    ),
                  ],
                  selected: {_orderType},
                  onSelectionChanged: (val) {
                    setState(() {
                      _orderType = val.first;
                    });
                  },
                ),
                const SizedBox(height: 14),

                // If inspector has an existing event: display inherited metadata in an info box
                if (isInspectorInherited) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: Theme.of(context)
                              .dividerColor
                              .withValues(alpha: 0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.lock_outline,
                                size: 16, color: Colors.indigo.shade700),
                            const SizedBox(width: 6),
                            Text(
                              'Übernommene Gebäudedaten (aus aktivem Auftrag)',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: Colors.indigo.shade900),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text('Kunde: ${_clientNameController.text}',
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        Text('Objektadresse: ${_objectAddressController.text}',
                            style: const TextStyle(fontSize: 12)),
                        if (_projectNumberController.text.isNotEmpty)
                          Text(
                              'Projektnummer: ${_projectNumberController.text}',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey.shade700)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ] else ...[
                  // 1. Project Number (Building Anchor)
                  TextFormField(
                    controller: _projectNumberController,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface),
                    decoration: InputDecoration(
                      labelText: 'Projektnummer (Gebäude-Anker) *',
                      hintText: 'z.B. P-MUC-101 oder 26-14332',
                      prefixIcon: const Icon(Icons.folder_special,
                          color: Colors.blueAccent),
                      border: const OutlineInputBorder(),
                      helperText:
                          'Dient als fester Anker für die physische Gebäudeinfrastruktur & $singularAsset-Aliase',
                    ),
                    onChanged: (_) => _checkIfProjectExists(),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Bitte Projektnummer eingeben'
                        : null,
                  ),
                  const SizedBox(height: 12),

                  // 2. Object Address (Building physical address)
                  TextFormField(
                    controller: _objectAddressController,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface),
                    decoration: const InputDecoration(
                      labelText: 'Objektadresse / Liegenschaft *',
                      hintText: 'z.B. Musterstraße 42, 80331 München',
                      prefixIcon:
                          Icon(Icons.location_on, color: Colors.redAccent),
                      border: OutlineInputBorder(),
                      helperText: 'Physische Adresse des Gebäudes',
                    ),
                    onChanged: (_) => _checkIfProjectExists(),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Bitte Objektadresse eingeben'
                        : null,
                  ),
                  const SizedBox(height: 12),

                  // 3. Customer / Client Name
                  TextFormField(
                    controller: _clientNameController,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface),
                    decoration: const InputDecoration(
                      labelText: 'Kunde / Auftraggeber *',
                      hintText: 'z.B. Konz & Schäfer GmbH',
                      prefixIcon: Icon(Icons.business),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Bitte Kunden eingeben'
                        : null,
                  ),
                  const SizedBox(height: 12),
                ],

                // 3b. Optional Building Section / Block / Halle
                TextFormField(
                  controller: _buildingSectionController,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.onSurface),
                  decoration: const InputDecoration(
                    labelText: 'Gebäudeteil / Block / Halle (opt.)',
                    hintText: 'z.B. Block 2, Halle B-E, Gebäude F',
                    prefixIcon:
                        Icon(Icons.domain_outlined, color: Colors.deepPurple),
                    border: OutlineInputBorder(),
                    helperText:
                        'Optional: Trennt mehrere Blöcke/Hallen unter derselben Auftragsnummer (Qomet/Craftnote-sicher)',
                  ),
                ),
                if (_existingSections.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _existingSections.map((section) {
                      return ActionChip(
                        avatar: const Icon(Icons.domain, size: 14),
                        label: Text(section, style: const TextStyle(fontSize: 12)),
                        onPressed: () {
                          setState(() {
                            _buildingSectionController.text = section;
                          });
                        },
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),

                // 4. Job Number
                TextFormField(
                  controller: _jobNumberController,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.onSurface),
                  decoration: InputDecoration(
                    labelText: _orderType == 'Reparatur'
                        ? 'Reparatur-Auftragsnummer *'
                        : 'Auftragsnummer *',
                    hintText: _orderType == 'Reparatur'
                        ? 'z.B. REP-2026-01'
                        : 'z.B. AUFTRAG-2026-01',
                    prefixIcon: const Icon(Icons.confirmation_number),
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Bitte Auftragsnummer eingeben'
                      : null,
                ),
                const SizedBox(height: 12),

                // 5. Date Selection
                if (_orderType == 'Wartung')
                  InkWell(
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Prüfdatum *',
                        prefixIcon: Icon(Icons.calendar_today,
                            color: Colors.blueAccent),
                        border: OutlineInputBorder(),
                      ),
                      child: Text(
                        dateFormat.format(_selectedDate),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface),
                      ),
                    ),
                  )
                else
                  InkWell(
                    onTap: _pickRepairDate,
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Reparatur-Datum *',
                        prefixIcon:
                            Icon(Icons.build, color: Colors.orange.shade800),
                        border: const OutlineInputBorder(),
                      ),
                      child: Text(
                        dateFormat.format(_selectedRepairDate),
                        style: TextStyle(
                          color: Colors.orange.shade900,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),

                // 6. Contact Person & Inspector Row
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _contactPersonController,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface),
                        decoration: const InputDecoration(
                          labelText: 'Ansprechpartner (opt.)',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _inspectorNameController,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface),
                        decoration: InputDecoration(
                          labelText: _orderType == 'Reparatur'
                              ? 'Techniker / Reparateur'
                              : 'Prüfer Name',
                          prefixIcon: const Icon(Icons.badge_outlined),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Door cloning info / options
                if (widget.isInspectorMode) ...[
                  if (_hasExistingInspection)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: _orderType == 'Reparatur'
                            ? Colors.orange.shade50
                            : Colors.green.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _orderType == 'Reparatur'
                              ? Colors.orange.shade200
                              : Colors.green.shade200,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _orderType == 'Reparatur'
                                ? Icons.handyman
                                : Icons.inventory_2_outlined,
                            color: _orderType == 'Reparatur'
                                ? Colors.orange.shade800
                                : Colors.green.shade800,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _orderType == 'Reparatur'
                                  ? '$assetLabel und offene Mängel werden als Reparatur-Leitfaden übernommen.'
                                  : '$assetLabel und Eigenschaften werden übernommen (offene Mängel bleiben erhalten, gelöste bereinigt).',
                              style: TextStyle(
                                fontSize: 12,
                                color: _orderType == 'Reparatur'
                                    ? Colors.orange.shade900
                                    : Colors.green.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ] else ...[
                  // Door/Window cloning option for Manager
                  Material(
                    color: _orderType == 'Reparatur'
                        ? Colors.orange.shade50
                        : Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _orderType == 'Reparatur'
                              ? Colors.orange.shade200
                              : Colors.blue.shade200,
                        ),
                      ),
                      child: CheckboxListTile(
                        value: _clonePreviousDoors,
                        onChanged: (val) =>
                            setState(() => _clonePreviousDoors = val ?? true),
                        title: Text(
                          _orderType == 'Reparatur'
                              ? '$assetLabel & erfasste Mängel als Leitfaden übernehmen'
                              : '$assetLabel & technische Daten aus letzter Prüfung übernehmen',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        subtitle: Text(
                          _orderType == 'Reparatur'
                              ? 'Kopiert alle $assetLabel, Notizen und bestehenden Mängel für die Reparaturdurchführung.'
                              : 'Spart Zeit für den Prüfer: Alle $singularAsset-Eigenschaften bleiben erhalten, Notizen & Mängel starten leer.',
                          style: const TextStyle(fontSize: 11),
                        ),
                        secondary: Icon(
                          _clonePreviousDoors
                              ? Icons.copy
                              : Icons.note_add_outlined,
                          color: _orderType == 'Reparatur'
                              ? Colors.orange.shade800
                              : Colors.blue.shade800,
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Export Package Option for Manager
                  CheckboxListTile(
                    value: _exportImmediately,
                    onChanged: (val) =>
                        setState(() => _exportImmediately = val ?? false),
                    title: const Text(
                      'Direkt als Techniker-Paket (.db) exportieren',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Erstellt sofort eine importierbare SQLite-Datei für das Techniker-Tablet.',
                      style: TextStyle(fontSize: 11),
                    ),
                    secondary: const Icon(Icons.send_to_mobile,
                        color: Colors.blueAccent),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Abbrechen'),
        ),
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _saveAndCreate,
          style: ElevatedButton.styleFrom(
            backgroundColor: _orderType == 'Reparatur'
                ? Colors.orange.shade800
                : Theme.of(context).colorScheme.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.check_circle_outline),
          label: Text(
            widget.isInspectorMode
                ? 'Auftrag anlegen'
                : (_exportImmediately
                    ? 'Anlegen & Exportieren'
                    : 'Auftrag anlegen'),
          ),
        ),
      ],
    );
  }
}
