import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/gate_options_service.dart';
import '../services/local_database_service.dart';
import '../widgets/full_screen_photo_viewer.dart';
import '../widgets/master_portal_home_button.dart';

class GateErrorManagementPage extends StatefulWidget {
  final int gateSystemId;
  final String gateAlias;
  final String templateType;
  final int inspectionId;
  final int inspectionGateId;
  final String initialSettingName;
  final bool isManagerMode;
  final bool isReadOnly;

  const GateErrorManagementPage({
    super.key,
    required this.gateSystemId,
    required this.gateAlias,
    this.templateType = GateSystem.templateSchiebetor,
    required this.inspectionId,
    required this.inspectionGateId,
    this.initialSettingName = '',
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<GateErrorManagementPage> createState() =>
      _GateErrorManagementPageState();
}

class _GateErrorManagementPageState extends State<GateErrorManagementPage> {
  List<InspectionGateError> _errors = [];
  List<ErrorCatalog> _catalog = [];
  bool _isLoading = true;
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      await GateOptionsService.ensureLoaded();
      if (widget.isManagerMode) {
        _catalog = await DatabaseService.getAllErrorCatalog(assetType: 'gate');
        if (_catalog.isEmpty) {
          await DatabaseService.checkAndInitializeGateCatalog();
          _catalog = await DatabaseService.getAllErrorCatalog(assetType: 'gate');
        }
        _errors =
            await DatabaseService.getInspectionGateErrors(widget.inspectionGateId);
      } else {
        _catalog =
            await LocalDatabaseService.getAllErrorCatalog(assetType: 'gate');
        _errors = await LocalDatabaseService.getInspectionGateErrors(
            widget.inspectionGateId);
      }
      if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Laden der Mängel: $e'),
            backgroundColor: Colors.red,
          ),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  Future<String?> _pickImageAsBase64(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final XFile? image = await picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 80,
      );
      if (image == null) return null;
      final file = File(image.path);
      final bytes = await file.readAsBytes();
      return base64Encode(bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler beim Auswählen des Fotos: $e')),
        );
      }
      return null;
    }
  }

  Future<void> _addPhotoToError(
      InspectionGateError error, ImageSource source) async {
    final base64Str = await _pickImageAsBase64(source);
    if (base64Str == null) return;

    final photos =
        error.attachments.split(',').where((s) => s.trim().isNotEmpty).toList();
    photos.add(base64Str);
    final updated = error.copyWith(attachments: photos.join(','));

    if (widget.isManagerMode) {
      if (error.id != null) {
        await DatabaseService.deleteInspectionGateError(error.id!);
      }
      await DatabaseService.insertInspectionGateError(updated);
    } else {
      await LocalDatabaseService.insertInspectionGateError(updated);
    }
    _hasChanges = true;
    await _loadData();
  }

  Future<void> _removePhotoFromError(
      InspectionGateError error, int photoIndex) async {
    final photos =
        error.attachments.split(',').where((s) => s.trim().isNotEmpty).toList();
    if (photoIndex < 0 || photoIndex >= photos.length) return;
    photos.removeAt(photoIndex);
    final updated = error.copyWith(attachments: photos.join(','));

    if (widget.isManagerMode) {
      if (error.id != null) {
        await DatabaseService.deleteInspectionGateError(error.id!);
      }
      await DatabaseService.insertInspectionGateError(updated);
    } else {
      await LocalDatabaseService.insertInspectionGateError(updated);
    }
    _hasChanges = true;
    await _loadData();
  }

  Future<void> _showAddOrEditErrorDialog(
      {InspectionGateError? existingError}) async {
    final templateItems =
        GateOptionsService.getChecklistItemNames(widget.templateType);
    final availableSettings = <String>{
      ...templateItems,
      if (widget.initialSettingName.isNotEmpty) widget.initialSettingName,
      if (existingError != null && existingError.settingName.isNotEmpty)
        existingError.settingName,
      'Sonstiges',
    }.toList();

    String selectedSetting = existingError?.settingName.isNotEmpty == true
        ? existingError!.settingName
        : (widget.initialSettingName.isNotEmpty
            ? widget.initialSettingName
            : availableSettings.first);

    ErrorCatalog? selectedCatalogItem;
    if (existingError != null) {
      selectedCatalogItem =
          _catalog.where((c) => c.code == existingError.errorCode).firstOrNull;
    }

    final notesController =
        TextEditingController(text: existingError?.notes ?? '');
    String selectedSeverity = existingError?.severity ?? 'high';
    const severities = ['low', 'medium', 'high', 'critical'];
    if (!severities.contains(selectedSeverity.toLowerCase())) {
      selectedSeverity = 'medium';
    } else {
      selectedSeverity = selectedSeverity.toLowerCase();
    }

    String selectedStatus = existingError?.resolutionStatus ?? 'Open';
    const statuses = ['Open', 'In Progress', 'Resolved'];
    if (!statuses.contains(selectedStatus)) {
      selectedStatus = 'Open';
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(existingError == null
                  ? 'Neuen Tor-Mangel erfassen'
                  : 'Tor-Mangel bearbeiten'),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 500,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: availableSettings.contains(selectedSetting)
                            ? selectedSetting
                            : availableSettings.first,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'Einrichtung / Prüfpunkt'),
                        items: availableSettings
                            .map((s) => DropdownMenuItem(
                                value: s,
                                child: Text(s, overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => selectedSetting = val);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedCatalogItem?.code,
                        decoration: const InputDecoration(
                            labelText: 'Katalog-Fehler (TOR-Code / Beschreibung)'),
                        isExpanded: true,
                        items: _catalog
                            .map((c) => DropdownMenuItem<String>(
                                  value: c.code,
                                  child: Text(
                                    '${c.code} – ${c.description}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ))
                            .toList(),
                        onChanged: (codeVal) {
                          setDialogState(() {
                            selectedCatalogItem = _catalog
                                .where((c) => c.code == codeVal)
                                .firstOrNull;
                            if (selectedCatalogItem != null) {
                              selectedSeverity =
                                  selectedCatalogItem!.severity.toLowerCase();
                              if (!severities.contains(selectedSeverity)) {
                                selectedSeverity = 'medium';
                              }
                              if (notesController.text.isEmpty) {
                                notesController.text =
                                    selectedCatalogItem!.description;
                              }
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey('gate_sev_$selectedSeverity'),
                              initialValue: selectedSeverity,
                              decoration: const InputDecoration(
                                  labelText: 'Schweregrad'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'low', child: Text('Niedrig')),
                                DropdownMenuItem(
                                    value: 'medium', child: Text('Mittel')),
                                DropdownMenuItem(
                                    value: 'high', child: Text('Hoch')),
                                DropdownMenuItem(
                                    value: 'critical', child: Text('Kritisch')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setDialogState(() => selectedSeverity = val);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: selectedStatus,
                              decoration:
                                  const InputDecoration(labelText: 'Status'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'Open', child: Text('Offen')),
                                DropdownMenuItem(
                                    value: 'In Progress',
                                    child: Text('In Bearbeitung')),
                                DropdownMenuItem(
                                    value: 'Resolved', child: Text('Gelöst')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setDialogState(() => selectedStatus = val);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: notesController,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Beschreibung / Feststellung',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Abbrechen'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (notesController.text.trim().isEmpty &&
                        selectedCatalogItem == null) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text(
                              'Bitte eine Beschreibung oder einen Katalogfehler wählen.'),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(ctx, true);
                  },
                  child: const Text('Speichern'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == true) {
      final code = selectedCatalogItem?.code ?? 'TOR-GEN-001';
      final desc = notesController.text.trim().isNotEmpty
          ? notesController.text.trim()
          : (selectedCatalogItem?.description ?? 'Mangel festgestellt');

      if (existingError == null) {
        final newError = InspectionGateError(
          inspectionGateId: widget.inspectionGateId,
          settingName: selectedSetting,
          errorId: selectedCatalogItem?.errorId,
          errorCode: code,
          quantity: 1,
          severity: selectedSeverity,
          notes: desc,
          resolutionStatus: selectedStatus,
        );

        if (widget.isManagerMode) {
          await DatabaseService.insertInspectionGateError(newError);
        } else {
          await LocalDatabaseService.insertInspectionGateError(newError);
        }
      } else {
        final updated = existingError.copyWith(
          settingName: selectedSetting,
          errorId: selectedCatalogItem?.errorId,
          errorCode: code,
          severity: selectedSeverity,
          notes: desc,
          resolutionStatus: selectedStatus,
        );

        if (widget.isManagerMode) {
          if (existingError.id != null) {
            await DatabaseService.deleteInspectionGateError(existingError.id!);
          }
          await DatabaseService.insertInspectionGateError(updated);
        } else {
          await LocalDatabaseService.insertInspectionGateError(updated);
        }
      }

      _hasChanges = true;
      await _loadData();
    }
  }

  Future<void> _deleteError(int errorId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mangel löschen?'),
        content: const Text('Möchten Sie diesen Tor-Mangel wirklich entfernen?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (widget.isManagerMode) {
        await DatabaseService.deleteInspectionGateError(errorId);
      } else {
        await LocalDatabaseService.deleteInspectionGateError(errorId);
      }
      _hasChanges = true;
      await _loadData();
    }
  }

  Color _severityColor(String severity) {
    switch (severity.toLowerCase()) {
      case 'critical':
        return Colors.purple;
      case 'high':
      case 'major':
        return Colors.red.shade700;
      case 'medium':
        return Colors.orange.shade800;
      case 'low':
      case 'minor':
      default:
        return Colors.blue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.pop(context, _hasChanges);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Mängel: ${widget.gateAlias}'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context, _hasChanges),
          ),
          actions: [
            MasterPortalHomeButton(isManagerMode: widget.isManagerMode),
          ],
        ),
        floatingActionButton: widget.isReadOnly
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _showAddOrEditErrorDialog(),
                icon: const Icon(Icons.add),
                label: const Text('Mangel erfassen'),
              ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _errors.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.check_circle_outline,
                            size: 64, color: Colors.green.shade400),
                        const SizedBox(height: 12),
                        const Text(
                          'Keine Mängel für dieses Tor erfasst.',
                          style: TextStyle(fontSize: 16, color: Colors.grey),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _errors.length,
                    itemBuilder: (context, index) {
                      final err = _errors[index];
                      final cat = _catalog
                          .where((c) => c.code == err.errorCode)
                          .firstOrNull;
                      final sevColor = _severityColor(err.severity);
                      final photos = err.attachments
                          .split(',')
                          .where((s) => s.trim().isNotEmpty)
                          .toList();

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor:
                                        sevColor.withValues(alpha: 0.18),
                                    child: Icon(Icons.warning,
                                        color: sevColor, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${err.settingName}: ${err.errorCode}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(err.notes,
                                            style:
                                                const TextStyle(fontSize: 13)),
                                        if (cat?.recommendation.isNotEmpty ==
                                            true)
                                          Text(
                                            'Empfehlung: ${cat!.recommendation}',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color:
                                                    Colors.blueGrey.shade700),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (!widget.isReadOnly) ...[
                                    IconButton(
                                      icon: const Icon(Icons.add_a_photo,
                                          size: 20, color: Colors.teal),
                                      tooltip: 'Foto hinzufügen',
                                      onPressed: () => _addPhotoToError(
                                          err, ImageSource.gallery),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit, size: 20),
                                      onPressed: () =>
                                          _showAddOrEditErrorDialog(
                                              existingError: err),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete,
                                          color: Colors.red, size: 20),
                                      onPressed: err.id != null
                                          ? () => _deleteError(err.id!)
                                          : null,
                                    ),
                                  ],
                                ],
                              ),
                              if (photos.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: photos.asMap().entries.map((entry) {
                                    final idx = entry.key;
                                    final b64 = entry.value;
                                    try {
                                      final bytes = base64Decode(b64);
                                      return Stack(
                                        children: [
                                          GestureDetector(
                                            onTap: () {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      FullScreenPhotoGalleryViewer(
                                                    photos: photos,
                                                    initialIndex: idx,
                                                    photoNames: List.generate(
                                                      photos.length,
                                                      (i) =>
                                                          '${widget.gateAlias}_${err.errorCode}_${i + 1}.jpg',
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              child: Image.memory(
                                                bytes,
                                                width: 68,
                                                height: 68,
                                                fit: BoxFit.cover,
                                              ),
                                            ),
                                          ),
                                          if (!widget.isReadOnly)
                                            Positioned(
                                              top: 2,
                                              right: 2,
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _removePhotoFromError(
                                                        err, idx),
                                                child: Container(
                                                  decoration:
                                                      const BoxDecoration(
                                                    color: Colors.black54,
                                                    shape: BoxShape.circle,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.all(2),
                                                  child: const Icon(Icons.close,
                                                      size: 14,
                                                      color: Colors.white),
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    } catch (_) {
                                      return const SizedBox.shrink();
                                    }
                                  }).toList(),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
