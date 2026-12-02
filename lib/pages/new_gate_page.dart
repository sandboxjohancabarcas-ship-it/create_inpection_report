import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/gate_options_service.dart';
import '../services/local_database_service.dart';
import '../widgets/editable_dropdown_field.dart';

class NewGatePage extends StatefulWidget {
  final GateSystem? gateSystem;
  final int inspectionId;
  final bool isManagerMode;
  final bool isReadOnly;

  const NewGatePage({
    super.key,
    this.gateSystem,
    required this.inspectionId,
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<NewGatePage> createState() => _NewGatePageState();
}

class _NewGatePageState extends State<NewGatePage> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _aliasCtrl;
  late TextEditingController _gateNumberCtrl;
  late TextEditingController _objectAddressCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _serialNumberCtrl;
  late TextEditingController _notesCtrl;

  String _templateType = GateSystem.templateSchiebetor;
  String _gateCategory = '';
  String _manufacturer = '';
  String _gateType = '';
  String _manufactureYear = '';
  String _driveType = '';
  String _controlType = '';
  String _safetyEquipment = '';
  String _optionalEquipment = '';

  bool _isLoading = true;
  String _projectNumber = '';

  @override
  void initState() {
    super.initState();
    _initFields();
  }

  Future<void> _initFields() async {
    await GateOptionsService.ensureLoaded();
    final existing = widget.gateSystem;
    String defaultAddr = '';

    if (existing == null) {
      final insp = widget.isManagerMode
          ? await DatabaseService.getInspectionById(widget.inspectionId)
          : await LocalDatabaseService.getInspectionById(widget.inspectionId);
      _projectNumber = (insp?['projectNumber'] ?? '').toString();
      defaultAddr = (insp?['objectAddress'] ?? '').toString();
    } else {
      _projectNumber = existing.projectNumber;
    }

    _aliasCtrl = TextEditingController(text: existing?.gateAlias ?? '');
    _gateNumberCtrl = TextEditingController(text: existing?.gateNumber ?? '');
    _objectAddressCtrl = TextEditingController(
        text: existing?.objectAddress.isNotEmpty == true
            ? existing!.objectAddress
            : defaultAddr);
    _locationCtrl = TextEditingController(text: existing?.location ?? '');
    _serialNumberCtrl =
        TextEditingController(text: existing?.serialNumber ?? '');
    _notesCtrl = TextEditingController(text: existing?.notes ?? '');

    _templateType = existing?.templateType ?? GateSystem.templateSchiebetor;
    _gateCategory = existing?.gateCategory.isNotEmpty == true
        ? existing!.gateCategory
        : GateSystem.defaultCategoryForTemplate(_templateType);
    _manufacturer = existing?.manufacturer ?? '';
    _gateType = existing?.gateType ?? '';
    _manufactureYear = existing?.manufactureYear ?? '';
    _driveType = existing?.driveType ?? '';
    _controlType = existing?.controlType ?? '';
    _safetyEquipment = existing?.safetyEquipment ?? '';
    _optionalEquipment = existing?.optionalEquipment ?? '';

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _aliasCtrl.dispose();
    _gateNumberCtrl.dispose();
    _objectAddressCtrl.dispose();
    _locationCtrl.dispose();
    _serialNumberCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final alias = _aliasCtrl.text.trim();
    final gateNumber = _gateNumberCtrl.text.trim();
    final proj = _projectNumber.isNotEmpty ? _projectNumber : 'P-TOR';
    final effectiveAlias = alias.isNotEmpty
        ? alias
        : (gateNumber.isNotEmpty
            ? 'TOR-$proj-$gateNumber'
            : 'TOR-$proj-${DateTime.now().millisecondsSinceEpoch}');

    final gate = GateSystem(
      id: widget.gateSystem?.id,
      projectNumber: proj,
      gateAlias: effectiveAlias,
      provisionalAlias: widget.gateSystem?.provisionalAlias ?? effectiveAlias,
      gateNumber: gateNumber,
      gateCategory: _gateCategory.isNotEmpty
          ? _gateCategory
          : GateSystem.defaultCategoryForTemplate(_templateType),
      templateType: _templateType,
      objectAddress: _objectAddressCtrl.text.trim(),
      location: _locationCtrl.text.trim(),
      manufacturer: _manufacturer,
      gateType: _gateType,
      manufactureYear: _manufactureYear,
      serialNumber: _serialNumberCtrl.text.trim(),
      driveType: _driveType,
      controlType: _controlType,
      safetyEquipment: _safetyEquipment,
      optionalEquipment: _optionalEquipment,
      gateFunctionOK: widget.gateSystem?.gateFunctionOK ?? true,
      notes: _notesCtrl.text.trim(),
    );

    if (widget.gateSystem == null) {
      int gateId;
      int junctionId;
      if (widget.isManagerMode) {
        gateId = await DatabaseService.insertGateSystem(gate);
        junctionId = await DatabaseService.insertInspectionGate(InspectionGate(
          inspectionId: widget.inspectionId,
          gateSystemId: gateId,
          status: 'InProgress',
          notes: '',
        ).toMap());
      } else {
        gateId = await LocalDatabaseService.insertGateSystem(gate);
        junctionId =
            await LocalDatabaseService.insertInspectionGate(InspectionGate(
          inspectionId: widget.inspectionId,
          gateSystemId: gateId,
          status: 'InProgress',
          notes: '',
        ).toMap());
      }

      // Initialize default checklist items for the selected template
      final sections = GateOptionsService.getChecklistSections(_templateType);
      final initialSettings = <GateInspectionSetting>[];
      int order = 0;
      for (final section in sections) {
        for (final item in section.items) {
          initialSettings.add(GateInspectionSetting(
            inspectionGateId: junctionId,
            categoryName: section.category,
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
            junctionId, initialSettings);
      } else {
        await LocalDatabaseService.saveGateInspectionSettings(
            junctionId, initialSettings);
      }
    } else {
      if (widget.isManagerMode) {
        await DatabaseService.updateGateSystem(gate);
      } else {
        await LocalDatabaseService.updateGateSystem(gate);
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tor erfolgreich gespeichert!'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.gateSystem == null
            ? 'Neues Tor anlegen'
            : 'Tor-Stammdaten bearbeiten'),
        actions: [
          if (!widget.isReadOnly)
            IconButton(
              icon: const Icon(Icons.check),
              onPressed: _save,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Card 1: Identification & Template
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Standort, Identifikation & Vorlage',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _templateType,
                      decoration: const InputDecoration(
                        labelText: 'Checklisten-Vorlage (Tor-Bauart)',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: GateSystem.templateSchiebetor,
                          child: Text('Schiebetor / Automatik-Schiebetor'),
                        ),
                        DropdownMenuItem(
                          value: GateSystem.templateRolltor,
                          child: Text('Roll- und Rollgittertor'),
                        ),
                        DropdownMenuItem(
                          value: GateSystem.templateSektionaltor,
                          child: Text('Sektionaltor'),
                        ),
                      ],
                      onChanged: widget.isReadOnly
                          ? null
                          : (val) {
                              if (val != null) {
                                setState(() {
                                  _templateType = val;
                                  if (_gateCategory.isEmpty ||
                                      _gateCategory == 'Schiebetor' ||
                                      _gateCategory == 'Rolltor' ||
                                      _gateCategory == 'Sektionaltor') {
                                    _gateCategory =
                                        GateSystem.defaultCategoryForTemplate(
                                            val);
                                  }
                                });
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _gateNumberCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tor-Nr. (z.B. F0110, G040, 47)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _aliasCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tor-Alias / Barcode',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _objectAddressCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Objektadresse',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _locationCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Standort / Gebäude / Bereich',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Card 2: Technical Properties (Dropdowns with custom input)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Tor-Eigenschaften & Technik',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Tor-Kategorie',
                      currentValue: _gateCategory,
                      options: GateOptionsService.getOptions('gateCategories'),
                      onChanged: (val) {
                        setState(() => _gateCategory = val);
                        GateOptionsService.addCustomOption(
                            'gateCategories', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Hersteller',
                      currentValue: _manufacturer,
                      options: GateOptionsService.getOptions('manufacturers'),
                      onChanged: (val) {
                        setState(() => _manufacturer = val);
                        GateOptionsService.addCustomOption(
                            'manufacturers', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Tortyp / Modell',
                      currentValue: _gateType,
                      options: GateOptionsService.getOptions('gateTypes'),
                      onChanged: (val) {
                        setState(() => _gateType = val);
                        GateOptionsService.addCustomOption('gateTypes', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: EditableDropdownField(
                            label: 'Baujahr',
                            currentValue: _manufactureYear,
                            options: GateOptionsService.getOptions(
                                'manufactureYears'),
                            onChanged: (val) {
                              setState(() => _manufactureYear = val);
                              GateOptionsService.addCustomOption(
                                  'manufactureYears', val);
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _serialNumberCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Herstell-Nr. / Serien-Nr.',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Antriebsart',
                      currentValue: _driveType,
                      options: GateOptionsService.getOptions('driveTypes'),
                      onChanged: (val) {
                        setState(() => _driveType = val);
                        GateOptionsService.addCustomOption('driveTypes', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Steuerungstyp',
                      currentValue: _controlType,
                      options: GateOptionsService.getOptions('controlTypes'),
                      onChanged: (val) {
                        setState(() => _controlType = val);
                        GateOptionsService.addCustomOption('controlTypes', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Sicherheitseinrichtung',
                      currentValue: _safetyEquipment,
                      options: GateOptionsService.getOptions('safetyEquipment'),
                      onChanged: (val) {
                        setState(() => _safetyEquipment = val);
                        GateOptionsService.addCustomOption(
                            'safetyEquipment', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    EditableDropdownField(
                      label: 'Optionale Ausstattung',
                      currentValue: _optionalEquipment,
                      options:
                          GateOptionsService.getOptions('optionalEquipment'),
                      onChanged: (val) {
                        setState(() => _optionalEquipment = val);
                        GateOptionsService.addCustomOption(
                            'optionalEquipment', val);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _notesCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Allgemeine Bemerkungen',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (!widget.isReadOnly)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.save),
                  label: const Text('Tor speichern'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _save,
                ),
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
