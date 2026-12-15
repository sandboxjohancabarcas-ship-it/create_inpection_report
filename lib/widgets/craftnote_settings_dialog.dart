import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';

/// Modal dialog allowing users and managers to configure Craftnote sync mode,
/// base URL, target folder, and test connectivity.
///
/// Security Policy (P0-1): API Key and Client ID are injected securely at build time
/// and are never exposed or editable in the user interface.
class CraftnoteSettingsDialog extends StatefulWidget {
  const CraftnoteSettingsDialog({super.key});

  static Future<bool?> show(BuildContext context) async {
    return await showDialog<bool>(
      context: context,
      builder: (context) => const CraftnoteSettingsDialog(),
    );
  }

  @override
  State<CraftnoteSettingsDialog> createState() =>
      _CraftnoteSettingsDialogState();
}

class _CraftnoteSettingsDialogState extends State<CraftnoteSettingsDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _baseUrlController;
  late TextEditingController _folderController;

  bool _isMockMode = false;
  bool _isTestMode = CraftnoteCredentialsService.defaultTestMode;
  bool _isTesting = false;
  bool _isSaving = false;
  String? _testStatusMessage;
  bool _testSuccess = false;

  @override
  void initState() {
    super.initState();
    _baseUrlController =
        TextEditingController(text: CraftnoteCredentialsService.baseUrl);
    _folderController =
        TextEditingController(text: CraftnoteCredentialsService.folder);
    _isMockMode = CraftnoteCredentialsService.isMockMode;
    _isTestMode = CraftnoteCredentialsService.isTestMode;
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _folderController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testStatusMessage = null;
    });

    final tempService = CraftnoteApiService(
      baseUrl: _baseUrlController.text.trim(),
      mockMode: _isMockMode,
    );
    try {
      final member = await tempService.getMe();
      if (!mounted) return;
      setState(() {
        _testSuccess = true;
        _testStatusMessage =
            'Verbindung erfolgreich!\nAngemeldet als: ${member.displayName} (${member.email})';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testStatusMessage = 'Verbindungstest fehlgeschlagen:\n$e';
      });
    } finally {
      tempService.close();
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _saveSettings() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      await CraftnoteCredentialsService.saveCredentials(
        folder: _folderController.text.trim(),
        baseUrl: _baseUrlController.text.trim(),
        mockMode: _isMockMode,
        isTestMode: _isTestMode,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Craftnote-Einstellungen erfolgreich gespeichert.'),
            backgroundColor: Colors.green,
          ),
        );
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
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isConfigured = CraftnoteCredentialsService.isConfigured;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.cloud_sync, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('Craftnote API & Cloud-Einstellungen')),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Protected Credential Status Banner (never displays API Key or Client ID)
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isConfigured
                        ? Colors.green.shade50
                        : Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isConfigured
                          ? Colors.green.shade400
                          : Colors.amber.shade400,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        isConfigured
                            ? Icons.verified_user
                            : Icons.warning_amber_rounded,
                        color: isConfigured
                            ? Colors.green.shade800
                            : Colors.amber.shade800,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isConfigured
                              ? 'API-Zugangsdaten (API-Key & Client-ID): Sicher im Build hinterlegt und vor Einsicht geschützt.'
                              : 'API-Zugangsdaten sind in diesem Build nicht hinterlegt. Bitte mit lokaler craftnote_secrets.json kompilieren.',
                          style: TextStyle(
                            fontSize: 13,
                            color: isConfigured
                                ? Colors.green.shade900
                                : Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Mock Mode Switch (Debug builds only — never expose mock adapter in Release)
                if (kDebugMode) ...[
                  Card(
                    elevation: 0,
                    color:
                        _isMockMode ? Colors.blue.shade50 : Colors.grey.shade100,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: _isMockMode
                            ? Colors.blue.shade300
                            : Colors.grey.shade300,
                      ),
                    ),
                    child: SwitchListTile(
                      title: const Text('Mock-Adapter aktivieren (Offline-Demo)',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 14)),
                      subtitle: const Text(
                        'Simuliert Antworten der Craftnote API (Projekte, Dokumente & Uploads) ohne Netzwerkzugriff.',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: _isMockMode,
                      activeThumbColor: Colors.blue.shade700,
                      onChanged: (val) {
                        setState(() => _isMockMode = val);
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Base URL
                TextFormField(
                  controller: _baseUrlController,
                  decoration: const InputDecoration(
                    labelText: 'Craftnote API Base-URL',
                    hintText: 'https://api.craftnote.de/v1',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) {
                    final trimmed = val?.trim() ?? '';
                    if (trimmed.isEmpty) {
                      return 'Bitte geben Sie die API Base-URL ein.';
                    }
                    if (!trimmed.startsWith('https://')) {
                      return 'URL muss aus Sicherheitsgründen mit https:// beginnen.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),

                // Test Environment Mode Safety Switch
                Material(
                  color: _isTestMode ? Colors.blue.shade50 : Colors.red.shade50,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(
                        color: _isTestMode
                            ? Colors.blue.shade300
                            : Colors.red.shade300),
                  ),
                  child: SwitchListTile(
                    title: Text(
                      _isTestMode
                          ? 'Test-Modus (Sandbox-Schutz aktiv)'
                          : 'Produktiv-Modus (Live-Upload)',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: _isTestMode
                              ? Colors.blue.shade900
                              : Colors.red.shade900),
                    ),
                    subtitle: Text(
                      _isTestMode
                          ? 'Schreibzugriffe (POST) werden sicher auf das Sandbox-Testprojekt 26-00251-AN umgeleitet, um Produktivdaten zu schützen.'
                          : 'ACHTUNG: Dateien und Fotos werden direkt in die echten Produktivprojekte hochgeladen!',
                      style: TextStyle(
                          fontSize: 11,
                          color: _isTestMode
                              ? Colors.blue.shade800
                              : Colors.red.shade800),
                    ),
                    value: _isTestMode,
                    activeThumbColor: Colors.blue.shade700,
                    onChanged: (val) async {
                      if (!val && _isTestMode) {
                        final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text(
                                    'In den Produktiv-Modus wechseln?'),
                                content: const Text(
                                  'ACHTUNG: Im Produktiv-Modus werden Wartungslisten (.db) und Fotos direkt in echte Craftnote-Kundenprojekte hochgeladen.\n\n'
                                  'Möchten Sie den Test-Modus (Sandbox) wirklich deaktivieren?',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Abbrechen'),
                                  ),
                                  ElevatedButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.red.shade700,
                                      foregroundColor: Colors.white,
                                    ),
                                    child: const Text(
                                        'Produktiv-Modus aktivieren'),
                                  ),
                                ],
                              ),
                            ) ??
                            false;
                        if (!confirmed || !mounted) return;
                      }
                      setState(() => _isTestMode = val);
                    },
                  ),
                ),
                const SizedBox(height: 16),

                // Connection Test Feedback Banner
                if (_testStatusMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _testSuccess
                          ? Colors.green.shade50
                          : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _testSuccess
                            ? Colors.green.shade400
                            : Colors.red.shade400,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _testSuccess
                              ? Icons.check_circle
                              : Icons.error_outline,
                          color: _testSuccess
                              ? Colors.green.shade700
                              : Colors.red.shade700,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _testStatusMessage!,
                            style: TextStyle(
                              fontSize: 13,
                              color: _testSuccess
                                  ? Colors.green.shade900
                                  : Colors.red.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Test Connection Button
                OutlinedButton.icon(
                  onPressed: _isTesting ? null : _testConnection,
                  icon: _isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check),
                  label: Text(_isTesting
                      ? 'Verbindung wird geprüft...'
                      : 'Verbindung testen'),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Abbrechen'),
        ),
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _saveSettings,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.save),
          label: const Text('Speichern'),
        ),
      ],
    );
  }
}
