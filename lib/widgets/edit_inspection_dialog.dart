import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../utils/building_section_helper.dart';
import '../utils/inspection_year_utils.dart';

/// Dialog that allows a manager or user to change all metadata 
/// of a single inspection at once.
class EditInspectionDialog extends StatefulWidget {
  final int inspectionId;
  final Map<String, dynamic>? initialData;
  final bool isManagerMode;

  const EditInspectionDialog({
    super.key,
    required this.inspectionId,
    this.initialData,
    this.isManagerMode = true,
  });

  /// Static helper to display the dialog easily and return boolean success
  static Future<bool?> show(
    BuildContext context, {
    required int inspectionId,
    Map<String, dynamic>? initialData,
    bool isManagerMode = true,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => EditInspectionDialog(
        inspectionId: inspectionId,
        initialData: initialData,
        isManagerMode: isManagerMode,
      ),
    );
  }

  @override
  State<EditInspectionDialog> createState() => _EditInspectionDialogState();
}

class _EditInspectionDialogState extends State<EditInspectionDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _clientNameController;
  late TextEditingController _objectAddressController;
  late TextEditingController _buildingSectionController;
  late TextEditingController _jobNumberController;
  late TextEditingController _projectNumberController;
  late TextEditingController _contactPersonController;
  late TextEditingController _inspectorNameController;
  late DateTime _selectedDate;
  DateTime? _originalDate;
  DateTime? _selectedRepairDate;
  String _orderType = 'Wartung';
  String _assetType = 'door';
  bool _isLocked = false;
  dynamic _rawIsLocked;
  bool _syncBuildingData = false;
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _clientNameController = TextEditingController();
    _objectAddressController = TextEditingController();
    _buildingSectionController = TextEditingController();
    _jobNumberController = TextEditingController();
    _projectNumberController = TextEditingController();
    _contactPersonController = TextEditingController();
    _inspectorNameController = TextEditingController();
    _selectedDate = DateTime.now();

    if (widget.initialData != null) {
      _populateFromMap(widget.initialData!);
      _isLoading = false;
    } else {
      _loadData();
    }
  }

  String _originalProjectNumber = '';

  void _populateFromMap(Map<String, dynamic> data) {
    _clientNameController.text = data['clientName']?.toString() ?? '';
    _objectAddressController.text = data['objectAddress']?.toString() ?? '';
    _buildingSectionController.text = data['buildingSection']?.toString() ?? '';
    _jobNumberController.text = data['jobNumber']?.toString() ?? '';
    _projectNumberController.text = data['projectNumber']?.toString() ?? '';
    _originalProjectNumber = data['projectNumber']?.toString().trim() ?? '';
    _contactPersonController.text = data['contactPerson']?.toString() ?? '';
    _inspectorNameController.text = data['inspectorName']?.toString() ?? '';
    _rawIsLocked = data['isLocked'];
    _isLocked = InspectionYearUtils.isInspectionLocked(
        data['isLocked'], data['date']);
    const validOrderTypes = {'Wartung', 'Reparatur', 'Erledigt'};
    final rawOrderType = data['orderType']?.toString().trim() ?? 'Wartung';
    _orderType =
        validOrderTypes.contains(rawOrderType) ? rawOrderType : 'Wartung';
    _assetType = data['assetType']?.toString() ?? 'door';
    
    final dateStr = data['date']?.toString();
    if (dateStr != null && dateStr.isNotEmpty) {
      try {
        _selectedDate = DateTime.parse(dateStr);
        _originalDate = _selectedDate;
      } catch (_) {
        _selectedDate = DateTime.now();
        _originalDate = _selectedDate;
      }
    }

    final repDateStr = data['repairDate']?.toString();
    if (repDateStr != null && repDateStr.isNotEmpty) {
      try {
        _selectedRepairDate = DateTime.parse(repDateStr);
      } catch (_) {
        _selectedRepairDate = null;
      }
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final Map<String, dynamic>? data = widget.isManagerMode
        ? await DatabaseService.getInspectionById(widget.inspectionId)
        : await LocalDatabaseService.getInspectionById(widget.inspectionId);

    if (mounted && data != null) {
      _populateFromMap(data);
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _clientNameController.dispose();
    _objectAddressController.dispose();
    _buildingSectionController.dispose();
    _jobNumberController.dispose();
    _projectNumberController.dispose();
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
      initialDate: _selectedRepairDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedRepairDate = picked;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final bool canEdit = InspectionYearUtils.isEditable(
      isManagerMode: widget.isManagerMode,
      dateValue: _originalDate ?? _selectedDate,
      isLocked: _rawIsLocked ?? (_isLocked ? 1 : 0),
    );
    if (!canEdit || !InspectionYearUtils.isMetadataEditable(isManagerMode: widget.isManagerMode)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isLocked
                  ? 'Gesperrte Aufträge können vom Inspektor nicht bearbeitet werden.'
                  : 'Auftrags-Metadaten können nur im Manager-Modus bearbeitet werden.',
            ),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    setState(() => _isSaving = true);

    try {
      final normalizedSection =
          BuildingSectionHelper.normalize(_buildingSectionController.text);
      final updatedData = {
        'inspectionId': widget.inspectionId,
        'clientName': _clientNameController.text.trim(),
        'objectAddress': _objectAddressController.text.trim(),
        'buildingSection': normalizedSection,
        'jobNumber': _jobNumberController.text.trim(),
        'projectNumber': _projectNumberController.text.trim(),
        'orderType': _orderType,
        'repairDate': (_orderType == 'Reparatur' || _orderType == 'Erledigt') && _selectedRepairDate != null
            ? _selectedRepairDate!.toIso8601String().substring(0, 10)
            : null,
        'date': _selectedDate.toIso8601String().substring(0, 10),
        'contactPerson': _contactPersonController.text.trim(),
        'inspectorName': _inspectorNameController.text.trim(),
        'isLocked': _isLocked ? 1 : 0,
      };

      if (widget.isManagerMode) {
        await DatabaseService.updateInspection(updatedData);
        if (_orderType == 'Erledigt') {
          await DatabaseService.consolidateJobToErledigt(
            jobNumber: _jobNumberController.text.trim(),
            projectNumber: _projectNumberController.text.trim(),
            buildingSection: normalizedSection,
            assetType: _assetType,
            preferredPrimaryId: widget.inspectionId,
          );
        }
        if (_syncBuildingData && _originalProjectNumber.isNotEmpty) {
          await DatabaseService.updateProjectBuildingData(
            currentProjectNumber: _originalProjectNumber,
            newProjectNumber: _projectNumberController.text.trim(),
            newObjectAddress: _objectAddressController.text.trim(),
          );
        }
      } else {
        await LocalDatabaseService.updateInspection(updatedData);
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Speichern: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('dd.MM.yyyy');

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            _orderType == 'Erledigt'
                ? Icons.task_alt
                : (_orderType == 'Reparatur' ? Icons.handyman_outlined : Icons.edit_note),
            color: _orderType == 'Erledigt'
                ? Colors.green.shade700
                : (_orderType == 'Reparatur' ? Colors.orange.shade700 : Colors.blue),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Auftrags-Metadaten bearbeiten',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: _isLoading
          ? const SizedBox(
              height: 150,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.isManagerMode) ...[
                      const Text('Auftrags-Typ / Phase:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: [
                          const ButtonSegment<String>(
                            value: 'Wartung',
                            icon: Icon(Icons.build_circle_outlined, color: Colors.blue),
                            label: Text('Wartung'),
                          ),
                          ButtonSegment<String>(
                            value: 'Reparatur',
                            icon: Icon(Icons.handyman_outlined, color: Colors.orange.shade800),
                            label: const Text('Reparatur'),
                          ),
                          ButtonSegment<String>(
                            value: 'Erledigt',
                            icon: Icon(Icons.task_alt, color: Colors.green.shade700),
                            label: const Text('Erledigt'),
                          ),
                        ],
                        selected: {_orderType},
                        onSelectionChanged: (val) {
                          setState(() {
                            _orderType = val.first;
                            // Only prefill repairDate when actively entering Reparatur phase;
                            // a Wartung marked Erledigt without repair should keep repairDate null.
                            if (_orderType == 'Reparatur' &&
                                _selectedRepairDate == null) {
                              _selectedRepairDate = DateTime.now();
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                    ],
                    TextFormField(
                      controller: _clientNameController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: const InputDecoration(
                        labelText: 'Kunde / Auftraggeber',
                        prefixIcon: Icon(Icons.person),
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty ? 'Bitte Kunden eingeben' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _objectAddressController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: InputDecoration(
                        labelText: 'Objektadresse / Liegenschaft',
                        prefixIcon: const Icon(Icons.location_on),
                        border: const OutlineInputBorder(),
                        helperText: !widget.isManagerMode ? 'Liegenschaftsdaten sind fest verankert' : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _buildingSectionController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: InputDecoration(
                        labelText: 'Gebäudeteil / Block / Halle (opt.)',
                        hintText: 'z.B. Block 2, Halle B-E, Gebäude F',
                        prefixIcon: const Icon(Icons.domain_outlined),
                        border: const OutlineInputBorder(),
                        helperText: !widget.isManagerMode
                            ? 'Gebäudeteil wird vom Manager verwaltet'
                            : 'Optional: Trennt mehrere Gebäudeteile unter derselben Auftragsnummer',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _jobNumberController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: InputDecoration(
                        labelText: _orderType == 'Reparatur' ? 'Reparatur-Auftragsnummer' : 'Auftragsnummer',
                        prefixIcon: const Icon(Icons.confirmation_number),
                        border: const OutlineInputBorder(),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty ? 'Bitte Auftragsnummer eingeben' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _projectNumberController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: InputDecoration(
                        labelText: 'Projektnummer (Gebäude-Anker)',
                        prefixIcon: const Icon(Icons.folder),
                        border: const OutlineInputBorder(),
                        helperText: !widget.isManagerMode ? 'Projektnummer wird vom Manager verwaltet' : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Date Selection: Show only Reparatur-Datum for Reparatur/Erledigt-Reparatur, only Prüfdatum for Wartung/Erledigt-Wartung
                    if (_orderType == 'Reparatur' || (_orderType == 'Erledigt' && _selectedRepairDate != null))
                      InkWell(
                        onTap: widget.isManagerMode ? _pickRepairDate : null,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Reparatur-Datum',
                            prefixIcon: Icon(Icons.build, color: _orderType == 'Erledigt' ? Colors.green.shade700 : Colors.orange.shade800),
                            border: const OutlineInputBorder(),
                          ),
                          child: Text(
                            _selectedRepairDate != null
                                ? dateFormat.format(_selectedRepairDate!)
                                : dateFormat.format(_selectedDate),
                            style: TextStyle(
                              color: _orderType == 'Erledigt' ? Colors.green.shade900 : Colors.orange.shade900,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      )
                    else
                      InkWell(
                        onTap: widget.isManagerMode ? _pickDate : null,
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Prüfdatum',
                            prefixIcon: Icon(Icons.calendar_today, color: Colors.blueAccent),
                            border: OutlineInputBorder(),
                          ),
                          child: Text(
                            dateFormat.format(_selectedDate),
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _contactPersonController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: const InputDecoration(
                        labelText: 'Ansprechpartner vor Ort',
                        prefixIcon: Icon(Icons.contacts),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _inspectorNameController,
                      readOnly: !widget.isManagerMode,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                      decoration: InputDecoration(
                        labelText: _orderType == 'Reparatur' ? 'Techniker / Reparateur' : 'Prüfer Name',
                        prefixIcon: const Icon(Icons.badge),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (!widget.isManagerMode) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline,
                                size: 18, color: Colors.amber.shade900),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Auftrags-Metadaten sind im Inspektor-Modus schreibgeschützt.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (widget.isManagerMode) ...[
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        value: _syncBuildingData,
                        onChanged: _originalProjectNumber.isEmpty
                            ? null
                            : (val) => setState(() => _syncBuildingData = val ?? false),
                        title: const Text('Liegenschaftsdaten für Projekt synchronisieren', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          _originalProjectNumber.isEmpty
                              ? 'Nicht verfügbar: Dieser Auftrag hatte bisher keine Projektnummer.'
                              : 'Aktualisiert Adresse & Projektnummer in allen historischen & aktuellen Aufträgen dieses Gebäudes (nur bei Bedarf aktivieren)',
                          style: const TextStyle(fontSize: 11),
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        value: _isLocked,
                        title: const Text('Auftrag gesperrt (Sperrstatus)'),
                        subtitle: Text(
                          _isLocked
                              ? 'Gesperrt: Inspektor kann Türen/Fehler nicht bearbeiten'
                              : 'Freigegeben: Inspektor kann Türen/Fehler bearbeiten',
                        ),
                        secondary: Icon(
                          _isLocked ? Icons.lock : Icons.lock_open,
                          color: _isLocked ? Colors.red : Colors.green,
                        ),
                        onChanged: (bool val) {
                          setState(() => _isLocked = val);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: Text(widget.isManagerMode ? 'Abbrechen' : 'Schließen'),
        ),
        if (widget.isManagerMode)
          ElevatedButton.icon(
            onPressed: _isSaving || _isLoading ? null : _save,
            icon: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.save),
            label: const Text('Metadaten speichern'),
          ),
      ],
    );
  }
}
