import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../services/photo_export_service.dart';
import '../services/rwa_options_service.dart';
import '../utils/error_status_helper.dart';
import '../utils/inspection_year_utils.dart';
import '../utils/photo_name_helper.dart';
import '../widgets/full_screen_photo_viewer.dart';

class RwaErrorManagementPage extends StatefulWidget {
  final int rwaSystemId;
  final String systemAlias;
  final int inspectionId;
  final int inspectionRwaId;
  final String initialSettingName;
  final bool isManagerMode;
  final bool isReadOnly;

  const RwaErrorManagementPage({
    super.key,
    required this.rwaSystemId,
    required this.systemAlias,
    required this.inspectionId,
    required this.inspectionRwaId,
    this.initialSettingName = '',
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<RwaErrorManagementPage> createState() => _RwaErrorManagementPageState();
}

class _RwaErrorManagementPageState extends State<RwaErrorManagementPage> {
  List<InspectionRwaError> _errors = [];
  List<ErrorCatalog> _catalog = [];
  bool _isLoading = true;
  bool _hasChanges = false;
  bool _isDbReadOnly = false;
  final ImagePicker _picker = ImagePicker();

  bool get _isEffectiveReadOnly => widget.isReadOnly || _isDbReadOnly;

  static const List<String> _normalizedSeverities = [
    'low',
    'medium',
    'high',
    'critical',
  ];

  static String _normalizeSeverity(String? raw) =>
      ErrorStatusHelper.normalizeSeverity(raw);

  static String _severityLabel(String severity) {
    switch (_normalizeSeverity(severity)) {
      case 'low':
        return 'Niedrig';
      case 'high':
        return 'Hoch';
      case 'critical':
        return 'Kritisch';
      case 'medium':
      default:
        return 'Mittel';
    }
  }

  static bool _isResolved(String status) =>
      ErrorStatusHelper.isResolved(status);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  /// Fallback seeding for Inspector devices whose local DB has no RWA catalog yet.
  Future<void> _seedLocalRwaCatalogIfEmpty() async {
    String? rawJson;
    try {
      final projectFile =
          File(p.join(Directory.current.path, 'rwa_error_catalog.json'));
      if (await projectFile.exists()) {
        rawJson = await projectFile.readAsString();
      }
    } catch (_) {}

    if (rawJson == null || rawJson.trim().isEmpty) {
      try {
        rawJson = await rootBundle.loadString('rwa_error_catalog.json');
      } catch (_) {}
    }
    if (rawJson == null || rawJson.trim().isEmpty) return;

    try {
      final decoded = jsonDecode(rawJson);
      final items = <ErrorCatalog>[];
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final code = (item['code'] ?? '').toString().trim();
            final desc = (item['description'] ?? '').toString().trim();
            if (code.isEmpty || desc.isEmpty) continue;
            items.add(ErrorCatalog(
              code: code,
              description: desc,
              category: (item['category'] ?? 'RWA').toString().trim(),
              severity: _normalizeSeverity(item['severity']?.toString()),
              recommendation: (item['recommendation'] ?? '').toString().trim(),
              normReference: (item['normReference'] ?? '').toString().trim(),
              status: 'Approved',
              assetType: 'rwa',
            ));
          }
        }
      } else if (decoded is Map<String, dynamic>) {
        if (decoded['errors'] is List) {
          for (final item in decoded['errors'] as List<dynamic>) {
            if (item is Map<String, dynamic>) {
              final code = (item['code'] ?? '').toString().trim();
              final desc = (item['description'] ?? '').toString().trim();
              if (code.isEmpty || desc.isEmpty) continue;
              items.add(ErrorCatalog(
                code: code,
                description: desc,
                category: (item['category'] ?? 'RWA').toString().trim(),
                severity: _normalizeSeverity(item['severity']?.toString()),
                recommendation:
                    (item['recommendation'] ?? '').toString().trim(),
                normReference: (item['normReference'] ?? '').toString().trim(),
                status: 'Approved',
                assetType: 'rwa',
              ));
            }
          }
        } else {
          decoded.forEach((codeKey, value) {
            if (value is Map<String, dynamic>) {
              final code = codeKey.trim();
              final desc = (value['description'] ?? '').toString().trim();
              if (code.isEmpty || desc.isEmpty) return;
              items.add(ErrorCatalog(
                code: code,
                description: desc,
                category: (value['category'] ?? 'RWA').toString().trim(),
                severity: _normalizeSeverity(value['severity']?.toString()),
                recommendation:
                    (value['recommendation'] ?? '').toString().trim(),
                normReference: (value['normReference'] ?? '').toString().trim(),
                status: 'Approved',
                assetType: 'rwa',
              ));
            }
          });
        }
      }
      if (items.isNotEmpty) {
        await LocalDatabaseService.insertErrorCatalogItems(items);
      }
    } catch (_) {}
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      await RwaOptionsService.ensureLoaded();
      Map<String, dynamic>? insp;
      if (widget.isManagerMode) {
        insp = await DatabaseService.getInspectionById(widget.inspectionId);
        _catalog = await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
        if (_catalog.isEmpty) {
          await DatabaseService.checkAndInitializeRwaCatalog();
          _catalog = await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
        }
        _errors =
            await DatabaseService.getInspectionRwaErrors(widget.inspectionRwaId);
      } else {
        insp = await LocalDatabaseService.getInspectionById(widget.inspectionId);
        _catalog =
            await LocalDatabaseService.getAllErrorCatalog(assetType: 'rwa');
        if (_catalog.isEmpty) {
          await _seedLocalRwaCatalogIfEmpty();
          _catalog =
              await LocalDatabaseService.getAllErrorCatalog(assetType: 'rwa');
        }
        _errors = await LocalDatabaseService.getInspectionRwaErrors(
            widget.inspectionRwaId);
      }

      if (insp != null) {
        _isDbReadOnly = !InspectionYearUtils.isEditable(
          isManagerMode: widget.isManagerMode,
          dateValue: insp['date'],
          isLocked: insp['isLocked'],
        );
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

  Future<void> _toggleResolutionStatus(InspectionRwaError err) async {
    if (_isEffectiveReadOnly) return;
    final nextStatus = _isResolved(err.resolutionStatus) ? 'Open' : 'Resolved';
    final updated = err.copyWith(resolutionStatus: nextStatus);
    if (widget.isManagerMode) {
      await DatabaseService.insertInspectionRwaError(updated);
    } else {
      await LocalDatabaseService.insertInspectionRwaError(updated);
    }
    _hasChanges = true;
    await _loadData();
  }

  Future<void> _showAddOrEditErrorDialog(
      {InspectionRwaError? existingError}) async {
    if (_isEffectiveReadOnly) return;
    await RwaOptionsService.ensureLoaded();
    if (!mounted) return;
    final availableSettings = RwaOptionsService.einrichtungSettings;
    String selectedSetting = existingError?.settingName ??
        (widget.initialSettingName.isNotEmpty
            ? widget.initialSettingName
            : availableSettings.first);

    ErrorCatalog? selectedCatalogItem;
    if (existingError != null) {
      selectedCatalogItem =
          _catalog.where((c) => c.code == existingError.errorCode).firstOrNull;
    }

    final notesController =
        TextEditingController(text: existingError?.notes ?? '');
    final newCodeController = TextEditingController();
    final newDescController = TextEditingController();
    final newCatController = TextEditingController(text: selectedSetting);

    String selectedSeverity = _normalizeSeverity(existingError?.severity);
    bool createNewCatalogProposal = false;
    final List<String> dialogPhotos =
        PhotoExportService.splitAttachmentEntries(existingError?.attachments ?? '')
            .toList();

    try {
      Future<void> pickPhoto(
          BuildContext dialogCtx,
          ImageSource source,
          StateSetter setDialogState) async {
        try {
          final picked = await _picker.pickImage(
            source: source,
            maxWidth: 1280,
            imageQuality: 80,
          );
          if (picked != null) {
            final bytes = await picked.readAsBytes();
            final b64 = base64Encode(bytes);
            if (dialogCtx.mounted) {
              setDialogState(() {
                dialogPhotos.add(b64);
              });
            }
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Foto konnte nicht geladen werden: $e')),
            );
          }
        }
      }

      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (dialogCtx, setDialogState) {
              return AlertDialog(
                title: Text(existingError == null
                    ? 'Neuen Mangel erfassen'
                    : 'Mangel bearbeiten'),
                content: SingleChildScrollView(
                  child: SizedBox(
                    width: 480,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Setting selector
                        DropdownButtonFormField<String>(
                          initialValue:
                              availableSettings.contains(selectedSetting)
                                  ? selectedSetting
                                  : availableSettings.first,
                          decoration: const InputDecoration(
                              labelText: 'Einrichtung / Bauteil'),
                          items: availableSettings.map((s) {
                            return DropdownMenuItem(value: s, child: Text(s));
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() {
                                selectedSetting = val;
                                if (newCatController.text.trim().isEmpty) {
                                  newCatController.text = val;
                                }
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 12),

                        // Toggle to propose/create a new RWA catalog entry
                        if (existingError == null)
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              widget.isManagerMode
                                  ? 'Neuen RWA-Katalogfehler anlegen'
                                  : 'Neuen RWA-Fehler für Katalog vorschlagen',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              widget.isManagerMode
                                  ? 'Wird direkt im RWA-Katalog freigegeben'
                                  : 'Wird als Vorschlag (Pending) zur Freigabe eingereicht',
                              style: const TextStyle(fontSize: 11),
                            ),
                            value: createNewCatalogProposal,
                            onChanged: (val) {
                              setDialogState(() {
                                createNewCatalogProposal = val;
                                if (val &&
                                    newCatController.text.trim().isEmpty) {
                                  newCatController.text = selectedSetting;
                                }
                              });
                            },
                          ),

                        if (!createNewCatalogProposal) ...[
                          // Error catalog code selector
                          DropdownButtonFormField<String>(
                            initialValue: selectedCatalogItem?.code,
                            decoration: const InputDecoration(
                                labelText:
                                    'Katalog-Fehler (Code / Beschreibung)'),
                            isExpanded: true,
                            items: _catalog.map((c) {
                              return DropdownMenuItem<String>(
                                value: c.code,
                                child: Text(
                                  '${c.code} - ${c.description}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              );
                            }).toList(),
                            onChanged: (codeVal) {
                              setDialogState(() {
                                selectedCatalogItem = _catalog
                                    .where((c) => c.code == codeVal)
                                    .firstOrNull;
                                if (selectedCatalogItem != null &&
                                    notesController.text.isEmpty) {
                                  notesController.text =
                                      selectedCatalogItem!.description;
                                }
                              });
                            },
                          ),
                        ] else ...[
                          TextField(
                            controller: newCodeController,
                            decoration: const InputDecoration(
                              labelText:
                                  'Fehlercode (optional, sonst automatisch)',
                              hintText: 'z. B. RWA-FT-099',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: newCatController,
                            decoration: const InputDecoration(
                              labelText: 'Kategorie',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: newDescController,
                            decoration: const InputDecoration(
                              labelText: 'Katalog-Beschreibung *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),

                        // Severity (normalized: low, medium, high, critical)
                        DropdownButtonFormField<String>(
                          initialValue: selectedSeverity,
                          decoration:
                              const InputDecoration(labelText: 'Schweregrad'),
                          items: _normalizedSeverities.map((sev) {
                            return DropdownMenuItem(
                              value: sev,
                              child: Text(_severityLabel(sev)),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => selectedSeverity = val);
                            }
                          },
                        ),
                        const SizedBox(height: 12),

                        // Notes / Description (single TextField when proposal toggle is OFF)
                        TextField(
                          controller: notesController,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Beschreibung / Feststellung',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Defect photo attachments
                        Row(
                          children: [
                            Text(
                              'Fotos (${dialogPhotos.length})',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              icon: const Icon(Icons.camera_alt, size: 18),
                              label: const Text('Kamera'),
                              onPressed: () => pickPhoto(
                                  dialogCtx, ImageSource.camera, setDialogState),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.photo_library, size: 18),
                              label: const Text('Galerie'),
                              onPressed: () => pickPhoto(dialogCtx,
                                  ImageSource.gallery, setDialogState),
                            ),
                          ],
                        ),
                        if (dialogPhotos.isNotEmpty)
                          SizedBox(
                            height: 72,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: dialogPhotos.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, idx) {
                                final raw = dialogPhotos[idx];
                                final bytes = ErrorStatusHelper
                                    .tryDecodePhotoBase64(raw);
                                return Stack(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: bytes != null
                                          ? Image.memory(
                                              bytes,
                                              width: 68,
                                              height: 68,
                                              fit: BoxFit.cover,
                                            )
                                          : Container(
                                              width: 68,
                                              height: 68,
                                              color: Colors.grey.shade200,
                                              child: const Icon(Icons.image),
                                            ),
                                    ),
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: InkWell(
                                        onTap: () => setDialogState(
                                            () => dialogPhotos.removeAt(idx)),
                                        child: Container(
                                          decoration: const BoxDecoration(
                                            color: Colors.black54,
                                            shape: BoxShape.circle,
                                          ),
                                          padding: const EdgeInsets.all(2),
                                          child: const Icon(Icons.close,
                                              size: 14, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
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
                      if (createNewCatalogProposal) {
                        if (newDescController.text.trim().isEmpty &&
                            notesController.text.trim().isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Bitte eine Beschreibung für den neuen RWA-Fehler eingeben.')),
                          );
                          return;
                        }
                        final requestedCode = newCodeController.text.trim();
                        if (requestedCode.isNotEmpty &&
                            _catalog.any((c) =>
                                c.code.trim().toLowerCase() ==
                                requestedCode.toLowerCase())) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Fehlercode "$requestedCode" existiert bereits im RWA-Katalog. Bitte anderen Code wählen.'),
                              backgroundColor: Colors.orange,
                            ),
                          );
                          return;
                        }
                      } else if (notesController.text.trim().isEmpty &&
                          selectedCatalogItem == null) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Bitte eine Beschreibung oder einen Katalogfehler wählen.')),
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
        String code;
        int? linkedErrorId;
        String desc;

        if (createNewCatalogProposal && existingError == null) {
          final proposalDesc = newDescController.text.trim().isNotEmpty
              ? newDescController.text.trim()
              : notesController.text.trim();
          final proposalCat = newCatController.text.trim().isNotEmpty
              ? newCatController.text.trim()
              : selectedSetting;
          code = newCodeController.text.trim();
          if (code.isEmpty) {
            final basePrefix = widget.isManagerMode ? 'RWA-CUST-' : 'REQ-RWA-';
            var candidate =
                '$basePrefix${DateTime.now().millisecondsSinceEpoch}';
            while (_catalog.any(
                (c) => c.code.trim().toLowerCase() == candidate.toLowerCase())) {
              candidate = '${candidate}_1';
            }
            code = candidate;
          }

          final newCatItem = ErrorCatalog(
            code: code,
            description: proposalDesc,
            category: proposalCat,
            severity: selectedSeverity,
            status: widget.isManagerMode ? 'Approved' : 'Pending',
            assetType: 'rwa',
            requestedBy: widget.isManagerMode ? 'Manager' : 'Inspector',
            requestDate: DateTime.now(),
            sourceInspectionRwaId: widget.inspectionRwaId,
          );
          try {
            linkedErrorId = widget.isManagerMode
                ? await DatabaseService.insertErrorCatalog(newCatItem)
                : await LocalDatabaseService.insertErrorCatalog(newCatItem);
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Katalogfehler konnte nicht angelegt werden: $e'),
                  backgroundColor: Colors.red,
                ),
              );
            }
            return;
          }

          desc = notesController.text.trim().isNotEmpty
              ? notesController.text.trim()
              : proposalDesc;
        } else {
          if (selectedCatalogItem != null) {
            code = selectedCatalogItem!.code;
            linkedErrorId = selectedCatalogItem!.errorId;
          } else if (existingError != null) {
            code = existingError.errorCode.isNotEmpty
                ? existingError.errorCode
                : 'RWA-GEN-001';
            linkedErrorId = existingError.errorId;
          } else {
            code = 'RWA-GEN-001';
            linkedErrorId = _catalog
                .where((c) => c.code == 'RWA-GEN-001')
                .firstOrNull
                ?.errorId;
          }
          desc = notesController.text.trim().isNotEmpty
              ? notesController.text.trim()
              : (selectedCatalogItem?.description ??
                  (existingError?.notes.isNotEmpty == true
                      ? existingError!.notes
                      : 'Mangel festgestellt'));
        }

        final attachmentsStr = dialogPhotos.join(',');

        if (existingError == null) {
          final newError = InspectionRwaError(
            inspectionRwaId: widget.inspectionRwaId,
            settingName: selectedSetting,
            errorId: linkedErrorId,
            errorCode: code,
            quantity: 1,
            severity: selectedSeverity,
            notes: desc,
            resolutionStatus: 'Open',
            attachments: attachmentsStr,
          );

          if (widget.isManagerMode) {
            await DatabaseService.insertInspectionRwaError(newError);
          } else {
            await LocalDatabaseService.insertInspectionRwaError(newError);
          }
        } else {
          final updated = existingError.copyWith(
            settingName: selectedSetting,
            errorId: linkedErrorId,
            errorCode: code,
            severity: selectedSeverity,
            notes: desc,
            attachments: attachmentsStr,
          );

          if (widget.isManagerMode) {
            await DatabaseService.insertInspectionRwaError(updated);
          } else {
            await LocalDatabaseService.insertInspectionRwaError(updated);
          }
        }

        _hasChanges = true;
        await _loadData();
      }
    } finally {
      notesController.dispose();
      newCodeController.dispose();
      newDescController.dispose();
      newCatController.dispose();
    }
  }

  Future<void> _deleteError(int errorId) async {
    if (_isEffectiveReadOnly) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mangel löschen?'),
        content: const Text('Möchten Sie diesen Mangel wirklich entfernen?'),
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
        await DatabaseService.deleteInspectionRwaError(errorId);
      } else {
        await LocalDatabaseService.deleteInspectionRwaError(errorId);
      }
      _hasChanges = true;
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_hasChanges);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(
            onPressed: () => Navigator.of(context).pop(_hasChanges),
          ),
          title: Text('Mängel: ${widget.systemAlias}'),
        ),
        floatingActionButton: _isEffectiveReadOnly
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _showAddOrEditErrorDialog(),
                icon: const Icon(Icons.add),
                label: const Text('Mangel erfassen'),
              ),
        body: Column(
          children: [
            if (_isEffectiveReadOnly)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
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
                        'Schreibgeschützt – Mängel können nicht bearbeitet werden.',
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
            Expanded(
              child: _isLoading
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
                                'Keine Mängel für dieses RWA-System erfasst.',
                                style:
                                    TextStyle(fontSize: 16, color: Colors.grey),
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
                      final resolved = _isResolved(err.resolutionStatus);
                      final normSev = _normalizeSeverity(err.severity);
                      final photos = PhotoExportService.splitAttachmentEntries(
                          err.attachments);
                      final photoCount = photos.length;

                      Color severityColor = Colors.orange;
                      if (resolved) {
                        severityColor = Colors.green.shade700;
                      } else if (normSev == 'critical' || normSev == 'high') {
                        severityColor = Colors.red.shade700;
                      } else if (normSev == 'low') {
                        severityColor = Colors.amber.shade700;
                      }

                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor:
                                severityColor.withValues(alpha: 0.2),
                            child: Icon(
                              resolved ? Icons.check_circle : Icons.warning,
                              color: severityColor,
                              size: 20,
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${err.settingName}: ${err.errorCode}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    decoration: resolved
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: resolved
                                      ? Colors.green.shade100
                                      : Colors.red.shade50,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  resolved ? 'Behoben' : 'Offen',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: resolved
                                        ? Colors.green.shade900
                                        : Colors.red.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(err.notes,
                                  style: const TextStyle(fontSize: 13)),
                              Text(
                                'Schweregrad: ${_severityLabel(err.severity)}${photoCount > 0 ? ' • $photoCount Foto(s)' : ''}',
                                style: TextStyle(
                                    fontSize: 11, color: Colors.grey.shade700),
                              ),
                              if (cat?.recommendation.isNotEmpty == true)
                                Text(
                                  'Empfehlung: ${cat!.recommendation}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.blueGrey.shade700),
                                ),
                              if (photoCount > 0) ...[
                                const SizedBox(height: 6),
                                SizedBox(
                                  height: 56,
                                  child: ListView.builder(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: photos.length,
                                    itemBuilder: (ctx, pIdx) {
                                      final decoded = ErrorStatusHelper
                                          .tryDecodePhotoBase64(photos[pIdx]);
                                      return GestureDetector(
                                        onTap: () {
                                          final photoNames =
                                              PhotoNameHelper.formatPhotoNames(
                                            doorAlias: widget.systemAlias,
                                            errorCode: err.errorCode,
                                            photoCount: photos.length,
                                            extension: '',
                                          );
                                          showDialog(
                                            context: context,
                                            builder: (_) =>
                                                FullScreenPhotoGalleryViewer(
                                              photos: photos,
                                              photoNames: photoNames,
                                              initialIndex: pIdx,
                                            ),
                                          );
                                        },
                                        child: Container(
                                          width: 56,
                                          height: 56,
                                          margin:
                                              const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            color: Colors.grey.shade200,
                                          ),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            child: decoded != null
                                                ? Image.memory(
                                                    decoded,
                                                    fit: BoxFit.cover,
                                                    cacheWidth: 120,
                                                    errorBuilder:
                                                        (_, __, ___) =>
                                                            const Icon(
                                                      Icons.broken_image,
                                                      size: 20,
                                                    ),
                                                  )
                                                : const Icon(
                                                    Icons.broken_image,
                                                    size: 20,
                                                  ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ],
                          ),
                          trailing: _isEffectiveReadOnly
                              ? null
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        resolved
                                            ? Icons.replay
                                            : Icons.check_circle_outline,
                                        color: resolved
                                            ? Colors.orange
                                            : Colors.green,
                                        size: 20,
                                      ),
                                      tooltip: resolved
                                          ? 'Als Offen markieren'
                                          : 'Als Behoben markieren',
                                      onPressed: () =>
                                          _toggleResolutionStatus(err),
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
                                ),
                        ),
                      );
                    },
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
