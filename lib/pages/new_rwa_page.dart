import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../services/rwa_options_service.dart';
import '../utils/inspection_year_utils.dart';
import '../widgets/barcode_scanner_dialog.dart';
import '../widgets/editable_dropdown_field.dart';

class NewRwaPage extends StatefulWidget {
  final RwaSystem? rwaSystem;
  final int inspectionId;
  final bool isManagerMode;
  final bool isReadOnly;

  const NewRwaPage({
    super.key,
    this.rwaSystem,
    required this.inspectionId,
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<NewRwaPage> createState() => _NewRwaPageState();
}

class _NewRwaPageState extends State<NewRwaPage> {
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _provisionalAliasCtrl = TextEditingController();
  final TextEditingController _barcodeCtrl = TextEditingController();
  bool _isBarcodeManuallyEdited = false;
  bool _isProvisionalAliasManuallyEdited = false;
  final TextEditingController _objectAddressCtrl = TextEditingController();
  final TextEditingController _buildingCtrl = TextEditingController();
  final TextEditingController _floorCtrl = TextEditingController();
  final TextEditingController _roomCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  String _systemType = '';
  String _centralType = '';
  String _fireButtonSpec = '';
  String _smokeDetectorSpec = '';
  String _actuatorSpec = '';
  String _ventilationButtonSpec = '';
  String _emergencyPowerSpec = '';
  String _co2BottleSpec = '';
  String _thermalBottleSpec = '';
  String _rwaFlapSpec = '';
  String _ventilationFlapSpec = '';
  String _damperSpec = '';

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isDbReadOnly = false;
  String _projectNumber = '';

  bool get _isFormReadOnly => widget.isReadOnly || _isDbReadOnly;

  @override
  void initState() {
    super.initState();
    _initFields();
  }

  Future<void> _initFields() async {
    await RwaOptionsService.ensureLoaded();
    if (!mounted) return;
    final existing = widget.rwaSystem;

    // Load inspection metadata & enforce DB lock regardless of caller flag
    final insp = widget.isManagerMode
        ? await DatabaseService.getInspectionById(widget.inspectionId)
        : await LocalDatabaseService.getInspectionById(widget.inspectionId);
    if (!mounted) return;

    final editable = insp == null
        ? true
        : InspectionYearUtils.isEditable(
            isManagerMode: widget.isManagerMode,
            dateValue: insp['date'],
            isLocked: insp['isLocked'],
          );
    _isDbReadOnly = !editable;

    String initialAddress = existing?.objectAddress ?? '';
    if (existing == null) {
      _projectNumber = (insp?['projectNumber'] ?? '').toString();
      if (initialAddress.isEmpty) {
        initialAddress = (insp?['objectAddress'] ?? '').toString();
      }
    } else {
      _projectNumber = existing.projectNumber.isNotEmpty
          ? existing.projectNumber
          : (insp?['projectNumber'] ?? '').toString();
    }

    final existingProv = existing?.provisionalAlias?.trim() ?? '';
    final existingBarcode = existing?.systemAlias?.trim() ?? '';
    String initialProv = existingProv.isNotEmpty
        ? existingProv
        : (existingBarcode.isNotEmpty
            ? existingBarcode
            : RwaSystem.generateAlias(
                projectNumber: _projectNumber,
                objectAddress: initialAddress,
                building: existing?.building ?? '',
                floor: existing?.floor ?? '',
                room: existing?.room ?? '',
              ));
    if (existing == null && initialProv.isNotEmpty) {
      initialProv = widget.isManagerMode
          ? await DatabaseService.ensureUniqueRwaAlias(initialProv)
          : await LocalDatabaseService.ensureUniqueRwaAlias(initialProv);
      if (!mounted) return;
    }
    final initialBarcode =
        existingBarcode.isNotEmpty ? existingBarcode : initialProv;

    _provisionalAliasCtrl.text = initialProv;
    _barcodeCtrl.text = initialBarcode;
    _isBarcodeManuallyEdited = existingBarcode.isNotEmpty;
    _isProvisionalAliasManuallyEdited =
        existing != null && (existingProv.isNotEmpty || existingBarcode.isNotEmpty);

    _objectAddressCtrl.text = initialAddress;
    _buildingCtrl.text = existing?.building ?? '';
    _floorCtrl.text = existing?.floor ?? '';
    _roomCtrl.text = existing?.room ?? '';
    _notesCtrl.text = existing?.notes ?? '';

    _systemType = existing?.systemType ?? RwaOptionsService.getDefault('systemType');
    _centralType = existing?.centralType ?? RwaOptionsService.getDefault('centralType');
    _fireButtonSpec = existing?.fireButtonSpec ?? RwaOptionsService.getDefault('fireButton');
    _smokeDetectorSpec = existing?.smokeDetectorSpec ?? RwaOptionsService.getDefault('smokeDetector');
    _actuatorSpec = existing?.actuatorSpec ?? RwaOptionsService.getDefault('actuator');
    _ventilationButtonSpec = existing?.ventilationButtonSpec ?? RwaOptionsService.getDefault('ventilationButton');
    _emergencyPowerSpec = existing?.emergencyPowerSpec ?? RwaOptionsService.getDefault('emergencyPower');
    _co2BottleSpec = existing?.co2BottleSpec ?? RwaOptionsService.getDefault('co2Bottles');
    _thermalBottleSpec = existing?.thermalBottleSpec ?? RwaOptionsService.getDefault('thermalBottle');
    _rwaFlapSpec = existing?.rwaFlapSpec ?? RwaOptionsService.getDefault('rwaFlaps');
    _ventilationFlapSpec = existing?.ventilationFlapSpec ?? RwaOptionsService.getDefault('ventilationFlaps');
    _damperSpec = existing?.damperSpec ?? RwaOptionsService.getDefault('dampers');

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  void _onAutoAliasUpdate() {
    final gen = RwaSystem.generateAlias(
      projectNumber: _projectNumber,
      objectAddress: _objectAddressCtrl.text.trim(),
      building: _buildingCtrl.text.trim(),
      floor: _floorCtrl.text.trim(),
      room: _roomCtrl.text.trim(),
    );
    if (!_isProvisionalAliasManuallyEdited) {
      _provisionalAliasCtrl.text = gen;
    }
    if (!_isBarcodeManuallyEdited) {
      _barcodeCtrl.text = _provisionalAliasCtrl.text.trim().isNotEmpty
          ? _provisionalAliasCtrl.text.trim()
          : gen;
    }
  }

  /// Checks if the entered or scanned barcode is already assigned to another RWA system.
  Future<bool> _validateBarcodeUniqueness([String? customBarcode]) async {
    final barcodeToTest = (customBarcode ?? _barcodeCtrl.text).trim();
    if (barcodeToTest.isEmpty) return true;

    final RwaSystem? existingSystem = widget.isManagerMode
        ? await DatabaseService.findRwaSystemByBarcode(
            barcodeToTest,
            excludeRwaSystemId: widget.rwaSystem?.id,
          )
        : await LocalDatabaseService.findRwaSystemByBarcode(
            barcodeToTest,
            excludeRwaSystemId: widget.rwaSystem?.id,
          );

    if (existingSystem != null) {
      if (mounted) {
        final sysDesc = existingSystem.displayAlias;
        final locationInfo = [
          if (existingSystem.building.isNotEmpty) existingSystem.building,
          if (existingSystem.floor.isNotEmpty) existingSystem.floor,
          if (existingSystem.room.isNotEmpty) existingSystem.room,
        ].join(', ');
        final locationText = locationInfo.isNotEmpty ? ' ($locationInfo)' : '';

        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
                SizedBox(width: 8),
                Expanded(child: Text('Barcode bereits vergeben')),
              ],
            ),
            content: Text(
              'Der Barcode "$barcodeToTest" wird bereits für RWA-Anlage "$sysDesc"$locationText verwendet.\n\n'
              'Ein Barcode darf nicht mehrfach vergeben werden.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return false;
    }
    return true;
  }

  Future<void> _scanBarcode() async {
    if (_isFormReadOnly) return;
    final scanned = await BarcodeScannerDialog.show(
      context,
      title: 'RWA-Barcode scannen',
    );
    if (scanned != null && scanned.trim().isNotEmpty) {
      final cleanScan = scanned.trim();
      final isUnique = await _validateBarcodeUniqueness(cleanScan);
      if (!isUnique) return;
      if (mounted) {
        setState(() {
          _barcodeCtrl.text = cleanScan;
          _isBarcodeManuallyEdited = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _provisionalAliasCtrl.dispose();
    _barcodeCtrl.dispose();
    _objectAddressCtrl.dispose();
    _buildingCtrl.dispose();
    _floorCtrl.dispose();
    _roomCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _persistCustomRwaOptions() async {
    bool changed = false;
    void addIfCustom(String key, String val) {
      final clean = val.trim();
      if (clean.isEmpty || clean == '-' || clean == '---') return;
      if (RwaOptionsService.addOption(key, clean)) {
        changed = true;
      }
    }

    addIfCustom('systemType', _systemType);
    addIfCustom('centralType', _centralType);
    addIfCustom('fireButton', _fireButtonSpec);
    addIfCustom('smokeDetector', _smokeDetectorSpec);
    addIfCustom('actuator', _actuatorSpec);
    addIfCustom('ventilationButton', _ventilationButtonSpec);
    addIfCustom('emergencyPower', _emergencyPowerSpec);
    addIfCustom('co2Bottles', _co2BottleSpec);
    addIfCustom('thermalBottle', _thermalBottleSpec);
    addIfCustom('rwaFlaps', _rwaFlapSpec);
    addIfCustom('ventilationFlaps', _ventilationFlapSpec);
    addIfCustom('dampers', _damperSpec);

    if (changed) {
      await RwaOptionsService.saveOptions();
    }
  }

  Future<void> _save() async {
    if (_isFormReadOnly || _isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    final address = _objectAddressCtrl.text.trim();
    final building = _buildingCtrl.text.trim();
    final floor = _floorCtrl.text.trim();
    final room = _roomCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    String prov = _provisionalAliasCtrl.text.trim();
    String barcode = _barcodeCtrl.text.trim();
    if (prov.isEmpty && barcode.isNotEmpty) {
      prov = barcode;
    } else if (prov.isEmpty) {
      prov = RwaSystem.generateAlias(
        projectNumber: _projectNumber,
        objectAddress: address,
        building: building,
        floor: floor,
        room: room,
      );
    }

    // Deduplicate auto-generated alias for brand-new systems when not manually edited
    if (widget.rwaSystem == null &&
        !_isProvisionalAliasManuallyEdited &&
        !_isBarcodeManuallyEdited &&
        prov.isNotEmpty) {
      final uniqueProv = widget.isManagerMode
          ? await DatabaseService.ensureUniqueRwaAlias(prov)
          : await LocalDatabaseService.ensureUniqueRwaAlias(prov);
      prov = uniqueProv;
      barcode = uniqueProv;
      _provisionalAliasCtrl.text = uniqueProv;
      _barcodeCtrl.text = uniqueProv;
    } else if (barcode.isEmpty) {
      barcode = prov;
    }

    // Validate barcode BEFORE turning on _isSaving spinner so an AlertDialog doesn't leave a spinner running
    if (!await _validateBarcodeUniqueness(barcode)) {
      return;
    }

    setState(() => _isSaving = true);
    try {

      final defaultSysType = RwaOptionsService.getDefault('systemType');
      final rwa = RwaSystem(
        id: widget.rwaSystem?.id,
        projectNumber: _projectNumber.isNotEmpty ? _projectNumber : 'P-RWA',
        systemAlias: barcode.isNotEmpty ? barcode : null,
        provisionalAlias: prov.isNotEmpty ? prov : null,
        systemType: _systemType.isNotEmpty
            ? _systemType
            : (defaultSysType.isNotEmpty
                ? defaultSysType
                : 'elektromotorisch / CO2'),
        objectAddress: address,
        building: building,
        floor: floor,
        room: room,
        centralType: _centralType,
        fireButtonSpec: _fireButtonSpec,
        smokeDetectorSpec: _smokeDetectorSpec,
        actuatorSpec: _actuatorSpec,
        ventilationButtonSpec: _ventilationButtonSpec,
        emergencyPowerSpec: _emergencyPowerSpec,
        co2BottleSpec: _co2BottleSpec,
        thermalBottleSpec: _thermalBottleSpec,
        rwaFlapSpec: _rwaFlapSpec,
        ventilationFlapSpec: _ventilationFlapSpec,
        damperSpec: _damperSpec,
        systemFunctionOK: widget.rwaSystem?.systemFunctionOK ?? true,
        notes: notes,
      );

      // Persist custom dropdown options once on save (never on every keystroke)
      await _persistCustomRwaOptions();

      int rwaId;
      if (widget.rwaSystem == null) {
        if (widget.isManagerMode) {
          rwaId = await DatabaseService.insertRwaSystem(rwa);
          await DatabaseService.insertInspectionRwa(InspectionRwa(
            inspectionId: widget.inspectionId,
            rwaSystemId: rwaId,
            status: 'InProgress',
            notes: '',
          ).toMap());
        } else {
          rwaId = await LocalDatabaseService.insertRwaSystem(rwa);
          await LocalDatabaseService.insertInspectionRwa(InspectionRwa(
            inspectionId: widget.inspectionId,
            rwaSystemId: rwaId,
            status: 'InProgress',
            notes: '',
          ).toMap());
        }
      } else {
        rwaId = widget.rwaSystem!.id!;
        if (widget.isManagerMode) {
          await DatabaseService.updateRwaSystem(rwa);
        } else {
          await LocalDatabaseService.updateRwaSystem(rwa);
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('RWA-Anlage erfolgreich gespeichert!'),
              backgroundColor: Colors.green),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Speichern der RWA-Anlage: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rwaSystem == null ? 'Neue RWA-Anlage' : 'RWA-Stammdaten bearbeiten'),
        actions: [
          if (!_isFormReadOnly)
            IconButton(
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              onPressed: _isSaving ? null : _save,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_isFormReadOnly)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  border: Border.all(color: Colors.orange.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline, color: Colors.orange.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Schreibgeschützt – dieser RWA-Auftrag ist gesperrt oder historisch.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.orange.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // General Info Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Standort & Identifikation', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 12),
                    // Alias (Generated/Permanent Alias — Manager editable, Inspector read-only)
                    TextFormField(
                      controller: _provisionalAliasCtrl,
                      enabled: widget.isManagerMode && !_isFormReadOnly,
                      onChanged: (val) {
                        _isProvisionalAliasManuallyEdited =
                            val.trim().isNotEmpty;
                      },
                      decoration: InputDecoration(
                        labelText: 'Alias',
                        hintText: 'z. B. 000893-HoheScharStr36-G-TH2',
                        helperText: widget.isManagerMode
                            ? 'Automatisch erzeugter Alias (vom Manager bearbeitbar)'
                            : 'Automatisch erzeugter Alias (schreibgeschützt für Inspektor)',
                        prefixIcon: const Icon(Icons.pin, color: Colors.grey),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Barcode (Physical Barcode / QR — Editable at all times for Inspector & Manager)
                    TextFormField(
                      controller: _barcodeCtrl,
                      enabled: !_isFormReadOnly,
                      maxLength: 32,
                      onChanged: (val) {
                        _isBarcodeManuallyEdited = val.trim().isNotEmpty;
                      },
                      decoration: InputDecoration(
                        labelText: 'Barcode',
                        helperText:
                            'Physischer Barcode / QR-Code der RWA-Anlage (jederzeit bearbeitbar)',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.qr_code_scanner,
                              color: Colors.deepPurple),
                          tooltip: 'Barcode / QR-Code scannen',
                          onPressed: _isFormReadOnly ? null : _scanBarcode,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _objectAddressCtrl,
                      enabled: widget.isManagerMode && !_isFormReadOnly,
                      onChanged: (_) => _onAutoAliasUpdate(),
                      decoration: InputDecoration(
                        labelText: 'Objektadresse',
                        helperText: !widget.isManagerMode
                            ? 'Schreibgeschützt für Inspektor'
                            : null,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _buildingCtrl,
                            enabled: !_isFormReadOnly,
                            onChanged: (_) => _onAutoAliasUpdate(),
                            decoration: const InputDecoration(labelText: 'Gebäude', border: OutlineInputBorder()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _floorCtrl,
                            enabled: !_isFormReadOnly,
                            onChanged: (_) => _onAutoAliasUpdate(),
                            decoration: const InputDecoration(labelText: 'Geschoss', border: OutlineInputBorder()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _roomCtrl,
                            enabled: !_isFormReadOnly,
                            onChanged: (_) => _onAutoAliasUpdate(),
                            decoration: const InputDecoration(labelText: 'Raum', border: OutlineInputBorder()),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // System Properties Card (Dropdowns with new input)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Anlageneigenschaften & Komponenten', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'RWA-Systemtyp',
                      currentValue: _systemType,
                      options: RwaOptionsService.getOptions('systemType'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _systemType = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Zentrale Fabrikat / Typ',
                      currentValue: _centralType,
                      options: RwaOptionsService.getOptions('centralType'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _centralType = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Feuertaster / Handauslöser',
                      currentValue: _fireButtonSpec,
                      options: RwaOptionsService.getOptions('fireButton'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _fireButtonSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Rauch- und Wärmemelder',
                      currentValue: _smokeDetectorSpec,
                      options: RwaOptionsService.getOptions('smokeDetector'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _smokeDetectorSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Antriebe / Öffneraggregate',
                      currentValue: _actuatorSpec,
                      options: RwaOptionsService.getOptions('actuator'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _actuatorSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Lüftungstaster',
                      currentValue: _ventilationButtonSpec,
                      options: RwaOptionsService.getOptions('ventilationButton'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _ventilationButtonSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Notstromversorgung / Akkus',
                      currentValue: _emergencyPowerSpec,
                      options: RwaOptionsService.getOptions('emergencyPower'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _emergencyPowerSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'CO2-Flaschen',
                      currentValue: _co2BottleSpec,
                      options: RwaOptionsService.getOptions('co2Bottles'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _co2BottleSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Thermische Auslöser',
                      currentValue: _thermalBottleSpec,
                      options: RwaOptionsService.getOptions('thermalBottle'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _thermalBottleSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'RWA-Klappen / Lamellen',
                      currentValue: _rwaFlapSpec,
                      options: RwaOptionsService.getOptions('rwaFlaps'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _rwaFlapSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Zuluft / Zuluftflügel',
                      currentValue: _ventilationFlapSpec,
                      options: RwaOptionsService.getOptions('ventilationFlaps'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _ventilationFlapSpec = val);
                      },
                    ),
                    const SizedBox(height: 12),

                    EditableDropdownField(
                      label: 'Zuluftklappen / Nachströmung',
                      currentValue: _damperSpec,
                      options: RwaOptionsService.getOptions('dampers'),
                      enabled: !_isFormReadOnly,
                      includeUnknownOption: false,
                      onChanged: (val) {
                        if (_isFormReadOnly) return;
                        setState(() => _damperSpec = val);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Notes
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: TextFormField(
                  controller: _notesCtrl,
                  enabled: !_isFormReadOnly,
                  readOnly: _isFormReadOnly,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Allgemeine Notizen / Bemerkungen',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
