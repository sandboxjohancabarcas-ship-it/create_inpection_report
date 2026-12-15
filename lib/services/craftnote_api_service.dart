import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../models/craftnote_models.dart';
import 'craftnote_credentials_service.dart';

/// Exception thrown on Craftnote API communication or authentication errors.
class CraftnoteApiException implements Exception {
  final int statusCode;
  final String message;
  final String? responseBody;

  const CraftnoteApiException(this.message,
      {this.statusCode = 0, this.responseBody});

  @override
  String toString() {
    if (responseBody != null && responseBody!.trim().isNotEmpty) {
      return 'CraftnoteApiException: [$statusCode] $message (Server-Antwort: $responseBody)';
    }
    return 'CraftnoteApiException: [$statusCode] $message';
  }
}

/// Service implementing the Craftnote REST API client (v1 OpenAPI specification).
class CraftnoteApiService {
  final http.Client _client;
  final bool _ownsClient;
  final String? _explicitApiKey;
  final String? _explicitClientId;
  final String? _explicitBaseUrl;
  final bool? _explicitMockMode;

  CraftnoteApiService({
    http.Client? client,
    String? apiKey,
    String? clientId,
    String? baseUrl,
    bool? mockMode,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _explicitApiKey = apiKey,
        _explicitClientId = clientId,
        _explicitBaseUrl = baseUrl,
        _explicitMockMode = mockMode;

  bool get _isMockMode =>
      _explicitMockMode ?? CraftnoteCredentialsService.isMockMode;

  /// Releases the underlying HTTP client if owned by this instance.
  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  String get _apiKey => _explicitApiKey ?? CraftnoteCredentialsService.apiKey;
  String get _clientId =>
      _explicitClientId ?? CraftnoteCredentialsService.clientId;
  String get _baseUrl =>
      (_explicitBaseUrl ?? CraftnoteCredentialsService.baseUrl)
          .replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _headers => {
        'X-CN-API-KEY': _apiKey,
        if (_clientId.isNotEmpty) 'X-CN-CLIENT-ID': _clientId,
        'Accept': 'application/json',
      };

  static String _maskSecret(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 8) return '***';
    return '***${trimmed.substring(trimmed.length - 4)}';
  }

  /// Logs outgoing API request with masked API key and client ID (debug builds only)
  void _logRequest(String method, Uri uri,
      {Map<String, String>? headers, String? body}) {
    if (!kDebugMode) return;
    final effectiveHeaders = headers != null
        ? Map<String, String>.from(headers)
        : Map<String, String>.from(_headers);
    if (effectiveHeaders.containsKey('X-CN-API-KEY')) {
      effectiveHeaders['X-CN-API-KEY'] =
          _maskSecret(effectiveHeaders['X-CN-API-KEY']!);
    }
    if (effectiveHeaders.containsKey('X-CN-CLIENT-ID')) {
      effectiveHeaders['X-CN-CLIENT-ID'] =
          _maskSecret(effectiveHeaders['X-CN-CLIENT-ID']!);
    }
    print('[CraftnoteApi] >>> REQUEST: $method ${uri.toString()}');
    print('[CraftnoteApi]     Headers: $effectiveHeaders');
    if (body != null && body.isNotEmpty) {
      final preview = body.length > 250
          ? '${body.substring(0, 250)}... (${body.length} chars)'
          : body;
      print('[CraftnoteApi]     Payload: $preview');
    }
  }

  /// Logs incoming API response status and bounded body (debug builds only)
  void _logResponse(String method, Uri uri, int statusCode,
      {String? body, int? elapsedMs}) {
    if (!kDebugMode) return;
    final elapsedStr = elapsedMs != null ? ' in ${elapsedMs}ms' : '';
    final symbol = (statusCode >= 200 && statusCode < 300) ? '✅' : '❌';
    print(
        '[CraftnoteApi] <<< RESPONSE: $symbol [$statusCode] $method ${uri.toString()}$elapsedStr');
    if (body != null && body.isNotEmpty) {
      final preview = body.length > 250
          ? '${body.substring(0, 250)}... (${body.length} bytes)'
          : body;
      if (statusCode >= 200 && statusCode < 300) {
        print('[CraftnoteApi]     Response: $preview');
      } else {
        print('[CraftnoteApi]     Error Body: $preview');
      }
    }
  }

  /// Validates whether device currently has general Internet access to the configured host
  Future<bool> checkInternetConnection() async {
    try {
      final parsedHost = Uri.tryParse(_baseUrl)?.host.trim() ?? '';
      final lookupHost = parsedHost.isNotEmpty ? parsedHost : 'craftnote.de';
      final res = await InternetAddress.lookup(lookupHost)
          .timeout(const Duration(seconds: 4));
      return res.isNotEmpty && res[0].rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Verifies API Key authentication and returns the current user profile.
  /// Calls GET /company/members/me
  Future<CraftnoteMember> getMe() async {
    if (_isMockMode) {
      if (kDebugMode) print('[CraftnoteApi] (Mock) GET /company/members/me');
      return const CraftnoteMember(
        id: 'MOCK-USER-001',
        name: 'Max',
        lastname: 'Mustermann',
        email: 'max.mustermann@gottsberg.de',
        role: 'Admin',
      );
    }

    final uri = Uri.parse('$_baseUrl/company/members/me');
    _logRequest('GET', uri);
    final sw = Stopwatch()..start();

    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      sw.stop();
      _logResponse('GET', uri, response.statusCode,
          body: response.body, elapsedMs: sw.elapsedMilliseconds);

      if (response.statusCode == 200) {
        final body =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        return CraftnoteMember.fromJson(body);
      } else if (response.statusCode == 401) {
        throw CraftnoteApiException(
          'Ungültiger API-Key oder fehlende Berechtigung (401 Unauthorized).',
          statusCode: 401,
          responseBody: response.body,
        );
      } else {
        throw CraftnoteApiException(
          'Authentifizierungsprüfung fehlgeschlagen.',
          statusCode: response.statusCode,
          responseBody: response.body,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on GET $uri: $e');
      }
      rethrow;
    }
  }

  /// Queries all accessible Craftnote projects for a given page.
  /// Calls GET /projects
  /// If [status] is 'active', only active (non-archived) projects are returned.
  /// If [status] is 'archived', only archived projects are returned.
  Future<List<CraftnoteProject>> getProjects({
    int limit = 100,
    int offset = 0,
    String? search,
    String? status,
    String? startAfter,
  }) async {
    if (_isMockMode) {
      final mockProjects = [
        const CraftnoteProject(
          id: CraftnoteCredentialsService.testProjectId,
          name: CraftnoteCredentialsService.testProjectName,
          orderNumber: CraftnoteCredentialsService.testProjectOrderNumber,
          street: 'Industriestraße 1',
          zipcode: '12345',
          city: 'Musterstadt',
          clientName: 'Industrie GmbH',
          archived: false,
        ),
        const CraftnoteProject(
          id: 'CN-PROJ-MOCK-01',
          name: 'Universitätsklinikum Hamburg Haus 4',
          orderNumber: '26-15440-AB',
          street: 'Martinistraße 52',
          zipcode: '20246',
          city: 'Hamburg',
          clientName: 'UKE Facility Management',
          archived: false,
        ),
        const CraftnoteProject(
          id: 'CN-PROJ-MOCK-02',
          name: 'Polizeipräsidium Carl-Cohn-Straße',
          orderNumber: '25-13966-AB',
          street: 'Carl-Cohn-Straße 39',
          zipcode: '22297',
          city: 'Hamburg',
          clientName: 'Polizei Hamburg',
          archived: false,
        ),
        const CraftnoteProject(
          id: 'CN-PROJ-MOCK-03',
          name: 'Feuerwache Jenfelder Allee',
          orderNumber: '26-15464-AB',
          street: 'Jenfelder Allee 75',
          zipcode: '22043',
          city: 'Hamburg',
          clientName: 'Feuerwehr Hamburg',
          archived: false,
        ),
        const CraftnoteProject(
          id: 'CN-PROJ-MOCK-ARCHIVED-01',
          name: 'W Ellernreihe 135 (Archiviert)',
          orderNumber: '26-15613-AB',
          street: 'Ellernreihe 135',
          zipcode: '22179',
          city: 'Hamburg',
          clientName: 'Wohnungsbaugesellschaft Hamburg',
          archived: true,
        ),
        const CraftnoteProject(
          id: '10eebf30-d4e1-4937-9312-43a2ef840ef8',
          name: 'W Hammerbrookstraße 63 / 65, 20097 Hamburg',
          orderNumber: '26-14078-AB',
          street: 'Hammerbrookstraße 63 / 65',
          zipcode: '20097',
          city: 'Hamburg',
          clientName: 'Gottsberg Sonnentau',
          archived: true,
        ),
      ];

      List<CraftnoteProject> list = mockProjects;
      if (status == 'active') {
        list = list.where((p) => !p.archived).toList();
      } else if (status == 'archived' || status == 'archive') {
        list = list.where((p) => p.archived).toList();
      }

      if (search != null && search.trim().isNotEmpty) {
        final query = search.trim().toLowerCase();
        return list
            .where((p) =>
                p.name.toLowerCase().contains(query) ||
                p.orderNumber.toLowerCase().contains(query) ||
                p.city.toLowerCase().contains(query))
            .toList();
      }
      return list;
    }

    final queryParams = {
      'limit': '$limit',
      if (startAfter != null && startAfter.isNotEmpty) ...{
        'paginationMode': 'token',
        'startAfter': startAfter,
      } else ...{
        'offset': '$offset',
      },
      if (status != null && status.isNotEmpty) 'status': status,
    };

    final uri =
        Uri.parse('$_baseUrl/projects').replace(queryParameters: queryParams);
    _logRequest('GET', uri);
    final sw = Stopwatch()..start();

    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 60));
      sw.stop();
      _logResponse('GET', uri, response.statusCode,
          body: response.body, elapsedMs: sw.elapsedMilliseconds);

      if (response.statusCode == 200) {
        final dynamic decoded = jsonDecode(utf8.decode(response.bodyBytes));
        List<dynamic> list;
        if (decoded is List) {
          list = decoded;
        } else if (decoded is Map<String, dynamic>) {
          list = (decoded['projects'] ??
              decoded['data'] ??
              decoded['items'] ??
              []) as List<dynamic>;
        } else {
          list = [];
        }
        final projects = list
            .map((item) =>
                CraftnoteProject.fromJson(item as Map<String, dynamic>))
            .toList();

        if (search != null && search.trim().isNotEmpty) {
          final query = search.trim().toLowerCase();
          return projects
              .where((p) =>
                  p.name.toLowerCase().contains(query) ||
                  p.orderNumber.toLowerCase().contains(query) ||
                  p.city.toLowerCase().contains(query))
              .toList();
        }
        return projects;
      } else {
        throw CraftnoteApiException(
          'Fehler beim Laden der Craftnote-Projekte.',
          statusCode: response.statusCode,
          responseBody: response.body,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on GET $uri: $e');
      }
      rethrow;
    }
  }

  /// Searches for projects across pages in Craftnote by orderNumber, name, or UUID.
  /// Paginates through GET /projects until matches are found or maxPages reached.
  /// If [status] is 'active', only active projects are searched.
  /// If [status] is 'archived', only archived projects are searched.
  Future<List<CraftnoteProject>> findProjects({
    String? query,
    String? orderNumber,
    String? name,
    String? status,
    int maxPages = 25,
    int pageSize = 100,
  }) async {
    final cleanQuery = query?.trim() ?? '';
    final cleanOrder = orderNumber?.trim() ?? '';
    final cleanName = name?.trim() ?? '';

    final isArchiveStatus = status == 'archived' || status == 'archive';

    void sortExactFirst(List<CraftnoteProject> list) {
      final ordLow = cleanOrder.toLowerCase();
      final qLow = cleanQuery.toLowerCase();
      int rank(CraftnoteProject p) {
        final pOrd = p.orderNumber.trim().toLowerCase();
        final pId = p.id.trim().toLowerCase();
        if (ordLow.isNotEmpty && pOrd == ordLow) return 0;
        if (qLow.isNotEmpty && (pOrd == qLow || pId == qLow)) return 1;
        if (ordLow.isNotEmpty && pOrd.contains(ordLow)) return 2;
        return 3;
      }

      list.sort((a, b) => rank(a).compareTo(rank(b)));
    }

    // Direct UUID match check
    final uuidRegex = RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    if (uuidRegex.hasMatch(cleanQuery)) {
      try {
        final proj = await getProjectById(cleanQuery);
        if (status == 'active' && proj.archived) return [];
        if (isArchiveStatus && !proj.archived) return [];
        return [proj];
      } catch (_) {}
    }

    if (_isMockMode) {
      final all = await getProjects(status: status);
      final qLower = cleanQuery.toLowerCase();
      final ordLower = cleanOrder.toLowerCase();
      final nameLower = cleanName.toLowerCase();
      final mockMatches = all.where((p) {
        final matchOrd = ordLower.isNotEmpty &&
            p.orderNumber.toLowerCase().contains(ordLower);
        final matchName =
            nameLower.isNotEmpty && p.name.toLowerCase().contains(nameLower);
        final matchQuery = qLower.isNotEmpty &&
            (p.name.toLowerCase().contains(qLower) ||
                p.orderNumber.toLowerCase().contains(qLower) ||
                p.id.toLowerCase() == qLower);
        return matchOrd || matchName || matchQuery;
      }).toList();
      sortExactFirst(mockMatches);
      return mockMatches;
    }

    if (kDebugMode) {
      print(
          '[CraftnoteApi] 🔍 Searching projects in Craftnote: orderNumber="$cleanOrder", name="$cleanName", query="$cleanQuery", status="${status ?? 'all'}" (maxPages: $maxPages, pageSize: $pageSize)...');
    }

    final ordLower = cleanOrder.toLowerCase();
    final nameLower = cleanName.toLowerCase();
    final qLower = cleanQuery.toLowerCase();

    final List<CraftnoteProject> matches = [];
    int offset = 0;
    final limit = pageSize;

    for (int page = 0; page < maxPages; page++) {
      final pageProjects =
          await getProjects(limit: limit, offset: offset, status: status);
      if (pageProjects.isEmpty) break;

      for (final p in pageProjects) {
        if (status == 'active' && p.archived) continue;
        if (isArchiveStatus && !p.archived) continue;

        final pOrd = p.orderNumber.toLowerCase();
        final pName = p.name.toLowerCase();
        final pId = p.id.toLowerCase();

        final matchOrd =
            ordLower.isNotEmpty && (pOrd.contains(ordLower) || pId == ordLower);
        final matchName = nameLower.isNotEmpty && pName.contains(nameLower);
        final matchQuery = qLower.isNotEmpty &&
            (pName.contains(qLower) || pOrd.contains(qLower) || pId == qLower);

        if (matchOrd || matchName || matchQuery) {
          matches.add(p);
        }
      }

      // If we found an exact match for orderNumber, we can stop early
      if (ordLower.isNotEmpty &&
          matches.any((p) => p.orderNumber.toLowerCase() == ordLower)) {
        sortExactFirst(matches);
        if (kDebugMode) {
          print(
              '[CraftnoteApi] 🎯 Exact match for orderNumber "$cleanOrder" found at offset $offset: "${matches.first.name}" (ID: ${matches.first.id})');
        }
        break;
      }

      if (pageProjects.length < limit) break;
      offset += pageProjects.length;
    }

    sortExactFirst(matches);
    if (kDebugMode) {
      print(
          '[CraftnoteApi] 🔍 Project search finished. Found ${matches.length} matching project(s).');
    }
    return matches;
  }

  /// Searches for an active project by orderNumber/query first.
  /// If no active project is found, it automatically checks archived projects.
  /// If found in archives, returns a result with [isArchived: true] so the caller
  /// can only inform the user that the project is archived and cannot be processed.
  Future<CraftnoteProjectSearchResult> findProjectWithArchiveCheck({
    required String orderNumber,
    String? query,
    int maxPages = 25,
  }) async {
    final cleanOrder = orderNumber.trim();
    final cleanQuery = query?.trim() ?? cleanOrder;

    // 1. Search active projects ONLY
    final activeResults = await findProjects(
      orderNumber: cleanOrder,
      query: cleanQuery,
      status: 'active',
      maxPages: maxPages,
    );

    final activeMatches = activeResults.where((p) => !p.archived).toList();
    if (activeMatches.isNotEmpty) {
      final match = activeMatches.firstWhere(
        (p) => p.orderNumber.trim().toLowerCase() == cleanOrder.toLowerCase(),
        orElse: () => activeMatches.first,
      );
      return CraftnoteProjectSearchResult(
        activeProject: match,
        isArchived: false,
      );
    }

    // 2. If no active project was found, search in archived projects (supports 'archive' and 'archived')
    final archivedResults = await findProjects(
      orderNumber: cleanOrder,
      query: cleanQuery,
      status: 'archive',
      maxPages: maxPages,
    );

    final archivedMatches = archivedResults.where((p) => p.archived).toList();
    if (archivedMatches.isNotEmpty) {
      final match = archivedMatches.firstWhere(
        (p) => p.orderNumber.trim().toLowerCase() == cleanOrder.toLowerCase(),
        orElse: () => archivedMatches.first,
      );
      return CraftnoteProjectSearchResult(
        archivedProject: match,
        isArchived: true,
        errorMessage:
            'Das Craftnote-Projekt "${match.name}" (#${match.orderNumber.isNotEmpty ? match.orderNumber : match.id}) ist bereits archiviert und kann nicht mehr bearbeitet oder importiert werden.\n\nBitte aktivieren Sie das Projekt in Craftnote, falls es erneut bearbeitet werden soll.',
      );
    }

    // 3. Not found in either active or archived
    return const CraftnoteProjectSearchResult(
      isArchived: false,
    );
  }

  /// Retrieves a single project by UUID.
  /// Calls GET /projects/{projectId}
  Future<CraftnoteProject> getProjectById(String projectId) async {
    if (_isMockMode) {
      final projects = await getProjects();
      return projects.firstWhere(
        (p) => p.id == projectId,
        orElse: () => CraftnoteProject(
          id: projectId,
          name: 'Projekt $projectId',
        ),
      );
    }

    final encodedProjectId = Uri.encodeComponent(projectId.trim());
    final uri = Uri.parse('$_baseUrl/projects/$encodedProjectId');
    _logRequest('GET', uri);
    final sw = Stopwatch()..start();

    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      sw.stop();
      _logResponse('GET', uri, response.statusCode,
          body: response.body, elapsedMs: sw.elapsedMilliseconds);

      if (response.statusCode == 200) {
        final map =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        return CraftnoteProject.fromJson(map);
      } else {
        throw CraftnoteApiException(
          'Projekt konnte nicht gefunden werden.',
          statusCode: response.statusCode,
          responseBody: response.body,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on GET $uri: $e');
      }
      rethrow;
    }
  }

  /// Queries all files attached to a project.
  /// Calls GET /projects/{projectId}/files
  Future<List<CraftnoteFile>> getProjectFiles(String projectId) async {
    if (_isMockMode) {
      if (projectId.contains('EMPTY')) return [];
      return [
        const CraftnoteFile(
          id: 'CN-FOLDER-MEDIEN',
          name: '11 Medien',
          type: 'FOLDER',
        ),
        const CraftnoteFile(
          id: 'CN-FOLDER-WARTUNGLISTEN',
          name: 'Wartungslisten',
          type: 'FOLDER',
          folderId: 'CN-FOLDER-MEDIEN',
        ),
        const CraftnoteFile(
          id: 'CN-FOLDER-FOTOMATERIAL',
          name: 'Fotomaterial',
          type: 'FOLDER',
          folderId: 'CN-FOLDER-MEDIEN',
        ),
        CraftnoteFile(
          id: 'CN-FILE-MOCK-01',
          name: 'Inspektion_26-15440-AB_Prüfpaket.db',
          type: 'DOCUMENT',
          size: 482465,
          creationTimestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          folderId: 'CN-FOLDER-WARTUNGLISTEN',
        ),
        CraftnoteFile(
          id: 'CN-FILE-MOCK-ERGEBNIS-01',
          name:
              '26-15440-AB_Universitätsklinikum_inspektion_ergebnis_20261104.db',
          type: 'DOCUMENT',
          size: 512000,
          creationTimestamp:
              (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 100,
          folderId: 'CN-FOLDER-WARTUNGLISTEN',
        ),
        CraftnoteFile(
          id: 'CN-FILE-MOCK-02',
          name: 'Lageplan_Haus4.pdf',
          type: 'DOCUMENT',
          size: 1204000,
          creationTimestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      ];
    }

    const int pageSize = 100;
    const int maxPages = 50;
    final List<CraftnoteFile> allFiles = [];
    final Set<String> seenIds = {};

    final encodedProjectId = Uri.encodeComponent(projectId.trim());
    for (int page = 0; page < maxPages; page++) {
      final offset = page * pageSize;
      final uri = Uri.parse(
        '$_baseUrl/projects/$encodedProjectId/files?limit=$pageSize&offset=$offset',
      );
      _logRequest('GET', uri);
      final sw = Stopwatch()..start();

      try {
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 60));
        sw.stop();
        _logResponse('GET', uri, response.statusCode,
            body: response.body, elapsedMs: sw.elapsedMilliseconds);

        if (response.statusCode == 200) {
          final dynamic decoded = jsonDecode(utf8.decode(response.bodyBytes));
          List<dynamic> list;
          if (decoded is List) {
            list = decoded;
          } else if (decoded is Map<String, dynamic>) {
            list =
                (decoded['files'] ?? decoded['data'] ?? decoded['items'] ?? [])
                    as List<dynamic>;
          } else {
            list = [];
          }

          int addedThisPage = 0;
          for (final item in list) {
            final parsed =
                CraftnoteFile.fromJson(item as Map<String, dynamic>);
            final dedupKey = parsed.id.isNotEmpty
                ? parsed.id
                : '${parsed.folderId ?? ''}:${parsed.name}:${parsed.creationTimestamp}';
            if (seenIds.add(dedupKey)) {
              allFiles.add(parsed);
              addedThisPage++;
            }
          }

          if (list.length < pageSize || addedThisPage == 0) {
            break;
          }
        } else {
          throw CraftnoteApiException(
            'Dateien für Projekt $projectId konnten nicht geladen werden.',
            statusCode: response.statusCode,
            responseBody: response.body,
          );
        }
      } catch (e) {
        if (e is! CraftnoteApiException && kDebugMode) {
          print('[CraftnoteApi] ❌ Connection error on GET $uri: $e');
        }
        rethrow;
      }
    }

    return allFiles;
  }

  /// Downloads a file binary and writes it to targetFilePath.
  /// Calls GET /files/{fileId}?download=true with 302 redirect handling.
  Future<File> downloadFile(String fileId, String targetFilePath) async {
    final targetFile = File(targetFilePath);
    await targetFile.parent.create(recursive: true);

    if (_isMockMode) {
      if (kDebugMode) {
        print(
            '[CraftnoteApi] (Mock) downloadFile for $fileId -> $targetFilePath');
      }
      if (targetFilePath.toLowerCase().endsWith('.db')) {
        try {
          // Generate valid SQLite package for realistic mock testing
          final mockDb = await openDatabase(targetFilePath, version: 1,
              onCreate: (db, v) async {
            await db.execute(
                'CREATE TABLE doors (id INTEGER PRIMARY KEY, doorNumber TEXT, doorAlias TEXT)');
            await db.execute(
                'CREATE TABLE inspections (inspectionId INTEGER PRIMARY KEY, clientName TEXT, jobNumber TEXT, date TEXT)');
            await db.execute(
                'CREATE TABLE inspection_doors (id INTEGER PRIMARY KEY, inspectionId INTEGER, doorId INTEGER, status TEXT, notes TEXT)');
            await db.execute(
                'CREATE TABLE inspection_door_errors (id INTEGER PRIMARY KEY, inspectionDoorId INTEGER, errorCode TEXT, code TEXT, description TEXT, attachments TEXT)');
            await db.execute(
                'CREATE TABLE error_catalog (id INTEGER PRIMARY KEY, errorId INTEGER, code TEXT, description TEXT, category TEXT)');
            await db.insert('inspections', {
              'inspectionId': 99,
              'clientName': 'Mock Kunde',
              'jobNumber': '26-15440-AB',
              'date': '2026-11-04'
            });
            await db.insert('doors',
                {'id': 99, 'doorNumber': 'T-099', 'doorAlias': 'MOCK-DOOR-01'});
            await db.insert('inspection_doors',
                {'id': 99, 'inspectionId': 99, 'doorId': 99, 'status': 'Open'});
          });
          await mockDb.close();
        } catch (_) {
          // Fallback if sqflite databaseFactory is not initialized in lightweight unit tests
          await targetFile
              .writeAsBytes(utf8.encode('MOCK_SQLITE_PACKAGE_BINARY_DATA'));
        }
      } else {
        await targetFile
            .writeAsBytes(utf8.encode('MOCK_SQLITE_PACKAGE_BINARY_DATA'));
      }
      return targetFile;
    }

    final encodedFileId = Uri.encodeComponent(fileId.trim());
    final uri = Uri.parse('$_baseUrl/files/$encodedFileId?download=true');
    _logRequest('GET', uri);
    final sw = Stopwatch()..start();

    try {
      Uri currentUri = uri;
      http.StreamedResponse? streamedResponse;
      const int maxRedirects = 5;

      for (int redirectCount = 0;
          redirectCount <= maxRedirects;
          redirectCount++) {
        final isSameOrigin = currentUri.scheme == uri.scheme &&
            currentUri.host == uri.host &&
            currentUri.port == uri.port;
        final request = http.Request('GET', currentUri)
          ..followRedirects = false;
        if (isSameOrigin) {
          request.headers.addAll(_headers);
        }

        final resp =
            await _client.send(request).timeout(const Duration(seconds: 60));
        final code = resp.statusCode;
        final location = resp.headers['location'];
        final isRedirect = (code == 301 ||
                code == 302 ||
                code == 303 ||
                code == 307 ||
                code == 308) &&
            location != null &&
            location.trim().isNotEmpty;
        if (isRedirect) {
          try {
            await resp.stream
                .drain<void>()
                .timeout(const Duration(seconds: 15));
          } catch (_) {}
          if (redirectCount >= maxRedirects) {
            throw CraftnoteApiException(
              'Zu viele Weiterleitungen beim Dateidownload für $fileId.',
              statusCode: code,
            );
          }
          currentUri = currentUri.resolve(location.trim());
          continue;
        }
        streamedResponse = resp;
        break;
      }

      sw.stop();
      if (streamedResponse == null) {
        throw CraftnoteApiException(
          'Zu viele Weiterleitungen beim Dateidownload für $fileId.',
        );
      }

      if (streamedResponse.statusCode == 200) {
        final sink = targetFile.openWrite();
        try {
          await for (final chunk in streamedResponse.stream
              .timeout(const Duration(seconds: 120))) {
            sink.add(chunk);
          }
          await sink.flush();
          await sink.close();
        } catch (e) {
          try {
            await sink.close();
          } catch (_) {}
          try {
            if (await targetFile.exists()) {
              await targetFile.delete();
            }
          } catch (_) {}
          rethrow;
        }
        final bytesCount = await targetFile.length();
        _logResponse('GET', uri, streamedResponse.statusCode,
            body: '<Binary data: $bytesCount bytes>',
            elapsedMs: sw.elapsedMilliseconds);
        if (kDebugMode) {
          print(
              '[CraftnoteApi] 📥 Downloaded $fileId ($bytesCount bytes) to $targetFilePath');
        }
        return targetFile;
      } else {
        final responseBody = await streamedResponse.stream
            .bytesToString()
            .timeout(const Duration(seconds: 30));
        _logResponse('GET', uri, streamedResponse.statusCode,
            body: responseBody, elapsedMs: sw.elapsedMilliseconds);
        throw CraftnoteApiException(
          'Dateidownload für $fileId fehlgeschlagen.',
          statusCode: streamedResponse.statusCode,
          responseBody: responseBody,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on GET $uri: $e');
      }
      rethrow;
    }
  }

  /// Uploads a file to a Craftnote project.
  /// Calls POST /projects/{projectId}/files (multipart/form-data)
  Future<CraftnoteFile> uploadFile({
    required String projectId,
    required File file,
    required String fileName,
    String? folderId,
  }) async {
    if (!await file.exists()) {
      throw CraftnoteApiException('Datei existiert nicht lokal: ${file.path}');
    }

    final fileSize = await file.length();

    if (_isMockMode) {
      if (kDebugMode) {
        print(
            '[CraftnoteApi] (Mock) uploadFile $fileName ($fileSize bytes) to project $projectId (folderId: $folderId)');
      }
      return CraftnoteFile(
        id: 'CN-FILE-UPLOADED-${DateTime.now().millisecondsSinceEpoch}',
        name: fileName,
        type: 'DOCUMENT',
        size: fileSize,
        creationTimestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        folderId: folderId,
      );
    }

    final encodedProjectId = Uri.encodeComponent(projectId.trim());
    final uri = Uri.parse('$_baseUrl/projects/$encodedProjectId/files');
    _logRequest('POST', uri,
        body:
            'Multipart payload: fileName="$fileName", size=$fileSize bytes, folderId="$folderId", localPath="${file.path}"');
    final sw = Stopwatch()..start();

    try {
      final request = http.MultipartRequest('POST', uri);
      request.headers.addAll({
        'X-CN-API-KEY': _apiKey,
        if (_clientId.isNotEmpty) 'X-CN-CLIENT-ID': _clientId,
      });

      request.fields['type'] = 'DOCUMENT';
      request.fields['name'] = fileName;
      if (folderId != null && folderId.isNotEmpty) {
        request.fields['folderId'] = folderId;
      }

      request.files.add(await http.MultipartFile.fromPath('data', file.path,
          filename: fileName));

      final streamedResponse =
          await _client.send(request).timeout(const Duration(seconds: 90));
      sw.stop();
      final responseBody = await streamedResponse.stream
          .bytesToString()
          .timeout(const Duration(seconds: 60));
      _logResponse('POST', uri, streamedResponse.statusCode,
          body: responseBody, elapsedMs: sw.elapsedMilliseconds);

      if (streamedResponse.statusCode == 200 ||
          streamedResponse.statusCode == 201) {
        final map = jsonDecode(responseBody) as Map<String, dynamic>;
        if (kDebugMode) {
          print(
              '[CraftnoteApi] 📤 Upload completed successfully for "$fileName" to project $projectId.');
        }
        return CraftnoteFile.fromJson(map);
      } else {
        throw CraftnoteApiException(
          'Fehler beim Hochladen der Datei zu Projekt $projectId.',
          statusCode: streamedResponse.statusCode,
          responseBody: responseBody,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on POST $uri: $e');
      }
      rethrow;
    }
  }

  /// Posts a status notification or chat message into the project feed.
  /// Calls POST /projects/{projectId}/messages
  Future<void> postMessage(String projectId, String message) async {
    if (_isMockMode) {
      if (kDebugMode) {
        print(
            '[CraftnoteApi] (Mock) postMessage to project $projectId: $message');
      }
      return;
    }

    final encodedProjectId = Uri.encodeComponent(projectId.trim());
    final uri = Uri.parse('$_baseUrl/projects/$encodedProjectId/messages');
    final body = jsonEncode({'content': message});

    final headers = Map<String, String>.from(_headers);
    headers['Content-Type'] = 'application/json';

    _logRequest('POST', uri, headers: headers, body: body);
    final sw = Stopwatch()..start();

    try {
      final response = await _client
          .post(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 15));
      sw.stop();
      _logResponse('POST', uri, response.statusCode,
          body: response.body, elapsedMs: sw.elapsedMilliseconds);

      if (response.statusCode != 200 && response.statusCode != 201) {
        throw CraftnoteApiException(
          'Fehler beim Senden der Projektbenachrichtigung.',
          statusCode: response.statusCode,
          responseBody: response.body,
        );
      }
    } catch (e) {
      if (e is! CraftnoteApiException && kDebugMode) {
        print('[CraftnoteApi] ❌ Connection error on POST $uri: $e');
      }
      rethrow;
    }
  }
}
