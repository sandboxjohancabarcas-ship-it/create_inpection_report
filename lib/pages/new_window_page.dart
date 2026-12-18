import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../services/window_options_service.dart';
import '../utils/date_format_helper.dart';
import '../utils/inspection_year_utils.dart';
import '../utils/property_photo_helper.dart';
import '../widgets/barcode_scanner_dialog.dart';
import '../widgets/editable_dropdown_field.dart';
import '../widgets/full_screen_photo_viewer.dart';
import '../widgets/master_portal_home_button.dart';
import 'window_error_management_page.dart';
import 'window_history_page.dart';

class NewWindowPage extends StatefulWidget {
  final Window? window;
  final String? initialAlias;
  final int inspectionId;
  final bool isManagerMode;
  final bool isReadOnly;

  const NewWindowPage({
    super.key,
    this.window,
    this.initialAlias,
    required this.inspectionId,
    this.isManagerMode = false,
    this.isReadOnly = false,
  });

  @override
  State<NewWindowPage> createState() => _NewWindowPageState();
}

class _NewWindowPageState extends State<NewWindowPage> {
  final _formKey = GlobalKey<FormState>();

  // Controllers for inspection metadata
  late TextEditingController customerNameController;
  late TextEditingController customerAddressController;
  late TextEditingController contactPersonController;
  late TextEditingController jobNumberController;
  late TextEditingController projectNumberController;
  late TextEditingController inspectorNameController;
  DateTime inspectionDate = DateTime.now();

  // Controllers for window properties
  late TextEditingController _windowNumberCtrl;
  late TextEditingController _provisionalAliasCtrl;
  late TextEditingController _barcodeCtrl;
  late TextEditingController _notesCtrl;
  bool _isBarcodeManuallyEdited = false;

  // Photo attachments for this window
  List<String> _windowPhotos = [];

  String _floor = '?';
  String _roomNumber = '?';
  String _roomDesignation = '?';
  String _windowType = '?';
  String _material = '?';
  String _wingDimensions = '?';
  String _fittings = '?';

  bool _windowFunctionOK = true;
  // Raffstore state: 0 = Nicht vorhanden, 1 = In Ordnung, 2 = Defekt
  int _raffstoreState = 0;

  int? _activeWindowId;
  int _openDefectCount = 0;
  bool _isLoading = true;
  bool _isDbLocked = false;
  bool _hasMutatedDb = false;
  String _projectNumber = '';

  bool get _isFormReadOnly => widget.isReadOnly || _isDbLocked;

  bool get _canSave {
    if (_isFormReadOnly) return false;
    if (_windowFunctionOK && _openDefectCount > 0) return false;
    if (!_windowFunctionOK && _openDefectCount == 0) return false;
    return true;
  }

  @override
  void initState() {
    super.initState();
    final w = widget.window;
    _activeWindowId = w?.id;

    customerNameController = TextEditingController();
    customerAddressController = TextEditingController();
    contactPersonController = TextEditingController();
    jobNumberController = TextEditingController();
    projectNumberController = TextEditingController();
    inspectorNameController = TextEditingController();

    final initAlias = widget.initialAlias?.trim() ?? '';
    _windowNumberCtrl = TextEditingController(
        text: w?.windowNumber ?? (initAlias.isNotEmpty ? initAlias : ''));
    _barcodeCtrl = TextEditingController(
        text: w?.windowAlias ?? (initAlias.isNotEmpty ? initAlias : ''));
    _provisionalAliasCtrl = TextEditingController(
        text: w?.provisionalAlias ??
            w?.windowAlias ??
            (initAlias.isNotEmpty ? initAlias : ''));
    _notesCtrl = TextEditingController(text: w?.notes ?? '');

    if ((w?.windowAlias != null && w!.windowAlias!.isNotEmpty) ||
        initAlias.isNotEmpty) {
      _isBarcodeManuallyEdited = true;
    }

    _floor = (w?.floor != null && w!.floor.isNotEmpty) ? w.floor : '?';
    _roomNumber = (w?.roomNumber != null && w!.roomNumber.isNotEmpty)
        ? w.roomNumber
        : '?';
    _roomDesignation =
        (w?.roomDesignation != null && w!.roomDesignation.isNotEmpty)
            ? w.roomDesignation
            : '?';
    _windowType = (w?.windowType != null && w!.windowType.isNotEmpty)
        ? w.windowType
        : '?';
    _material =
        (w?.material != null && w!.material.isNotEmpty) ? w.material : '?';
    _wingDimensions =
        (w?.wingDimensions != null && w!.wingDimensions.isNotEmpty)
            ? w.wingDimensions
            : '?';
    _fittings =
        (w?.fittings != null && w!.fittings.isNotEmpty) ? w.fittings : '?';

    _windowFunctionOK = w?.windowFunctionOK ?? true;

    if (w?.hasRaffstore == true && w?.raffstoreOK != null) {
      _raffstoreState = (w?.raffstoreOK == false) ? 2 : 1;
    } else {
      _raffstoreState = 0;
    }

    if (w == null) {
      projectNumberController.addListener(_onAutoAliasUpdate);
      _windowNumberCtrl.addListener(_onAutoAliasUpdate);
    }

    _loadInitialData();
  }

  void _onAutoAliasUpdate() {
    if (_activeWindowId == null) {
      final autoAlias = Window.generateAlias(
        projectNumber: projectNumberController.text.trim().isNotEmpty
            ? projectNumberController.text.trim()
            : _projectNumber,
        windowNumber: _windowNumberCtrl.text.trim(),
      );
      _provisionalAliasCtrl.text = autoAlias;
      if (!_isBarcodeManuallyEdited) {
        _barcodeCtrl.text = autoAlias;
      }
    }
  }

  @override
  void dispose() {
    customerNameController.dispose();
    customerAddressController.dispose();
    contactPersonController.dispose();
    jobNumberController.dispose();
    projectNumberController.dispose();
    inspectorNameController.dispose();
    _windowNumberCtrl.dispose();
    _provisionalAliasCtrl.dispose();
    _barcodeCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    await WindowOptionsService.ensureLoaded();

    try {
      // Fetch inspection metadata to get projectNumber and inspection metadata
      Map<String, dynamic>? insp;
      if (widget.isManagerMode) {
        insp = await DatabaseService.getInspectionById(widget.inspectionId);
      } else {
        insp =
            await LocalDatabaseService.getInspectionById(widget.inspectionId);
      }
      if (insp != null) {
        _projectNumber = insp['projectNumber']?.toString() ??
            insp['jobNumber']?.toString() ??
            '';
        customerNameController.text = insp['clientName']?.toString() ?? '';
        customerAddressController.text =
            insp['objectAddress']?.toString() ?? '';
        contactPersonController.text = insp['contactPerson']?.toString() ?? '';
        jobNumberController.text = insp['jobNumber']?.toString() ?? '';
        projectNumberController.text = insp['projectNumber']?.toString() ?? '';
        inspectorNameController.text = insp['inspectorName']?.toString() ?? '';
        if (insp['date'] != null && insp['date'].toString().isNotEmpty) {
          final parsedDate =
              DateFormatHelper.tryParseFlexible(insp['date'].toString());
          if (parsedDate != null) {
            inspectionDate = parsedDate;
          }
        }
        _isDbLocked = !InspectionYearUtils.isEditable(
          isManagerMode: widget.isManagerMode,
          dateValue: insp['date'],
          isLocked: insp['isLocked'],
        );
      }

      // Load window photo attachments
      if (_activeWindowId != null) {
        final junctions = widget.isManagerMode
            ? await DatabaseService.getInspectionWindowsByInspectionId(
                widget.inspectionId)
            : await LocalDatabaseService.getInspectionWindowsByInspectionId(
                widget.inspectionId);
        final junction = junctions
            .where((j) => j['windowId'] == _activeWindowId)
            .firstOrNull;
        if (junction != null) {
          final atts = junction['attachments'] as String?;
          if (atts != null && atts.isNotEmpty) {
            _windowPhotos =
                atts.split(',').where((s) => s.trim().isNotEmpty).toList();
          }
        }
      }

      await _refreshDefectCount();
    } catch (_) {}

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _takeWindowPhoto() async {
    if (_isFormReadOnly) return;
    final alias = _barcodeCtrl.text.trim().isNotEmpty
        ? _barcodeCtrl.text.trim()
        : (_provisionalAliasCtrl.text.trim().isNotEmpty
            ? _provisionalAliasCtrl.text.trim()
            : Window.generateAlias(
                projectNumber: projectNumberController.text.trim().isNotEmpty
                    ? projectNumberController.text.trim()
                    : _projectNumber,
                windowNumber: _windowNumberCtrl.text.trim(),
              ));
    final jobNum = jobNumberController.text.trim().isNotEmpty
        ? jobNumberController.text.trim()
        : 'Auftrag';

    final result = await PropertyPhotoHelper.capturePropertyPhoto(
      context: context,
      doorAlias: alias,
      propertyName: 'Fenster',
      indexNumber: _windowPhotos.length + 1,
      jobNumber: jobNum,
    );

    if (result != null) {
      final timeStr = DateFormat('yyyyMMdd_HHmmss').format(result.timestamp);
      final photoEntry = '$timeStr#${result.base64Data}';

      if (mounted) {
        setState(() {
          _windowPhotos.add(photoEntry);
        });
      }

      if (_activeWindowId != null) {
        final atts = _windowPhotos.join(',');
        if (widget.isManagerMode) {
          await DatabaseService.updateInspectionWindowAttachments(
            inspectionId: widget.inspectionId,
            windowId: _activeWindowId!,
            attachments: atts,
          );
        } else {
          await LocalDatabaseService.updateInspectionWindowAttachments(
            inspectionId: widget.inspectionId,
            windowId: _activeWindowId!,
            attachments: atts,
          );
        }
        _hasMutatedDb = true;
      }
    }
  }

  Future<void> _deleteWindowPhoto(int index) async {
    if (_isFormReadOnly) return;
    if (index < 0 || index >= _windowPhotos.length) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Foto löschen?'),
        content: const Text('Möchten Sie dieses Fensterfoto wirklich löschen?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (mounted) {
        setState(() {
          _windowPhotos.removeAt(index);
        });
      }
      if (_activeWindowId != null) {
        final atts = _windowPhotos.join(',');
        if (widget.isManagerMode) {
          await DatabaseService.updateInspectionWindowAttachments(
            inspectionId: widget.inspectionId,
            windowId: _activeWindowId!,
            attachments: atts,
          );
        } else {
          await LocalDatabaseService.updateInspectionWindowAttachments(
            inspectionId: widget.inspectionId,
            windowId: _activeWindowId!,
            attachments: atts,
          );
        }
        _hasMutatedDb = true;
      }
    }
  }

  void _showWindowPhotosDialog() {
    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Fensterfotos (${_windowPhotos.length})'),
                if (!_isFormReadOnly)
                  IconButton(
                    icon: const Icon(Icons.add_a_photo, color: Colors.blue),
                    tooltip: 'Neues Foto aufnehmen',
                    onPressed: () async {
                      await _takeWindowPhoto();
                      setDialogState(() {});
                    },
                  ),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 380,
              child: _windowPhotos.isEmpty
                  ? const Center(child: Text('Keine Fotos vorhanden'))
                  : GridView.builder(
                      itemCount: _windowPhotos.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      itemBuilder: (ctx, idx) {
                        final photoEntry = _windowPhotos[idx];
                        String rawData = photoEntry;
                        if (photoEntry.contains('#')) {
                          rawData = photoEntry.split('#').sublist(1).join('#');
                        }
                        Uint8List? bytes;
                        try {
                          bytes = base64Decode(rawData);
                        } catch (_) {}

                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                onTap: () {
                                  final allBase64 = _windowPhotos.map((p) {
                                    return p.contains('#')
                                        ? p.split('#').sublist(1).join('#')
                                        : p;
                                  }).toList();
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          FullScreenPhotoGalleryViewer(
                                        photos: allBase64,
                                        initialIndex: idx,
                                      ),
                                    ),
                                  );
                                },
                                child: bytes != null
                                    ? Image.memory(bytes, fit: BoxFit.cover)
                                    : Container(
                                        color: Colors.grey.shade200,
                                        child: const Icon(Icons.broken_image),
                                      ),
                              ),
                            ),
                            if (!_isFormReadOnly)
                              Positioned(
                                top: 4,
                                right: 4,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: IconButton(
                                    icon: const Icon(Icons.delete,
                                        color: Colors.white, size: 16),
                                    padding: const EdgeInsets.all(4),
                                    constraints: const BoxConstraints(),
                                    onPressed: () async {
                                      await _deleteWindowPhoto(idx);
                                      setDialogState(() {});
                                      if (_windowPhotos.isEmpty && mounted) {
                                        Navigator.pop(dialogCtx);
                                      }
                                    },
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Schließen'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _refreshDefectCount() async {
    if (_activeWindowId == null) return;
    try {
      int openCount = 0;
      if (widget.isManagerMode) {
        final junctions =
            await DatabaseService.getInspectionWindowsByInspectionId(
                widget.inspectionId);
        final junction = junctions
            .where((j) => j['windowId'] == _activeWindowId)
            .firstOrNull;
        if (junction != null) {
          final errs = await DatabaseService.getInspectionWindowErrors(
              junction['id'] as int);
          final catalog =
              await DatabaseService.getAllErrorCatalog(assetType: 'window');
          final catalogByCode = {for (final c in catalog) c.code: c};
          openCount = errs
              .where((e) =>
                  !e.isResolved && !e.isNotice(catalogByCode[e.errorCode]))
              .length;
        }
      } else {
        final junctions =
            await LocalDatabaseService.getInspectionWindowsByInspectionId(
                widget.inspectionId);
        final junction = junctions
            .where((j) => j['windowId'] == _activeWindowId)
            .firstOrNull;
        if (junction != null) {
          final errs = await LocalDatabaseService.getInspectionWindowErrors(
              junction['id'] as int);
          final catalog = await LocalDatabaseService.getAllErrorCatalog(
              assetType: 'window');
          final catalogByCode = {for (final c in catalog) c.code: c};
          openCount = errs
              .where((e) =>
                  !e.isResolved && !e.isNotice(catalogByCode[e.errorCode]))
              .length;
        }
      }

      if (mounted) {
        setState(() {
          _openDefectCount = openCount;
          if (_openDefectCount > 0) {
            _windowFunctionOK = false;
          }
        });
      }
    } catch (_) {}
  }

  void _onWindowNumberChanged(String val) {
    _onAutoAliasUpdate();
  }

  Future<bool> _validateBarcodeUniqueness([String? customBarcode]) async {
    final barcodeToTest = (customBarcode ?? _barcodeCtrl.text).trim();
    if (barcodeToTest.isEmpty) return true;

    final existingWindow = widget.isManagerMode
        ? await DatabaseService.findWindowByBarcode(
            barcodeToTest,
            excludeWindowId: _activeWindowId,
          )
        : await LocalDatabaseService.findWindowByBarcode(
            barcodeToTest,
            excludeWindowId: _activeWindowId,
          );

    if (existingWindow != null) {
      if (mounted) {
        final winDesc = existingWindow.windowNumber.isNotEmpty
            ? existingWindow.windowNumber
            : (existingWindow.windowAlias ?? 'ID ${existingWindow.id}');
        final locationInfo = [
          if (existingWindow.floor.isNotEmpty) existingWindow.floor,
          if (existingWindow.roomDesignation.isNotEmpty)
            existingWindow.roomDesignation,
        ].join(', ');
        final locationText = locationInfo.isNotEmpty ? ' ($locationInfo)' : '';

        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
                SizedBox(width: 8),
                Text('Barcode bereits vergeben'),
              ],
            ),
            content: Text(
              'Der Barcode "$barcodeToTest" wird bereits für Fenster "$winDesc"$locationText verwendet.\n\n'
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
    final scanned = await BarcodeScannerDialog.show(context,
        title: 'Fenster-Barcode scannen');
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

  Future<bool> _saveWindowData({bool isDraftForErrors = false}) async {
    if (_isFormReadOnly) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Gesperrte bzw. schreibgeschützte Inspektionen können nicht bearbeitet oder gespeichert werden.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return false;
    }

    if (!isDraftForErrors) {
      if (!_canSave) {
        if (_windowFunctionOK && _openDefectCount > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Funktion steht auf "Ja", aber es sind noch $_openDefectCount offene Mängel vorhanden. Bitte offene Mängel als "Gelöst" markieren oder Funktion auf "Nein" setzen.'),
              backgroundColor: Colors.red,
            ),
          );
        } else if (!_windowFunctionOK && _openDefectCount == 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Wenn Bewertung auf "Nein" steht, muss mindestens ein offener Mangel über "Fehler verwalten" erfasst werden.'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return false;
      }
    }

    if (!_formKey.currentState!.validate()) return false;

    if (!await _validateBarcodeUniqueness()) {
      return false;
    }

    final winNum = _windowNumberCtrl.text.trim();
    final effectiveProj = projectNumberController.text.trim().isNotEmpty
        ? projectNumberController.text.trim()
        : _projectNumber;

    String prov = _provisionalAliasCtrl.text.trim();
    String barcode = _barcodeCtrl.text.trim();
    if (prov.isEmpty && barcode.isNotEmpty) {
      prov = barcode;
    } else if (prov.isEmpty) {
      prov = Window.generateAlias(
        projectNumber: effectiveProj,
        windowNumber: winNum,
      );
    }
    if (barcode.isEmpty) {
      barcode = prov;
    }

    final bool hasRaffstore = _raffstoreState > 0;
    final bool? raffstoreOK =
        _raffstoreState == 0 ? null : (_raffstoreState == 1);

    final windowData = Window(
      id: _activeWindowId,
      windowNumber: winNum,
      floor: _floor == '?' ? '' : _floor,
      roomNumber: _roomNumber == '?' ? '' : _roomNumber,
      roomDesignation: _roomDesignation == '?' ? '' : _roomDesignation,
      windowType: _windowType == '?' ? '' : _windowType,
      material: _material == '?' ? '' : _material,
      wingDimensions: _wingDimensions == '?' ? '' : _wingDimensions,
      fittings: _fittings == '?' ? '' : _fittings,
      windowFunctionOK: _windowFunctionOK,
      hasRaffstore: hasRaffstore,
      raffstoreOK: raffstoreOK,
      notes: _notesCtrl.text.trim(),
      windowAlias: barcode,
      provisionalAlias: prov,
    );

    // Save dropdown options dynamically if new values were added
    if (_floor != '?' && _floor.isNotEmpty) {
      WindowOptionsService.addOption('floor', _floor);
    }
    if (_roomNumber != '?' && _roomNumber.isNotEmpty) {
      WindowOptionsService.addOption('roomNumber', _roomNumber);
    }
    if (_roomDesignation != '?' && _roomDesignation.isNotEmpty) {
      WindowOptionsService.addOption('roomDesignation', _roomDesignation);
    }
    if (_windowType != '?' && _windowType.isNotEmpty) {
      WindowOptionsService.addOption('windowType', _windowType);
    }
    if (_material != '?' && _material.isNotEmpty) {
      WindowOptionsService.addOption('material', _material);
    }
    if (_wingDimensions != '?' && _wingDimensions.isNotEmpty) {
      WindowOptionsService.addOption('wingDimensions', _wingDimensions);
    }
    if (_fittings != '?' && _fittings.isNotEmpty) {
      WindowOptionsService.addOption('fittings', _fittings);
    }
    await WindowOptionsService.save();

    final String? photoAttachments =
        _windowPhotos.isNotEmpty ? _windowPhotos.join(',') : null;

    final Map<String, dynamic> inspectionData = {
      'inspectionId': widget.inspectionId,
      'clientName': customerNameController.text.trim(),
      'objectAddress': customerAddressController.text.trim(),
      'contactPerson': contactPersonController.text.trim(),
      'jobNumber': jobNumberController.text.trim(),
      'projectNumber': projectNumberController.text.trim(),
      'inspectorName': inspectorNameController.text.trim(),
      'date': inspectionDate.toIso8601String().substring(0, 10),
    };

    final String initialStatus = isDraftForErrors
        ? 'Pending'
        : (_windowFunctionOK ? 'In Ordnung' : 'Mängel');

    if (widget.isManagerMode) {
      await DatabaseService.updateInspection(inspectionData);
      if (_activeWindowId == null) {
        final newId = await DatabaseService.insertWindow(windowData);
        _activeWindowId = newId;
        await DatabaseService.insertInspectionWindow({
          'inspectionId': widget.inspectionId,
          'windowId': newId,
          'status': initialStatus,
          'notes': windowData.notes,
          'attachments': photoAttachments,
        });
      } else {
        await DatabaseService.updateWindow(windowData);
        await DatabaseService.updateInspectionWindowStatus(
          inspectionId: widget.inspectionId,
          windowId: _activeWindowId!,
          status: _windowFunctionOK ? 'In Ordnung' : 'Mängel',
          notes: windowData.notes,
          attachments: photoAttachments,
        );
      }
    } else {
      // Inspection metadata is read-only for inspectors (preserves German dates & lock flags).
      if (_activeWindowId == null) {
        final newId = await LocalDatabaseService.insertWindow(windowData);
        _activeWindowId = newId;
        await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': widget.inspectionId,
          'windowId': newId,
          'status': initialStatus,
          'notes': windowData.notes,
          'attachments': photoAttachments,
        });
      } else {
        await LocalDatabaseService.updateWindow(windowData);
        await LocalDatabaseService.updateInspectionWindowStatus(
          inspectionId: widget.inspectionId,
          windowId: _activeWindowId!,
          status: _windowFunctionOK ? 'In Ordnung' : 'Mängel',
          notes: windowData.notes,
          attachments: photoAttachments,
        );
      }
    }

    _hasMutatedDb = true;
    return true;
  }

  Future<void> _onManageDefectsPressed() async {
    // If window is not saved yet, persist draft first so errors can be attached
    if (_activeWindowId == null) {
      if (_isFormReadOnly) return;
      if (!_formKey.currentState!.validate()) return;
      final saved = await _saveWindowData(isDraftForErrors: true);
      if (!saved || _activeWindowId == null || !mounted) return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WindowErrorManagementPage(
          windowId: _activeWindowId!,
          windowNumber: _windowNumberCtrl.text.trim(),
          inspectionId: widget.inspectionId,
          isManagerMode: widget.isManagerMode,
          isReadOnly: _isFormReadOnly,
        ),
      ),
    );

    _hasMutatedDb = true;
    await _refreshDefectCount();
  }

  Future<void> _onSaveAndClose() async {
    final success = await _saveWindowData();
    if (success && mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _onSaveAndNext() async {
    final success = await _saveWindowData();
    if (success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Fenster ${_windowNumberCtrl.text} gespeichert.'),
            duration: const Duration(seconds: 1)),
      );
      setState(() {
        _activeWindowId = null;
        _isBarcodeManuallyEdited = false;
        _windowNumberCtrl.clear();
        _provisionalAliasCtrl.clear();
        _barcodeCtrl.clear();
        _notesCtrl.clear();
        _windowPhotos = [];
        _windowFunctionOK = true;
        _raffstoreState = 0;
        _openDefectCount = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final isNew = _activeWindowId == null;
    final title =
        isNew ? 'Neues Fenster erfassen' : 'Fenster ${_windowNumberCtrl.text}';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          Navigator.pop(context, _hasMutatedDb);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            if (widget.window?.id != null || widget.window?.windowAlias != null)
              IconButton(
                icon: const Icon(Icons.history_edu),
                tooltip: 'Fenster-Akte & Historie',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => WindowHistoryPage(
                        windowId: widget.window?.id,
                        windowAlias: widget.window?.windowAlias,
                        isManagerMode: widget.isManagerMode,
                      ),
                    ),
                  );
                },
              ),
            MasterPortalHomeButton(isManagerMode: widget.isManagerMode),
          ],
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_isFormReadOnly)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    border: Border.all(color: Colors.orange.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_clock, color: Colors.orange.shade900),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Gesperrte Inspektion: Im Lesemodus. Änderungen können nicht gespeichert werden.',
                          style: TextStyle(
                              fontSize: 13,
                              color: Colors.orange.shade900,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              // Action buttons (Top)
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _canSave ? _onSaveAndClose : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            _canSave ? Colors.orange : Colors.grey.shade400,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Text(
                          _isFormReadOnly ? 'Schreibgeschützt' : 'Speichern'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: (_isFormReadOnly && _activeWindowId == null)
                          ? null
                          : _onManageDefectsPressed,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text('Fehler verwalten'),
                    ),
                  ),
                ],
              ),
              if (!_isFormReadOnly &&
                  !_windowFunctionOK &&
                  _openDefectCount == 0) ...[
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
                          'Bewertung ist "Nein": Bitte fügen Sie mindestens einen Fehler über "Fehler verwalten" hinzu, um speichern zu können.',
                          style: TextStyle(
                              fontSize: 12,
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),

              // ── 0. INSPEKTIONSDATEN ─────────────────────────────────────────
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.assignment, color: Colors.blue),
                          const SizedBox(width: 8),
                          Text('Inspektionsdaten',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const Divider(height: 20),
                      TextFormField(
                        controller: customerNameController,
                        enabled: widget.isManagerMode && !_isFormReadOnly,
                        decoration: InputDecoration(
                          labelText: 'Kundenname',
                          helperText: !widget.isManagerMode
                              ? 'Schreibgeschützt für Inspektor'
                              : null,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: customerAddressController,
                        enabled: widget.isManagerMode && !_isFormReadOnly,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: 'Kundenadresse / Objektadresse',
                          helperText: !widget.isManagerMode
                              ? 'Schreibgeschützt für Inspektor'
                              : null,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: contactPersonController,
                        enabled: widget.isManagerMode && !_isFormReadOnly,
                        decoration: InputDecoration(
                          labelText: 'Ansprechpartner',
                          helperText: !widget.isManagerMode
                              ? 'Schreibgeschützt für Inspektor'
                              : null,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: jobNumberController,
                              enabled: widget.isManagerMode && !_isFormReadOnly,
                              decoration: InputDecoration(
                                labelText: 'Auftragsnummer',
                                helperText: !widget.isManagerMode
                                    ? 'Schreibgeschützt'
                                    : null,
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: projectNumberController,
                              enabled: widget.isManagerMode && !_isFormReadOnly,
                              decoration: InputDecoration(
                                labelText: 'Projektnummer',
                                helperText: !widget.isManagerMode
                                    ? 'Schreibgeschützt'
                                    : null,
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: inspectorNameController,
                              enabled: widget.isManagerMode && !_isFormReadOnly,
                              decoration: InputDecoration(
                                labelText: 'Inspektor / Prüfer',
                                helperText: !widget.isManagerMode
                                    ? 'Schreibgeschützt'
                                    : null,
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: InkWell(
                              onTap: (widget.isManagerMode && !_isFormReadOnly)
                                  ? () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: inspectionDate,
                                        firstDate: DateTime(2000),
                                        lastDate: DateTime(2100),
                                      );
                                      if (picked != null) {
                                        setState(() => inspectionDate = picked);
                                      }
                                    }
                                  : null,
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  labelText: 'Inspektionsdatum',
                                  helperText: !widget.isManagerMode
                                      ? 'Schreibgeschützt'
                                      : null,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  suffixIcon: const Icon(Icons.calendar_today,
                                      size: 20),
                                ),
                                child: Text(
                                  DateFormat('dd.MM.yyyy')
                                      .format(inspectionDate),
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── 1. IDENTIFIKATION ───────────────────────────────────────────
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.qr_code, color: Colors.blue),
                              const SizedBox(width: 8),
                              Text('Identifikation & Ort',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold)),
                            ],
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                (_isFormReadOnly && _windowPhotos.isEmpty)
                                    ? null
                                    : () => _windowPhotos.isEmpty
                                        ? _takeWindowPhoto()
                                        : _showWindowPhotosDialog(),
                            icon: const Icon(Icons.camera_alt, size: 18),
                            label: Text(_windowPhotos.isNotEmpty
                                ? 'Fensterfoto (${_windowPhotos.length})'
                                : 'Fensterfoto aufnehmen'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      // Fenster Nr. (combined floor + window number)
                      TextFormField(
                        controller: _windowNumberCtrl,
                        enabled: !_isFormReadOnly,
                        decoration: const InputDecoration(
                          labelText: 'Fenster Nr. *',
                          hintText: 'z. B. 03-044',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Fenster-Nr. ist erforderlich';
                          }
                          return null;
                        },
                        onChanged: _onWindowNumberChanged,
                      ),
                      const SizedBox(height: 12),

                      // Alias (Generated/Provisional Alias — Manager editable, Inspector read-only)
                      TextFormField(
                        controller: _provisionalAliasCtrl,
                        enabled: widget.isManagerMode && !_isFormReadOnly,
                        decoration: InputDecoration(
                          labelText: 'Alias',
                          hintText: 'z. B. F-000000-03-044',
                          helperText: widget.isManagerMode
                              ? 'Automatisch erzeugter Alias (vom Manager bearbeitbar)'
                              : 'Automatisch erzeugter Alias (schreibgeschützt für Inspektor)',
                          prefixIcon: const Icon(Icons.pin, color: Colors.grey),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Barcode (Physical Barcode / QR — Editable at all times for Inspector & Manager)
                      TextFormField(
                        controller: _barcodeCtrl,
                        enabled: !_isFormReadOnly,
                        maxLength: 32,
                        onChanged: (val) {
                          if (val.trim().isEmpty) {
                            _isBarcodeManuallyEdited = false;
                            _onAutoAliasUpdate();
                          } else {
                            _isBarcodeManuallyEdited = true;
                          }
                        },
                        decoration: InputDecoration(
                          labelText: 'Barcode',
                          helperText:
                              'Physischer Barcode / QR-Code des Fensters (jederzeit bearbeitbar)',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.qr_code_scanner,
                                color: Colors.deepPurple),
                            tooltip: 'Barcode / QR-Code scannen',
                            onPressed: _isFormReadOnly ? null : _scanBarcode,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      EditableDropdownField(
                        label: 'Etage',
                        currentValue: _floor,
                        options: WindowOptionsService.getStringOptions('floor'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) => setState(() => _floor = val),
                      ),
                      const SizedBox(height: 8),
                      EditableDropdownField(
                        label: 'Raum Nr.',
                        currentValue: _roomNumber,
                        options:
                            WindowOptionsService.getStringOptions('roomNumber'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) => setState(() => _roomNumber = val),
                      ),
                      const SizedBox(height: 8),
                      EditableDropdownField(
                        label: 'Sonstiges / Raumbezeichnung',
                        currentValue: _roomDesignation,
                        options: WindowOptionsService.getStringOptions(
                            'roomDesignation'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) =>
                            setState(() => _roomDesignation = val),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── 2. TECHNISCHE EIGENSCHAFTEN ──────────────────────────────────
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.window, color: Colors.blue),
                          const SizedBox(width: 8),
                          Text('Technische Spezifikationen',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const Divider(height: 20),
                      EditableDropdownField(
                        label: 'Fenstertyp (z. B. DKR, DKL, Fest)',
                        currentValue: _windowType,
                        options:
                            WindowOptionsService.getStringOptions('windowType'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) => setState(() => _windowType = val),
                      ),
                      const SizedBox(height: 8),
                      EditableDropdownField(
                        label: 'Material (z. B. Alu, Kunststoff, Holz)',
                        currentValue: _material,
                        options:
                            WindowOptionsService.getStringOptions('material'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) => setState(() => _material = val),
                      ),
                      const SizedBox(height: 8),
                      EditableDropdownField(
                        label: 'Flügelabmaße (Breite x Höhe x Flügeltiefe)',
                        currentValue: _wingDimensions,
                        options: WindowOptionsService.getStringOptions(
                            'wingDimensions'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) =>
                            setState(() => _wingDimensions = val),
                      ),
                      const SizedBox(height: 8),
                      EditableDropdownField(
                        label: 'Beschläge (Hersteller / Art.Nr.)',
                        currentValue: _fittings,
                        options:
                            WindowOptionsService.getStringOptions('fittings'),
                        enabled: !_isFormReadOnly,
                        onChanged: (val) => setState(() => _fittings = val),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── 3. FUNKTION & RAFFSTORE ──────────────────────────────────────
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.checklist, color: Colors.blue),
                          const SizedBox(width: 8),
                          Text('Zustand & Raffstore',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const Divider(height: 20),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Fenster in Ordnung',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(_windowFunctionOK
                            ? 'Voll funktionsfähig'
                            : 'Mängel vorhanden'),
                        value: _windowFunctionOK,
                        activeThumbColor: Colors.green,
                        inactiveThumbColor: Colors.red,
                        onChanged: _isFormReadOnly
                            ? null
                            : (val) {
                                if (val && _openDefectCount > 0) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Es sind noch $_openDefectCount offene Mängel vorhanden. Bitte offene Mängel als "Gelöst" markieren oder Bewertung auf "Nein" belassen.'),
                                      backgroundColor: Colors.red,
                                    ),
                                  );
                                  return;
                                }
                                setState(() => _windowFunctionOK = val);
                              },
                      ),
                      const SizedBox(height: 12),
                      const Text('Raffstore (Außenjalousie):',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('Nicht vorh.')),
                          ButtonSegment(value: 1, label: Text('In Ordnung')),
                          ButtonSegment(value: 2, label: Text('Defekt')),
                        ],
                        selected: {_raffstoreState},
                        onSelectionChanged: _isFormReadOnly
                            ? null
                            : (newSet) {
                                setState(() => _raffstoreState = newSet.first);
                              },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── 4. ANMERKUNGEN ──────────────────────────────────────────────
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.notes, color: Colors.blue),
                          const SizedBox(width: 8),
                          Text('Anmerkungen & Notizen',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const Divider(height: 20),
                      TextFormField(
                        controller: _notesCtrl,
                        maxLines: 3,
                        enabled: !_isFormReadOnly,
                        readOnly: _isFormReadOnly,
                        decoration: const InputDecoration(
                          hintText: 'Freie Notizen zum Fenster oder Zustand...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Validation Warning Hints (as in door inspection)
              if (!_isFormReadOnly &&
                  _windowFunctionOK &&
                  _openDefectCount > 0) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 16, top: 4),
                  child: Text(
                    'Hinweis: Das Fenster ist als ordnungsgemäß (Ja) markiert, hat aber noch $_openDefectCount offene Mängel. Bitte Mängel auf "Gelöst" setzen oder Bewertung auf "Nein" ändern, um speichern zu können.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.red.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ] else if (!_isFormReadOnly &&
                  !_windowFunctionOK &&
                  _openDefectCount == 0) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 16, top: 4),
                  child: Text(
                    'Hinweis: Da das Fenster nicht als ordnungsgemäß bewertet ist, muss mindestens ein offener Mangel über "Fehler verwalten" hinzugefügt werden, um zu speichern.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.red.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),

              if (!_isFormReadOnly) ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.add_task),
                  label: const Text('Speichern & Nächstes Fenster'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _canSave ? _onSaveAndNext : null,
                ),
              ],
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}
