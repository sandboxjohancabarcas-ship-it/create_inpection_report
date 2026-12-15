import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode, kReleaseMode, ValueNotifier;
import 'package:path_provider/path_provider.dart';

/// Service responsible for managing, persisting, and providing Craftnote API credentials.
///
/// Security & Environment Policy (P0-1):
/// - API Key and Client ID are injected at build time via
///   `--dart-define-from-file=craftnote_secrets.json` (gitignored, never committed
///   to Git and never displayed in the UI).
/// - In Release builds (`kReleaseMode == true`), Craftnote defaults to Live Production
///   mode (`defaultTestMode == false`).
/// - In Debug / Profile / Test runs (`kReleaseMode == false`), Craftnote defaults to
///   Sandbox Test Mode (`defaultTestMode == true`) to protect live production data.
class CraftnoteCredentialsService {
  static const String defaultApiKey = String.fromEnvironment(
    'CRAFTNOTE_API_KEY',
    defaultValue: '',
  );
  static const String defaultClientId = String.fromEnvironment(
    'CRAFTNOTE_CLIENT_ID',
    defaultValue: '',
  );
  static const String defaultPlaceholderApiKey = 'CRAFTNOTE_API_KEY_PLACEHOLDER';
  static const String defaultPlaceholderClientId = 'CRAFTNOTE_CLIENT_ID_PLACEHOLDER';
  static const String defaultLiveBaseUrl =
      'https://europe-west1-craftnote-live.cloudfunctions.net/api/v1';
  static const String defaultFolder = 'Wartungslisten';

  /// Sandbox test project definition in Craftnote
  static const String testProjectId = '0bcce8b1-bb9b-4d67-b41e-f700d3a57bfd';
  static const String testProjectOrderNumber = '26-00251-AN';
  static const String testProjectName = '202121 Industrie GmbH Unit 2 - Unbekannt';

  /// Build-mode-aware default:
  /// - Release build (`kReleaseMode == true`) -> `false` (Live Production)
  /// - Debug / Profile / Test (`kReleaseMode == false`) -> `true` (Sandbox Test Mode)
  static bool get defaultTestMode => !kReleaseMode;

  static String _apiKey = defaultApiKey;
  static String _clientId = defaultClientId;
  static String _baseUrl = defaultLiveBaseUrl;
  static String _folder = defaultFolder;
  static bool _mockMode = false;
  static bool _isTestMode = defaultTestMode;
  static bool _isLoaded = false;

  /// Reactive notifier kept in sync whenever [isTestMode] changes so all mounted
  /// UI controls (e.g. [CraftnoteTestModeSwitch], [MasterDoorsPage]) stay aligned.
  static final ValueNotifier<bool> testModeNotifier =
      ValueNotifier<bool>(defaultTestMode);

  static String get apiKey => _apiKey;
  static String get clientId => _clientId;
  static String get baseUrl => _baseUrl;
  static String get folder => _folder;
  static bool get isMockMode => _mockMode;
  static bool get isTestMode => _isTestMode;
  static bool get isLoaded => _isLoaded;

  /// Returns true only if real credentials have been provided (not placeholder and not blank).
  static bool get isConfigured =>
      _apiKey.isNotEmpty &&
      _apiKey != defaultPlaceholderApiKey &&
      !_apiKey.startsWith('PLACEHOLDER') &&
      !_apiKey.startsWith('REPLACE_WITH_');

  /// In-memory override for unit tests
  static void setMockMode(bool enabled) {
    _mockMode = enabled;
  }

  /// Toggle between Test Mode (Sandbox safety guard) and Production Mode
  static void setTestMode(bool enabled) {
    _isTestMode = enabled;
    testModeNotifier.value = enabled;
  }

  /// In-memory override for testing or session
  static void setCredentials({
    required String apiKey,
    required String clientId,
    String? baseUrl,
    String? folder,
    bool? mockMode,
    bool? isTestMode,
  }) {
    _apiKey = apiKey.trim();
    _clientId = clientId.trim();
    if (baseUrl != null && baseUrl.trim().isNotEmpty) _baseUrl = baseUrl.trim();
    if (folder != null && folder.trim().isNotEmpty) _folder = folder.trim();
    if (mockMode != null) _mockMode = mockMode;
    if (isTestMode != null) {
      _isTestMode = isTestMode;
      testModeNotifier.value = isTestMode;
    }
    _isLoaded = true;
  }

  /// Resolves the non-secret runtime preferences configuration file path.
  /// Debug and Release settings are stored under separate keys inside this file
  /// so debug Test/Mock flags never leak into Release runs (and vice versa).
  static Future<File> _getConfigFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final configDir = Directory('${dir.path}/WartungsTool');
      if (!configDir.existsSync()) {
        configDir.createSync(recursive: true);
      }
      return File('${configDir.path}/craftnote_config.json');
    } catch (_) {
      return File('craftnote_config.json');
    }
  }

  static String get _modeBucketKey => kDebugMode ? 'debug' : 'release';

  /// In non-release developer sessions (e.g., plain `flutter run` without
  /// `--dart-define-from-file`), loads local gitignored `craftnote_secrets.json`
  /// from the workspace root if compile-time keys are empty.
  static Future<void> _loadLocalDevSecretsFallbackIfNeeded() async {
    if (kReleaseMode || _apiKey.isNotEmpty) return;
    try {
      final devFile = File('craftnote_secrets.json');
      if (!await devFile.exists()) return;
      final map = jsonDecode(await devFile.readAsString()) as Map<String, dynamic>;
      final devKey = map['CRAFTNOTE_API_KEY']?.toString().trim() ?? '';
      final devClient = map['CRAFTNOTE_CLIENT_ID']?.toString().trim() ?? '';
      if (devKey.isNotEmpty && !devKey.startsWith('REPLACE_WITH_')) {
        _apiKey = devKey;
      }
      if (devClient.isNotEmpty && !devClient.startsWith('REPLACE_WITH_')) {
        _clientId = devClient;
      }
    } catch (_) {
      // Ignore in constrained/test environments
    }
  }

  /// Loads persisted settings from disk and initializes compile-time credentials.
  static Future<void> loadCredentials() async {
    _apiKey = defaultApiKey;
    _clientId = defaultClientId;
    _baseUrl = defaultLiveBaseUrl;
    _folder = defaultFolder;
    _mockMode = false;
    _isTestMode = defaultTestMode;

    await _loadLocalDevSecretsFallbackIfNeeded();

    try {
      final file = await _getConfigFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final map = jsonDecode(content) as Map<String, dynamic>;

        final loadedKey = map['apiKey']?.toString().trim();
        final loadedClient = map['clientId']?.toString().trim();
        if (_apiKey.isEmpty &&
            loadedKey != null &&
            loadedKey.isNotEmpty &&
            loadedKey != defaultPlaceholderApiKey &&
            !loadedKey.startsWith('REPLACE_WITH_')) {
          _apiKey = loadedKey;
        }
        if (_clientId.isEmpty &&
            loadedClient != null &&
            loadedClient.isNotEmpty &&
            loadedClient != defaultPlaceholderClientId &&
            !loadedClient.startsWith('REPLACE_WITH_')) {
          _clientId = loadedClient;
        }

        _baseUrl = map['baseUrl']?.toString().trim().isNotEmpty == true
            ? map['baseUrl'].toString().trim()
            : defaultLiveBaseUrl;
        _folder = map['folder']?.toString().trim().isNotEmpty == true
            ? map['folder'].toString().trim()
            : defaultFolder;
        final modeSection = map[_modeBucketKey];
        if (modeSection is Map<String, dynamic>) {
          _mockMode = kDebugMode && modeSection['mockMode'] == true;
          _isTestMode = modeSection['isTestMode'] as bool? ?? defaultTestMode;
        } else {
          // Legacy flat format fallback (never enable mockMode in Release)
          _mockMode = kDebugMode && map['mockMode'] == true;
          _isTestMode = map['isTestMode'] as bool? ?? defaultTestMode;
        }
      }
    } catch (_) {
      // Keep initialized defaults
    }
    testModeNotifier.value = _isTestMode;
    _isLoaded = true;
  }

  /// Persists non-secret runtime settings (and optional overrides) to disk.
  /// Compile-time protected API keys are NOT written to plaintext disk files.
  static Future<void> saveCredentials({
    String? apiKey,
    String? clientId,
    String? baseUrl,
    String? folder,
    bool? mockMode,
    bool? isTestMode,
  }) async {
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      _apiKey = apiKey.trim();
    }
    if (clientId != null && clientId.trim().isNotEmpty) {
      _clientId = clientId.trim();
    }
    if (baseUrl != null && baseUrl.trim().isNotEmpty) _baseUrl = baseUrl.trim();
    if (folder != null && folder.trim().isNotEmpty) _folder = folder.trim();
    if (mockMode != null) _mockMode = kDebugMode ? mockMode : false;
    if (isTestMode != null) {
      _isTestMode = isTestMode;
      testModeNotifier.value = isTestMode;
    }

    try {
      final file = await _getConfigFile();
      Map<String, dynamic> existing = {};
      if (file.existsSync()) {
        try {
          final decoded = jsonDecode(file.readAsStringSync());
          if (decoded is Map<String, dynamic>) existing = decoded;
        } catch (_) {}
      }
      final map = <String, dynamic>{
        ...existing,
        'baseUrl': _baseUrl,
        'folder': _folder,
        _modeBucketKey: {
          'mockMode': _mockMode,
          'isTestMode': _isTestMode,
        },
        'updatedAt': DateTime.now().toIso8601String(),
      };
      // Strip any legacy flat mode keys so debug/release stay strictly isolated
      map.remove('mockMode');
      map.remove('isTestMode');
      map.remove('apiKey');
      map.remove('clientId');
      file.writeAsStringSync(jsonEncode(map), flush: true);
    } catch (_) {
      // Log or ignore on constrained test filesystems
    }
  }

  /// Resets configuration back to build-mode defaults
  static Future<void> resetToDefaults() async {
    _apiKey = defaultApiKey;
    _clientId = defaultClientId;
    _baseUrl = defaultLiveBaseUrl;
    _folder = defaultFolder;
    _mockMode = false;
    _isTestMode = defaultTestMode;
    testModeNotifier.value = _isTestMode;
    _isLoaded = false;

    try {
      final file = await _getConfigFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
