import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/customer_normalizer.dart';
import 'package:wartungstool/services/door_validator.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'dart:convert';
import 'local_database_service.dart';
import '../utils/building_section_helper.dart';
import '../utils/error_status_helper.dart';
import '../utils/file_export_helper.dart';
import '../utils/inspection_year_utils.dart';

/// Master Database Service (Manager Role)
/// This is a stub to allow the project to compile for Windows.
class DatabaseService {
  /// Canonical Master Database Schema Version (Single Source of Truth).
  /// Increment this ONLY when modifying schema tables/columns and adding onUpgrade handlers.
  static const int currentDatabaseVersion = 33;

  static Database? _db;
  static Future<Database>? _openingFuture;

  static Future<void> _safeExec(Database db, String sql, String label) async {
    try {
      await db.execute(sql);
    } catch (e) {
      print('Main DB migration notice ($label): $e');
    }
  }

  static Future<Database> getDb() async {
    if (_db != null && _db!.isOpen) return _db!;
    if (_openingFuture != null) return _openingFuture!;
    _openingFuture = _openDbInternal();
    try {
      return await _openingFuture!;
    } finally {
      _openingFuture = null;
    }
  }

  static Future<Database> _openDbInternal() async {
    if (_db != null && _db!.isOpen) return _db!;

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'door_inspection.db');
    print('[DatabaseService] Opening Master DB at: $path');

    _db = await openDatabase(
      path,
      version: currentDatabaseVersion,
      onCreate: (db, version) async {
        // Doors table
        await db.execute('''
          CREATE TABLE doors (
            -- Door Technical Specifications
            id INTEGER PRIMARY KEY,
            pos INTEGER,
            doorAlias TEXT UNIQUE,
            provisionalAlias TEXT,
            doorNumber TEXT,
            floor TEXT,
            roomNumber TEXT,
            roomDesignation TEXT,
            doorType TEXT,
            wingCount INTEGER,
            material TEXT,
            manufacturer TEXT,
            dinConfiguration TEXT,
            closerType TEXT,
            closingSequenceSystem TEXT,
            lockDimensions TEXT,
            closerOnHingeSide INTEGER,
            closerOnOppositeSide INTEGER,
            lintelHeightInsideOver1m INTEGER DEFAULT 0,
            escapeDoorControl INTEGER,
            accessControl TEXT,
            escapeRouteSituation INTEGER,
            escapeRouteSignage INTEGER,
            blindCylinder INTEGER,
            pzCylinder INTEGER,
            fittingType TEXT,
            panicFunction TEXT,
            escapeDirectionRespected INTEGER,
            fullPanicStandWing INTEGER,
            doorFunctionOK INTEGER,
            approvalNumber TEXT DEFAULT '?',
            manufacturerNumber TEXT DEFAULT '?',
            dopNumber TEXT DEFAULT '?',
            lintelHeightOutsideOver1m INTEGER DEFAULT 0,
            lintelHeightValue TEXT,
            lintelHeightInsideValue TEXT,
            lintelHeightOutsideValue TEXT,
            manufactureYear TEXT DEFAULT '?',
            fsaDriveAcceptanceDate TEXT,
            notes TEXT DEFAULT ''
          );
        ''');
        await db.execute('CREATE INDEX idx_doors_number ON doors (doorNumber)');
        await db.execute(
            'CREATE UNIQUE INDEX idx_doors_alias ON doors (doorAlias)');
        await db.execute(
            'CREATE INDEX idx_doors_provisional_alias ON doors (provisionalAlias)');

        // Windows table
        await db.execute('''
          CREATE TABLE windows (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            windowAlias TEXT UNIQUE,
            provisionalAlias TEXT,
            windowNumber TEXT,
            floor TEXT,
            roomNumber TEXT,
            roomDesignation TEXT,
            windowType TEXT,
            material TEXT,
            wingDimensions TEXT,
            fittings TEXT,
            windowFunctionOK INTEGER DEFAULT 1,
            hasRaffstore INTEGER DEFAULT 0,
            raffstoreOK INTEGER,
            notes TEXT DEFAULT ''
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_windows_number ON windows (windowNumber)');
        await db.execute(
            'CREATE UNIQUE INDEX idx_windows_alias ON windows (windowAlias)');
        await db.execute(
            'CREATE INDEX idx_windows_provisional_alias ON windows (provisionalAlias)');

        // Inspections table
        await db.execute('''
          CREATE TABLE inspections (
            inspectionId INTEGER PRIMARY KEY,
            clientName TEXT,
            objectAddress TEXT,
            date TEXT,
            contactPerson TEXT,
            inspectorName TEXT,
            jobNumber TEXT,
            projectNumber TEXT,
            isLocked INTEGER DEFAULT 0,
            orderType TEXT DEFAULT 'Wartung',
            repairDate TEXT,
            craftnoteProjectId TEXT,
            craftnoteFileId TEXT,
            craftnoteSyncStatus TEXT DEFAULT 'none',
            craftnoteLastSyncTime TEXT,
            assetType TEXT DEFAULT 'door',
            buildingSection TEXT DEFAULT ''
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_client ON inspections (clientName)');
        await db
            .execute('CREATE INDEX idx_insp_job ON inspections (jobNumber)');
        await db.execute(
            'CREATE INDEX idx_insp_job_section_asset ON inspections (jobNumber, buildingSection, assetType)');
        await db.execute('CREATE INDEX idx_insp_date ON inspections (date)');
        await db.execute(
            'CREATE INDEX idx_insp_craftnote ON inspections (craftnoteProjectId)');

        // InspectionDoors table
        await db.execute('''
          CREATE TABLE inspection_doors (
            id INTEGER PRIMARY KEY,
            inspectionId INTEGER,
            doorId INTEGER,
            status TEXT,
            notes TEXT,
            attachments TEXT,
            syncStatus TEXT,
            FOREIGN KEY (inspectionId) REFERENCES inspections (inspectionId),
            FOREIGN KEY (doorId) REFERENCES doors (id)
          );
        ''');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_inspection_doors_insp ON inspection_doors (inspectionId)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_inspection_doors_door ON inspection_doors (doorId)');

        // InspectionWindows table
        await db.execute('''
          CREATE TABLE inspection_windows (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionId INTEGER,
            windowId INTEGER,
            status TEXT,
            notes TEXT,
            attachments TEXT,
            syncStatus TEXT,
            FOREIGN KEY (inspectionId) REFERENCES inspections (inspectionId),
            FOREIGN KEY (windowId) REFERENCES windows (id)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_win_insp ON inspection_windows (inspectionId)');
        await db.execute(
            'CREATE INDEX idx_insp_win_win ON inspection_windows (windowId)');

        // ErrorCatalog table (independent per assetType: door, window, rwa)
        await db.execute('''
          CREATE TABLE error_catalog (
            errorId INTEGER PRIMARY KEY AUTOINCREMENT,
            code TEXT NOT NULL,
            description TEXT,
            category TEXT,
            severity TEXT DEFAULT 'medium',
            recommendation TEXT DEFAULT '',
            normReference TEXT DEFAULT '',
            status TEXT NOT NULL DEFAULT 'Approved',
            assetType TEXT NOT NULL DEFAULT 'door',
            requestedBy TEXT,
            requestDate TEXT,
            sourceInspectionDoorId INTEGER,
            sourceInspectionWindowId INTEGER,
            sourceInspectionRwaId INTEGER,
            UNIQUE(code, assetType)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_ec_code_asset ON error_catalog (code, assetType)');
        await db
            .execute('CREATE INDEX idx_ec_asset ON error_catalog (assetType)');

        // InspectionDoorErrors table
        await db.execute('''
          CREATE TABLE inspection_door_errors (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionDoorId INTEGER,
            errorId INTEGER,
            errorCode TEXT NOT NULL DEFAULT '',
            quantity INTEGER,
            severity TEXT,
            notes TEXT,
            resolutionStatus TEXT,
            attachments TEXT DEFAULT '',
            FOREIGN KEY (inspectionDoorId) REFERENCES inspection_doors (id),
            FOREIGN KEY (errorId) REFERENCES error_catalog (errorId)
          );
        ''');

        // InspectionWindowErrors table
        await db.execute('''
          CREATE TABLE inspection_window_errors (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionWindowId INTEGER,
            errorId INTEGER,
            errorCode TEXT NOT NULL DEFAULT '',
            quantity INTEGER,
            severity TEXT,
            notes TEXT,
            resolutionStatus TEXT,
            attachments TEXT DEFAULT '',
            FOREIGN KEY (inspectionWindowId) REFERENCES inspection_windows (id),
            FOREIGN KEY (errorId) REFERENCES error_catalog (errorId)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_win_err_win ON inspection_window_errors (inspectionWindowId)');

        // RWA-Systeme tables
        await db.execute('''
          CREATE TABLE rwa_systems (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            systemAlias TEXT UNIQUE,
            provisionalAlias TEXT,
            projectNumber TEXT,
            systemType TEXT,
            objectAddress TEXT,
            building TEXT,
            floor TEXT,
            room TEXT,
            centralType TEXT,
            fireButtonSpec TEXT,
            smokeDetectorSpec TEXT,
            actuatorSpec TEXT,
            ventilationButtonSpec TEXT,
            emergencyPowerSpec TEXT,
            co2BottleSpec TEXT,
            thermalBottleSpec TEXT,
            rwaFlapSpec TEXT,
            ventilationFlapSpec TEXT,
            damperSpec TEXT,
            systemFunctionOK INTEGER DEFAULT 1,
            notes TEXT DEFAULT ''
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_rwa_systems_alias ON rwa_systems (systemAlias)');
        await db.execute(
            'CREATE INDEX idx_rwa_systems_provisional_alias ON rwa_systems (provisionalAlias)');
        await db.execute(
            'CREATE INDEX idx_rwa_systems_project ON rwa_systems (projectNumber)');

        await db.execute('''
          CREATE TABLE inspection_rwa (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionId INTEGER,
            rwaSystemId INTEGER,
            status TEXT,
            notes TEXT,
            attachments TEXT,
            syncStatus TEXT,
            FOREIGN KEY (inspectionId) REFERENCES inspections (inspectionId),
            FOREIGN KEY (rwaSystemId) REFERENCES rwa_systems (id)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_rwa_insp ON inspection_rwa (inspectionId)');
        await db.execute(
            'CREATE INDEX idx_insp_rwa_sys ON inspection_rwa (rwaSystemId)');

        await db.execute('''
          CREATE TABLE inspection_rwa_settings (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionRwaId INTEGER,
            settingName TEXT,
            result TEXT,
            rawResult TEXT,
            annotation TEXT,
            FOREIGN KEY (inspectionRwaId) REFERENCES inspection_rwa (id)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_rwa_set_rwa ON inspection_rwa_settings (inspectionRwaId)');

        await db.execute('''
          CREATE TABLE inspection_rwa_errors (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            inspectionRwaId INTEGER,
            settingName TEXT,
            errorId INTEGER,
            errorCode TEXT NOT NULL DEFAULT '',
            quantity INTEGER,
            severity TEXT,
            notes TEXT,
            resolutionStatus TEXT,
            attachments TEXT DEFAULT '',
            FOREIGN KEY (inspectionRwaId) REFERENCES inspection_rwa (id),
            FOREIGN KEY (errorId) REFERENCES error_catalog (errorId)
          );
        ''');
        await db.execute(
            'CREATE INDEX idx_insp_rwa_err_rwa ON inspection_rwa_errors (inspectionRwaId)');

        // ErrorRequests table removed - functionality moved to error_catalog
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Reordered to chronological sequence for data integrity
        if (oldVersion < 7) {
          try {
            await db.execute(
                'ALTER TABLE error_catalog ADD COLUMN severity TEXT DEFAULT \'medium\'');
            await db.execute(
                'ALTER TABLE error_catalog ADD COLUMN recommendation TEXT DEFAULT \'\'');
            await db.execute(
                'ALTER TABLE error_catalog ADD COLUMN normReference TEXT DEFAULT \'\'');
            await db.execute(
                "ALTER TABLE error_catalog ADD COLUMN status TEXT NOT NULL DEFAULT 'Approved'");
            await db.execute(
                "ALTER TABLE error_catalog ADD COLUMN requestedBy TEXT");
            await db.execute(
                "ALTER TABLE error_catalog ADD COLUMN requestDate TEXT");
            await db.execute(
                "ALTER TABLE error_catalog ADD COLUMN sourceInspectionDoorId INTEGER");
          } catch (e) {
            print('Catalog migration warning: $e');
          }
        }

        if (oldVersion < 8) {
          await db.execute('DROP TABLE IF EXISTS inspection_errors');
        }

        if (oldVersion < 9) {
          // Metadata removal from doors table - now handled in inspections table
          final cols = [
            'customerName',
            'customerAddress',
            'contactPerson',
            'jobNumber',
            'inspectionDate',
            'inspectorName'
          ];
          for (var col in cols) {
            try {
              await db.execute('ALTER TABLE doors DROP COLUMN $col');
            } catch (_) {}
          }
        }

        if (oldVersion < 10) {
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_doors_number ON doors (doorNumber)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_insp_client ON inspections (clientName)');
          // Handle the transition from German to English column naming in migrations
          try {
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_job ON inspections (jobNumber)');
          } catch (_) {
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_job ON inspections (auftragsnummer)');
          }
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_insp_date ON inspections (date)');
        }

        if (oldVersion < 11) {
          try {
            await db.execute('ALTER TABLE doors ADD COLUMN doorAlias TEXT');
            await db.execute(
                'CREATE UNIQUE INDEX IF NOT EXISTS idx_doors_alias ON doors (doorAlias)');
          } catch (_) {}
        }

        if (oldVersion < 12) {
          await db.execute(
              "UPDATE doors SET dinConfiguration = 'DIN L' WHERE dinConfiguration = 'L'");
          await db.execute(
              "UPDATE doors SET dinConfiguration = 'DIN R' WHERE dinConfiguration = 'R'");
        }

        if (oldVersion < 16) {
          // Normalization of technical keys to match UI dropdowns exactly
          await db.execute(
              "UPDATE doors SET closerType = 'TS93' WHERE closerType IN ('TS 5000', 'TS93 G') OR closerType IS NULL");
          await db.execute(
              "UPDATE doors SET manufacturer = 'Dorma' WHERE manufacturer = 'HÖRMANN' OR manufacturer IS NULL");
          await db.execute(
              "UPDATE doors SET fittingType = 'Drücker' WHERE fittingType = 'Drücker/Drücker' OR fittingType IS NULL");
        }

        if (oldVersion < 17) {
          try {
            await db.execute(
                "ALTER TABLE inspection_door_errors ADD COLUMN attachments TEXT DEFAULT ''");
            print(
                '[DatabaseService] Main DB upgraded to v17: attachments column added.');
          } catch (e) {
            print('Main DB migration warning (attachments): \$e');
          }
        }

        if (oldVersion < 18) {
          try {
            await db.execute(
                "ALTER TABLE inspection_door_errors ADD COLUMN errorCode TEXT NOT NULL DEFAULT ''");
            // Backfill errorCode from error_catalog for existing rows
            await db.execute('''
              UPDATE inspection_door_errors
              SET errorCode = COALESCE(
                (SELECT code FROM error_catalog WHERE error_catalog.errorId = inspection_door_errors.errorId),
                ''
              )
              WHERE errorCode IS NULL OR errorCode = ''
            ''');
            print(
                '[DatabaseService] Main DB upgraded to v18: errorCode column added and backfilled.');
          } catch (e) {
            print('Main DB migration warning (errorCode): \$e');
          }
        }

        if (oldVersion < 19) {
          try {
            await db.execute(
                'ALTER TABLE inspections ADD COLUMN projectNumber TEXT');
            print(
                '[DatabaseService] Main DB upgraded to v19: projectNumber column added.');
          } catch (e) {
            print('Main DB migration warning (projectNumber): $e');
          }
        }

        if (oldVersion < 20) {
          try {
            await db.execute(
                "ALTER TABLE doors ADD COLUMN approvalNumber TEXT DEFAULT '?'");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN manufacturerNumber TEXT DEFAULT '?'");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN dopNumber TEXT DEFAULT '?'");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightOver1m INTEGER DEFAULT 0");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightValue INTEGER");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN manufactureYear TEXT DEFAULT '?'");
            print(
                '[DatabaseService] Main DB upgraded to v20: new door properties added.');
          } catch (e) {
            print('Main DB migration warning (v20 columns): $e');
          }
        }

        if (oldVersion < 21) {
          try {
            await db.execute(
                "ALTER TABLE doors ADD COLUMN fsaDriveAcceptanceDate TEXT");
            print(
                '[DatabaseService] Main DB upgraded to v21: fsaDriveAcceptanceDate column added.');
          } catch (e) {
            print('Main DB migration warning (v21 column): $e');
          }
        }

        if (oldVersion < 22) {
          try {
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightInsideOver1m INTEGER DEFAULT 0");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightOutsideOver1m INTEGER DEFAULT 0");
            try {
              await db.execute(
                  "UPDATE doors SET lintelHeightOutsideOver1m = lintelHeightOver1m WHERE lintelHeightOver1m = 1");
            } catch (_) {}
            print(
                '[DatabaseService] Main DB upgraded to v22: lintel height properties updated.');
          } catch (e) {
            print('Main DB migration warning (v22 columns): $e');
          }
        }

        if (oldVersion < 23) {
          try {
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightInsideValue TEXT");
            await db.execute(
                "ALTER TABLE doors ADD COLUMN lintelHeightOutsideValue TEXT");
            try {
              await db.execute(
                  "UPDATE doors SET lintelHeightInsideValue = lintelHeightValue WHERE lintelHeightInsideOver1m = 1 AND (lintelHeightInsideValue IS NULL OR lintelHeightInsideValue = '')");
              await db.execute(
                  "UPDATE doors SET lintelHeightOutsideValue = lintelHeightValue WHERE lintelHeightOutsideOver1m = 1 AND (lintelHeightOutsideValue IS NULL OR lintelHeightOutsideValue = '')");
            } catch (_) {}
            print(
                '[DatabaseService] Main DB upgraded to v23: lintelHeightInsideValue and lintelHeightOutsideValue added.');
          } catch (e) {
            print('Main DB migration warning (v23 columns): $e');
          }
        }

        if (oldVersion < 24) {
          try {
            await db
                .execute("ALTER TABLE doors ADD COLUMN provisionalAlias TEXT");
            await db.execute(
                "UPDATE doors SET provisionalAlias = doorAlias WHERE provisionalAlias IS NULL OR provisionalAlias = ''");
            await db.execute(
                "CREATE INDEX IF NOT EXISTS idx_doors_provisional_alias ON doors (provisionalAlias)");
            print(
                '[DatabaseService] Main DB upgraded to v24: provisionalAlias column added and backfilled.');
          } catch (e) {
            print('Main DB migration warning (v24 column): $e');
          }
        }

        if (oldVersion < 25) {
          try {
            await db
                .execute("ALTER TABLE doors ADD COLUMN notes TEXT DEFAULT ''");
            print(
                '[DatabaseService] Main DB upgraded to v25: notes column added to doors table.');
          } catch (e) {
            print('Main DB migration warning (v25 column): $e');
          }
        }

        if (oldVersion < 26) {
          try {
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN isLocked INTEGER DEFAULT 0");
            print(
                '[DatabaseService] Main DB upgraded to v26: isLocked column added to inspections table.');
          } catch (e) {
            print('Main DB migration warning (v26 column): $e');
          }
        }

        if (oldVersion < 27) {
          try {
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN orderType TEXT DEFAULT 'Wartung'");
            await db
                .execute("ALTER TABLE inspections ADD COLUMN repairDate TEXT");
            print(
                '[DatabaseService] Main DB upgraded to v27: orderType and repairDate columns added to inspections table.');
          } catch (e) {
            print('Main DB migration warning (v27 columns): $e');
          }
        }

        if (oldVersion < 28) {
          try {
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN craftnoteProjectId TEXT");
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN craftnoteFileId TEXT");
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN craftnoteSyncStatus TEXT DEFAULT 'none'");
            await db.execute(
                "ALTER TABLE inspections ADD COLUMN craftnoteLastSyncTime TEXT");
            await db.execute(
                "CREATE INDEX IF NOT EXISTS idx_insp_craftnote ON inspections (craftnoteProjectId)");
            print(
                '[DatabaseService] Main DB upgraded to v28: Craftnote cloud integration columns added.');
          } catch (e) {
            print('Main DB migration warning (v28 columns): $e');
          }
        }

        if (oldVersion < 29) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS windows (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                windowAlias TEXT UNIQUE,
                provisionalAlias TEXT,
                windowNumber TEXT,
                floor TEXT,
                roomNumber TEXT,
                roomDesignation TEXT,
                windowType TEXT,
                material TEXT,
                wingDimensions TEXT,
                fittings TEXT,
                windowFunctionOK INTEGER DEFAULT 1,
                hasRaffstore INTEGER DEFAULT 0,
                raffstoreOK INTEGER,
                notes TEXT DEFAULT ''
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_windows_number ON windows (windowNumber)');
            await db.execute(
                'CREATE UNIQUE INDEX IF NOT EXISTS idx_windows_alias ON windows (windowAlias)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_windows_provisional_alias ON windows (provisionalAlias)');

            await db.execute('''
              CREATE TABLE IF NOT EXISTS inspection_windows (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionId INTEGER,
                windowId INTEGER,
                status TEXT,
                notes TEXT,
                attachments TEXT,
                syncStatus TEXT,
                FOREIGN KEY (inspectionId) REFERENCES inspections (inspectionId),
                FOREIGN KEY (windowId) REFERENCES windows (id)
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_win_insp ON inspection_windows (inspectionId)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_win_win ON inspection_windows (windowId)');

            await db.execute('''
              CREATE TABLE IF NOT EXISTS inspection_window_errors (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionWindowId INTEGER,
                errorId INTEGER,
                errorCode TEXT NOT NULL DEFAULT '',
                quantity INTEGER,
                severity TEXT,
                notes TEXT,
                resolutionStatus TEXT,
                attachments TEXT DEFAULT '',
                FOREIGN KEY (inspectionWindowId) REFERENCES inspection_windows (id),
                FOREIGN KEY (errorId) REFERENCES error_catalog (errorId)
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_win_err_win ON inspection_window_errors (inspectionWindowId)');

            try {
              await db.execute(
                  "ALTER TABLE inspections ADD COLUMN assetType TEXT DEFAULT 'door'");
            } catch (_) {}

            try {
              await db.execute(
                  "ALTER TABLE error_catalog ADD COLUMN assetType TEXT DEFAULT 'door'");
            } catch (_) {}

            try {
              await db.execute(
                  "ALTER TABLE error_catalog ADD COLUMN sourceInspectionWindowId INTEGER");
            } catch (_) {}

            print(
                '[DatabaseService] Main DB upgraded to v29: Windows, InspectionWindows, and InspectionWindowErrors tables added.');
          } catch (e) {
            print('Main DB migration warning (v29 tables/columns): $e');
          }
        }

        if (oldVersion < 30) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS rwa_systems (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                systemAlias TEXT UNIQUE,
                provisionalAlias TEXT,
                projectNumber TEXT,
                systemType TEXT,
                objectAddress TEXT,
                building TEXT,
                floor TEXT,
                room TEXT,
                centralType TEXT,
                fireButtonSpec TEXT,
                smokeDetectorSpec TEXT,
                actuatorSpec TEXT,
                ventilationButtonSpec TEXT,
                emergencyPowerSpec TEXT,
                co2BottleSpec TEXT,
                thermalBottleSpec TEXT,
                rwaFlapSpec TEXT,
                ventilationFlapSpec TEXT,
                damperSpec TEXT,
                systemFunctionOK INTEGER DEFAULT 1,
                notes TEXT DEFAULT ''
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_rwa_systems_alias ON rwa_systems (systemAlias)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_rwa_systems_provisional_alias ON rwa_systems (provisionalAlias)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_rwa_systems_project ON rwa_systems (projectNumber)');

            await db.execute('''
              CREATE TABLE IF NOT EXISTS inspection_rwa (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionId INTEGER,
                rwaSystemId INTEGER,
                status TEXT,
                notes TEXT,
                attachments TEXT,
                syncStatus TEXT,
                FOREIGN KEY (inspectionId) REFERENCES inspections (inspectionId),
                FOREIGN KEY (rwaSystemId) REFERENCES rwa_systems (id)
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_rwa_insp ON inspection_rwa (inspectionId)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_rwa_sys ON inspection_rwa (rwaSystemId)');

            await db.execute('''
              CREATE TABLE IF NOT EXISTS inspection_rwa_settings (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionRwaId INTEGER,
                settingName TEXT,
                result TEXT,
                rawResult TEXT,
                annotation TEXT,
                FOREIGN KEY (inspectionRwaId) REFERENCES inspection_rwa (id)
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_rwa_set_rwa ON inspection_rwa_settings (inspectionRwaId)');

            await db.execute('''
              CREATE TABLE IF NOT EXISTS inspection_rwa_errors (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionRwaId INTEGER,
                settingName TEXT,
                errorId INTEGER,
                errorCode TEXT NOT NULL DEFAULT '',
                quantity INTEGER,
                severity TEXT,
                notes TEXT,
                resolutionStatus TEXT,
                attachments TEXT DEFAULT '',
                FOREIGN KEY (inspectionRwaId) REFERENCES inspection_rwa (id),
                FOREIGN KEY (errorId) REFERENCES error_catalog (errorId)
              );
            ''');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_rwa_err_rwa ON inspection_rwa_errors (inspectionRwaId)');

            try {
              await db.execute(
                  "ALTER TABLE error_catalog ADD COLUMN sourceInspectionRwaId INTEGER");
            } catch (_) {}

            print(
                '[DatabaseService] Main DB upgraded to v30: RWA-Systeme tables added.');
          } catch (e) {
            print('Main DB migration warning (v30 tables/columns): $e');
          }
        }

        if (oldVersion < 31) {
          try {
            try {
              await db.execute(
                  "ALTER TABLE inspections ADD COLUMN buildingSection TEXT DEFAULT ''");
            } catch (_) {}
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_insp_job_section_asset ON inspections (jobNumber, buildingSection, assetType)');
            print(
                '[DatabaseService] Main DB upgraded to v31: buildingSection column added to inspections.');
          } catch (e) {
            print('Main DB migration warning (v31 buildingSection): $e');
          }
        }

        if (oldVersion < 32) {
          try {
            // Migrate error_catalog from global UNIQUE(code) to per-asset UNIQUE(code, assetType)
            // so Door, Window, and RWA catalogs are 100% independent and may share error codes.
            await db.execute('DROP TABLE IF EXISTS error_catalog_v32');
            await db.execute('''
              CREATE TABLE error_catalog_v32 (
                errorId INTEGER PRIMARY KEY AUTOINCREMENT,
                code TEXT NOT NULL,
                description TEXT,
                category TEXT,
                severity TEXT DEFAULT 'medium',
                recommendation TEXT DEFAULT '',
                normReference TEXT DEFAULT '',
                status TEXT NOT NULL DEFAULT 'Approved',
                assetType TEXT NOT NULL DEFAULT 'door',
                requestedBy TEXT,
                requestDate TEXT,
                sourceInspectionDoorId INTEGER,
                sourceInspectionWindowId INTEGER,
                sourceInspectionRwaId INTEGER,
                UNIQUE(code, assetType)
              );
            ''');
            await db.execute('''
              INSERT OR IGNORE INTO error_catalog_v32 (
                errorId, code, description, category, severity, recommendation,
                normReference, status, assetType, requestedBy, requestDate,
                sourceInspectionDoorId, sourceInspectionWindowId, sourceInspectionRwaId
              )
              SELECT
                errorId,
                COALESCE(code, ''),
                description,
                category,
                COALESCE(severity, 'medium'),
                COALESCE(recommendation, ''),
                COALESCE(normReference, ''),
                COALESCE(status, 'Approved'),
                LOWER(COALESCE(NULLIF(TRIM(assetType), ''), 'door')),
                requestedBy,
                requestDate,
                sourceInspectionDoorId,
                sourceInspectionWindowId,
                sourceInspectionRwaId
              FROM error_catalog
            ''');
            await db.execute('DROP TABLE error_catalog');
            await db.execute(
                'ALTER TABLE error_catalog_v32 RENAME TO error_catalog');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_ec_code_asset ON error_catalog (code, assetType)');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_ec_asset ON error_catalog (assetType)');
            print(
                '[DatabaseService] Main DB upgraded to v32: error_catalog migrated to UNIQUE(code, assetType).');
          } catch (e) {
            print('Main DB migration warning (v32 error_catalog): $e');
          }
        }

        if (oldVersion < 33) {
          await _safeExec(
            db,
            'ALTER TABLE inspection_doors ADD COLUMN syncStatus TEXT',
            'v33 inspection_doors.syncStatus',
          );
          await _safeExec(
            db,
            'CREATE INDEX IF NOT EXISTS idx_inspection_doors_insp ON inspection_doors (inspectionId)',
            'v33 idx_inspection_doors_insp',
          );
          await _safeExec(
            db,
            'CREATE INDEX IF NOT EXISTS idx_inspection_doors_door ON inspection_doors (doorId)',
            'v33 idx_inspection_doors_door',
          );
          await _safeExec(
            db,
            'CREATE INDEX IF NOT EXISTS idx_inspection_door_errors_jd ON inspection_door_errors (inspectionDoorId)',
            'v33 idx_inspection_door_errors_jd',
          );
          await _safeExec(
            db,
            'CREATE INDEX IF NOT EXISTS idx_error_catalog_desc ON error_catalog (description)',
            'v33 idx_error_catalog_desc',
          );
          print(
              '[DatabaseService] Main DB upgraded to v33: inspection_doors.syncStatus & missing indexes added.');
        }
      },
    );

    await populateMissingAliases(_db!);

    return _db!;
  }

  /// Updates Craftnote linkage and synchronization status for an inspection.
  static Future<void> updateInspectionCraftnoteStatus(
    int inspectionId, {
    String? projectId,
    String? fileId,
    String? syncStatus,
    String? lastSyncTime,
  }) async {
    final db = await getDb();
    final values = <String, dynamic>{};
    if (projectId != null) values['craftnoteProjectId'] = projectId;
    if (fileId != null) values['craftnoteFileId'] = fileId;
    if (syncStatus != null) values['craftnoteSyncStatus'] = syncStatus;
    values['craftnoteLastSyncTime'] =
        lastSyncTime ?? DateTime.now().toIso8601String();

    await db.update(
      'inspections',
      values,
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  /// Persists the resolved Craftnote project UUID on an inspection without
  /// modifying its sync status or last sync timestamp (e.g. prior to package export).
  static Future<void> setInspectionCraftnoteProjectId(
    int inspectionId,
    String projectId,
  ) async {
    final db = await getDb();
    await db.update(
      'inspections',
      {'craftnoteProjectId': projectId},
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  /// Sets or updates the lock status for a given inspection ID in Master DB.
  static Future<void> setInspectionLockStatus(
      int inspectionId, bool isLocked) async {
    final db = await getDb();
    await db.update(
      'inspections',
      {'isLocked': isLocked ? 1 : 0},
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  static Future<void> populateMissingAliases(Database db,
      {bool isLocal = false}) async {
    final List<Map<String, dynamic>> rows = await db.rawQuery('''
      SELECT d.id, d.doorNumber, d.floor, d.pos,
             (SELECT i.projectNumber FROM inspection_doors id2
              JOIN inspections i ON id2.inspectionId = i.inspectionId
              WHERE id2.doorId = d.id ORDER BY i.date DESC LIMIT 1) AS projectNumber,
             (SELECT i.buildingSection FROM inspection_doors id2
              JOIN inspections i ON id2.inspectionId = i.inspectionId
              WHERE id2.doorId = d.id ORDER BY i.date DESC LIMIT 1) AS buildingSection
      FROM doors d
      WHERE d.doorAlias IS NULL OR TRIM(d.doorAlias) = ''
    ''');

    if (rows.isNotEmpty) {
      print(
          '[DatabaseService] Populating missing aliases for ${rows.length} doors (isLocal: $isLocal)...');

      for (final row in rows) {
        final id = row['id'] as int;
        final doorNumber = row['doorNumber']?.toString() ?? '0';
        final floor = row['floor']?.toString() ?? '';
        final projectNumber = row['projectNumber']?.toString() ?? '';
        final buildingSection = row['buildingSection']?.toString() ?? '';
        final pos = row['pos'] ?? 0;

        String generated = Door.generateAlias(
            projectNumber: projectNumber,
            buildingSection: buildingSection,
            pos: pos,
            floor: floor,
            doorNumber: doorNumber);
        if (generated.isEmpty) {
          generated = 'DOOR-$id';
        }

        // Ensure uniqueness
        String uniqueAlias = generated;
        int suffix = 1;
        while (true) {
          final existing = await db.query(
            'doors',
            columns: ['id'],
            where: 'doorAlias = ? AND id != ?',
            whereArgs: [uniqueAlias, id],
          );
          if (existing.isEmpty) {
            break;
          }
          final suffixStr = '-$suffix';
          final maxBaseLen = 12 - suffixStr.length;
          final base = generated.length > maxBaseLen
              ? generated.substring(0, maxBaseLen)
              : generated;
          uniqueAlias = '$base$suffixStr';
          suffix++;
        }

        await db.update(
          'doors',
          {'doorAlias': uniqueAlias, 'provisionalAlias': uniqueAlias},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      print('[DatabaseService] Finished populating missing door aliases.');
    }

    // Backfill missing Window aliases
    try {
      final winRows = await db.rawQuery('''
        SELECT w.id, w.windowNumber, w.floor,
               (SELECT i.projectNumber FROM inspection_windows iw2
                JOIN inspections i ON iw2.inspectionId = i.inspectionId
                WHERE iw2.windowId = w.id ORDER BY i.date DESC LIMIT 1) AS projectNumber,
               (SELECT i.buildingSection FROM inspection_windows iw2
                JOIN inspections i ON iw2.inspectionId = i.inspectionId
                WHERE iw2.windowId = w.id ORDER BY i.date DESC LIMIT 1) AS buildingSection
        FROM windows w
        WHERE w.windowAlias IS NULL OR TRIM(w.windowAlias) = ''
      ''');
      for (final row in winRows) {
        final id = row['id'] as int;
        final generated = Window.generateAlias(
          projectNumber: row['projectNumber']?.toString() ?? '',
          buildingSection: row['buildingSection']?.toString() ?? '',
          windowNumber: row['windowNumber']?.toString() ?? '$id',
        );
        String uniqueAlias = generated.isNotEmpty ? generated : 'WIN-$id';
        int suffix = 1;
        while ((await db.query('windows',
                columns: ['id'],
                where: 'windowAlias = ? AND id != ?',
                whereArgs: [uniqueAlias, id]))
            .isNotEmpty) {
          uniqueAlias = '${generated.isNotEmpty ? generated : 'WIN-$id'}-$suffix';
          suffix++;
        }
        await db.update(
          'windows',
          {'windowAlias': uniqueAlias, 'provisionalAlias': uniqueAlias},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    } catch (_) {}

    // Backfill missing RWA aliases
    try {
      final rwaRows = await db.rawQuery('''
        SELECT r.id, r.projectNumber, r.objectAddress, r.building, r.floor, r.room,
               (SELECT i.buildingSection FROM inspection_rwa ir2
                JOIN inspections i ON ir2.inspectionId = i.inspectionId
                WHERE ir2.rwaSystemId = r.id ORDER BY i.date DESC LIMIT 1) AS buildingSection
        FROM rwa_systems r
        WHERE r.systemAlias IS NULL OR TRIM(r.systemAlias) = ''
      ''');
      for (final row in rwaRows) {
        final id = row['id'] as int;
        final bldg = (row['building']?.toString() ?? '').trim();
        final sec = (row['buildingSection']?.toString() ?? '').trim();
        final generated = RwaSystem.generateAlias(
          projectNumber: row['projectNumber']?.toString() ?? '',
          objectAddress: row['objectAddress']?.toString() ?? '',
          building: bldg.isNotEmpty ? bldg : sec,
          floor: row['floor']?.toString() ?? '',
          room: row['room']?.toString() ?? '',
        );
        String uniqueAlias = generated.isNotEmpty ? generated : 'RWA-$id';
        int suffix = 1;
        while ((await db.query('rwa_systems',
                columns: ['id'],
                where: 'systemAlias = ? AND id != ?',
                whereArgs: [uniqueAlias, id]))
            .isNotEmpty) {
          uniqueAlias = '${generated.isNotEmpty ? generated : 'RWA-$id'}-$suffix';
          suffix++;
        }
        await db.update(
          'rwa_systems',
          {'systemAlias': uniqueAlias, 'provisionalAlias': uniqueAlias},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    } catch (_) {}
  }

  /// Safely deletes the database file and clears all table rows from the system.
  static Future<void> clearDatabase() async {
    try {
      final db = await getDb();
      for (final table in const [
        'inspection_door_errors',
        'inspection_doors',
        'inspection_window_errors',
        'inspection_windows',
        'inspection_rwa_errors',
        'inspection_rwa_settings',
        'inspection_rwa',
        'rwa_systems',
        'inspections',
        'doors',
        'windows',
        'error_catalog',
      ]) {
        try {
          await db.delete(table);
        } catch (_) {}
      }
    } catch (_) {}
    await closeDb();
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'door_inspection.db');
    print('[DatabaseService] Deleting database file at: $path');
    await deleteDatabase(path);
    print('Database cleared at: $path');
  }

  // ─────────────────────────────────────────────────────────────
  // DOORS
  // ─────────────────────────────────────────────────────────────

  static Future<void> _deleteSqliteSidecars(String dbPath) async {
    for (final suffix in const ['-wal', '-shm', '-journal']) {
      try {
        final sidecar = File('$dbPath$suffix');
        if (await sidecar.exists()) {
          await sidecar.delete();
        }
      } catch (_) {}
    }
  }

  /// Closes the database connection and checkpoints any WAL frames.
  static Future<void> closeDb() async {
    if (_db != null) {
      final dbToClose = _db!;
      _db = null;
      if (dbToClose.isOpen) {
        try {
          await dbToClose.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
        } catch (_) {}
        await dbToClose.close();
      }
    }
  }

  /// Exports the Master DB (door_inspection.db) to a specified destination path.
  static Future<void> exportMasterDb(String destinationPath) async {
    await closeDb();
    final dbPath = await getDatabasesPath();
    final sourcePath = join(dbPath, 'door_inspection.db');
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw Exception(
          'Export fehlgeschlagen: Master-Datenbank existiert nicht.');
    }
    await _deleteSqliteSidecars(destinationPath);
    await sourceFile.copy(destinationPath);
    print('[DatabaseService] Master DB exported to: $destinationPath');
  }

  /// Imports an external .db file to replace the Master DB (door_inspection.db).
  static Future<void> importMasterDb(
    String sourcePath, {
    bool createAutoBackup = false,
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw Exception('Import fehlgeschlagen: Quelldatei nicht gefunden.');
    }
    if (!sourcePath.toLowerCase().endsWith('.db')) {
      throw Exception(
          'Import fehlgeschlagen: Ungültiges Dateiformat. Bitte wählen Sie eine .db Datei.');
    }

    final tempDb = await openDatabase(sourcePath, readOnly: true);
    try {
      final tables = await tempDb
          .rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
      final tableNames = tables.map((t) => t['name'] as String).toSet();
      if (!tableNames.contains('doors') ||
          !tableNames.contains('inspections')) {
        throw Exception(
            'Die ausgewählte Datei enthält keine gültigen Prüfungsdaten (Tabellen fehlen).');
      }
      final verRows = await tempDb.rawQuery('PRAGMA user_version');
      final int sourceVersion =
          verRows.isNotEmpty ? ((verRows.first.values.first as int?) ?? 0) : 0;
      if (sourceVersion > currentDatabaseVersion) {
        throw Exception(
            'Die Datenbank-Datei stammt aus einer neueren App-Version (Schema v$sourceVersion > v$currentDatabaseVersion). Bitte App aktualisieren.');
      }
      final integrityRows = await tempDb.rawQuery('PRAGMA integrity_check');
      final integrityStatus = integrityRows.isNotEmpty
          ? (integrityRows.first.values.first?.toString().toLowerCase() ?? '')
          : '';
      if (integrityStatus != 'ok') {
        throw Exception(
            'Die ausgewählte Datenbankdatei ist beschädigt (integrity_check: $integrityStatus).');
      }
    } finally {
      await tempDb.close();
    }

    await closeDb();
    final dbPath = await getDatabasesPath();
    final targetPath = join(dbPath, 'door_inspection.db');

    if (createAutoBackup) {
      try {
        final currentFile = File(targetPath);
        if (await currentFile.exists() && await currentFile.length() > 0) {
          Directory backupDir;
          try {
            final appDir = await getApplicationDocumentsDirectory();
            backupDir = Directory(join(appDir.path, 'WartungsTool', 'Backups'));
          } catch (_) {
            backupDir = Directory(join(dbPath, 'Backups'));
          }
          if (!await backupDir.exists()) {
            await backupDir.create(recursive: true);
          }
          final ts = DateTime.now()
              .toIso8601String()
              .replaceAll(RegExp(r'[:.-]'), '')
              .substring(0, 15);
          await currentFile.copy(
              join(backupDir.path, 'auto_backup_master_pre_restore_$ts.db'));
        }
      } catch (e) {
        print('[DatabaseService] Master pre-restore backup warning: $e');
      }
    }

    // Remove stale WAL/SHM/journal sidecars to prevent SQLITE_CORRUPT on reopen
    await _deleteSqliteSidecars(targetPath);
    await sourceFile.copy(targetPath);
    _db = null;
    await getDb();
    print('[DatabaseService] Master DB restored from: $sourcePath');
  }

  /// Inserts or updates a door in place so existing PKs (and inspection history) are never orphaned.
  static Future<int> insertDoor(Door door) async {
    final db = await getDb();
    final data = door.toMap();
    final alias = door.doorAlias?.trim();
    if (alias != null && alias.isEmpty) {
      data['doorAlias'] = null;
    }

    if (door.id != null) {
      final existingById = await db.query(
        'doors',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [door.id],
        limit: 1,
      );
      if (existingById.isNotEmpty) {
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await db.update('doors', updateData,
            where: 'id = ?', whereArgs: [door.id]);
        return door.id!;
      }
    }

    if (alias != null && alias.isNotEmpty) {
      final existingByAlias = await db.query(
        'doors',
        columns: ['id'],
        where: 'doorAlias = ?',
        whereArgs: [alias],
        limit: 1,
      );
      if (existingByAlias.isNotEmpty) {
        final existingId = existingByAlias.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await db.update('doors', updateData,
            where: 'id = ?', whereArgs: [existingId]);
        return existingId;
      }
    }

    if (data['id'] == null) data.remove('id');
    return await db.insert('doors', data);
  }

  static Future<Door?> getDoorById(int id) async {
    final db = await getDb();
    final maps = await db.query(
      'doors',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return maps.isNotEmpty ? Door.fromMap(maps.first) : null;
  }

  static Future<Door?> getDoorByAlias(String alias) async {
    final db = await getDb();
    final clean = alias.trim();
    final maps = await db.query(
      'doors',
      where: 'doorAlias = ? OR provisionalAlias = ?',
      whereArgs: [clean, clean],
      limit: 1,
    );
    return maps.isNotEmpty ? Door.fromMap(maps.first) : null;
  }

  /// Finds an existing door matching the given barcode (doorAlias or provisionalAlias),
  /// optionally excluding a specific door ID.
  static Future<Door?> findDoorByBarcode(String barcode,
      {int? excludeDoorId}) async {
    final clean = barcode.trim();
    if (clean.isEmpty) return null;
    final db = await getDb();
    final String whereClause = excludeDoorId != null
        ? '(doorAlias = ? OR provisionalAlias = ?) AND id != ?'
        : 'doorAlias = ? OR provisionalAlias = ?';
    final List<dynamic> whereArgs =
        excludeDoorId != null ? [clean, clean, excludeDoorId] : [clean, clean];

    final maps = await db.query(
      'doors',
      where: whereClause,
      whereArgs: whereArgs,
      limit: 1,
    );
    return maps.isNotEmpty ? Door.fromMap(maps.first) : null;
  }

  /// Updates the doorAlias for a specific door ID in Master DB.
  /// Preserves the existing alias into provisionalAlias if provisionalAlias is not set.
  static Future<int> updateDoorAlias(int doorId, String newAlias) async {
    final db = await getDb();
    final cleanAlias = newAlias.trim();
    if (cleanAlias.isNotEmpty) {
      final conflict = await db.query(
        'doors',
        columns: ['id'],
        where: '(doorAlias = ? OR provisionalAlias = ?) AND id != ?',
        whereArgs: [cleanAlias, cleanAlias, doorId],
        limit: 1,
      );
      if (conflict.isNotEmpty) {
        throw Exception(
            'Alias "$cleanAlias" ist bereits an eine andere Tür vergeben.');
      }
    }
    final maps =
        await db.query('doors', where: 'id = ?', whereArgs: [doorId], limit: 1);
    if (maps.isNotEmpty) {
      final currentDoor = Door.fromMap(maps.first);
      final provisional = (currentDoor.provisionalAlias != null &&
              currentDoor.provisionalAlias!.isNotEmpty)
          ? currentDoor.provisionalAlias
          : (currentDoor.doorAlias ?? (cleanAlias.isNotEmpty ? cleanAlias : null));
      return await db.update(
        'doors',
        {
          'doorAlias': cleanAlias.isEmpty ? null : cleanAlias,
          'provisionalAlias': provisional,
        },
        where: 'id = ?',
        whereArgs: [doorId],
      );
    }
    return await db.update(
      'doors',
      {'doorAlias': cleanAlias.isEmpty ? null : cleanAlias},
      where: 'id = ?',
      whereArgs: [doorId],
    );
  }

  // ─────────────────────────────────────────────────────────────
  // WINDOWS
  // ─────────────────────────────────────────────────────────────

  /// Inserts or updates a window in place so existing PKs (and inspection history) are never orphaned.
  static Future<int> insertWindow(Window window) async {
    final db = await getDb();
    final data = window.toMap();
    final alias = window.windowAlias?.trim();
    if (alias != null && alias.isEmpty) {
      data['windowAlias'] = null;
    }

    if (window.id != null) {
      final existingById = await db.query(
        'windows',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [window.id],
        limit: 1,
      );
      if (existingById.isNotEmpty) {
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await db.update('windows', updateData,
            where: 'id = ?', whereArgs: [window.id]);
        return window.id!;
      }
    }

    if (alias != null && alias.isNotEmpty) {
      final existingByAlias = await db.query(
        'windows',
        columns: ['id'],
        where: 'windowAlias = ?',
        whereArgs: [alias],
        limit: 1,
      );
      if (existingByAlias.isNotEmpty) {
        final existingId = existingByAlias.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await db.update('windows', updateData,
            where: 'id = ?', whereArgs: [existingId]);
        return existingId;
      }
    }

    if (data['id'] == null) data.remove('id');
    return await db.insert('windows', data);
  }

  static Future<void> updateWindow(Window window) async {
    final db = await getDb();
    if (window.id == null) return;
    await db.update(
      'windows',
      window.toMap(),
      where: 'id = ?',
      whereArgs: [window.id],
    );
  }

  static Future<void> deleteWindow(int id) async {
    await deleteWindows([id]);
  }

  static Future<void> deleteWindows(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await getDb();
    final inClause = ids.join(',');
    await db.transaction((txn) async {
      await txn.delete(
        'inspection_window_errors',
        where:
            'inspectionWindowId IN (SELECT id FROM inspection_windows WHERE windowId IN ($inClause))',
      );
      await txn.delete('inspection_windows', where: 'windowId IN ($inClause)');
      await txn.delete('windows', where: 'id IN ($inClause)');
    });
  }

  static Future<Window?> getWindowById(int id) async {
    final db = await getDb();
    final maps = await db.query(
      'windows',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return maps.isNotEmpty ? Window.fromMap(maps.first) : null;
  }

  static Future<Window?> getWindowByAlias(String alias) async {
    final db = await getDb();
    final clean = alias.trim();
    final maps = await db.query(
      'windows',
      where: 'windowAlias = ? OR provisionalAlias = ?',
      whereArgs: [clean, clean],
      limit: 1,
    );
    return maps.isNotEmpty ? Window.fromMap(maps.first) : null;
  }

  /// Finds an existing window matching the given barcode (windowAlias or provisionalAlias),
  /// optionally excluding a specific window ID.
  static Future<Window?> findWindowByBarcode(String barcode,
      {int? excludeWindowId}) async {
    final db = await getDb();
    final clean = barcode.trim();
    if (clean.isEmpty) return null;

    final String whereClause = excludeWindowId != null
        ? '(windowAlias = ? OR provisionalAlias = ?) AND id != ?'
        : 'windowAlias = ? OR provisionalAlias = ?';
    final List<dynamic> whereArgs = excludeWindowId != null
        ? [clean, clean, excludeWindowId]
        : [clean, clean];

    final maps = await db.query(
      'windows',
      where: whereClause,
      whereArgs: whereArgs,
      limit: 1,
    );
    return maps.isNotEmpty ? Window.fromMap(maps.first) : null;
  }

  /// Updates the windowAlias for a specific window ID in Master DB.
  /// Preserves the existing alias into provisionalAlias if provisionalAlias is not set.
  static Future<int> updateWindowAlias(int windowId, String newAlias) async {
    final db = await getDb();
    final cleanAlias = newAlias.trim();
    if (cleanAlias.isNotEmpty) {
      final conflict = await db.query(
        'windows',
        columns: ['id'],
        where: '(windowAlias = ? OR provisionalAlias = ?) AND id != ?',
        whereArgs: [cleanAlias, cleanAlias, windowId],
        limit: 1,
      );
      if (conflict.isNotEmpty) {
        throw Exception(
            'Alias "$cleanAlias" ist bereits an ein anderes Fenster vergeben.');
      }
    }
    final maps = await db.query('windows',
        where: 'id = ?', whereArgs: [windowId], limit: 1);
    if (maps.isNotEmpty) {
      final currentWindow = Window.fromMap(maps.first);
      final provisional = (currentWindow.provisionalAlias != null &&
              currentWindow.provisionalAlias!.isNotEmpty)
          ? currentWindow.provisionalAlias
          : (currentWindow.windowAlias ??
              (cleanAlias.isNotEmpty ? cleanAlias : null));
      return await db.update(
        'windows',
        {
          'windowAlias': cleanAlias.isEmpty ? null : cleanAlias,
          'provisionalAlias': provisional,
        },
        where: 'id = ?',
        whereArgs: [windowId],
      );
    }
    return await db.update(
      'windows',
      {'windowAlias': cleanAlias.isEmpty ? null : cleanAlias},
      where: 'id = ?',
      whereArgs: [windowId],
    );
  }

  /// Updates only `attachments` on `inspection_windows` without mutating `status` or `notes`.
  static Future<void> updateInspectionWindowAttachments({
    required int inspectionId,
    required int windowId,
    required String attachments,
  }) async {
    final db = await getDb();
    final existing = await db.query(
      'inspection_windows',
      columns: ['id'],
      where: 'inspectionId = ? AND windowId = ?',
      whereArgs: [inspectionId, windowId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      await db.update(
        'inspection_windows',
        {'attachments': attachments},
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('inspection_windows', {
        'inspectionId': inspectionId,
        'windowId': windowId,
        'status': 'Pending',
        'notes': '',
        'attachments': attachments,
      });
    }
  }

  static Future<int> insertInspectionWindow(Map<String, dynamic> data) async {
    final db = await getDb();
    final inspectionId = data['inspectionId'];
    final windowId = data['windowId'];

    if (inspectionId != null && windowId != null) {
      final existing = await db.query(
        'inspection_windows',
        columns: ['id'],
        where: 'inspectionId = ? AND windowId = ?',
        whereArgs: [inspectionId, windowId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data);
        updateData['id'] = existingId;
        await db.update(
          'inspection_windows',
          updateData,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
    }

    return await db.insert(
      'inspection_windows',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<Map<String, dynamic>>> getInspectionWindowsByInspectionId(
      int inspectionId) async {
    final db = await getDb();
    return await db.query(
      'inspection_windows',
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  static Future<void> updateInspectionWindowStatus({
    required int inspectionId,
    required int windowId,
    required String status,
    String? notes,
    String? attachments,
  }) async {
    final db = await getDb();
    final existing = await db.query(
      'inspection_windows',
      columns: ['id'],
      where: 'inspectionId = ? AND windowId = ?',
      whereArgs: [inspectionId, windowId],
      limit: 1,
    );

    final values = <String, dynamic>{
      'status': status,
      if (notes != null) 'notes': notes,
      if (attachments != null) 'attachments': attachments,
    };

    if (existing.isNotEmpty) {
      await db.update(
        'inspection_windows',
        values,
        where: 'inspectionId = ? AND windowId = ?',
        whereArgs: [inspectionId, windowId],
      );
    } else {
      values['inspectionId'] = inspectionId;
      values['windowId'] = windowId;
      await db.insert('inspection_windows', values);
    }
  }

  static Future<List<Window>> getWindowsByInspectionId(int inspectionId) async {
    return getWindowsByInspectionIds([inspectionId]);
  }

  static Future<List<Window>> getWindowsByInspectionIds(List<int> inspectionIds,
      {String query = ''}) async {
    if (inspectionIds.isEmpty) return [];
    final db = await getDb();
    final String idString = inspectionIds.join(',');
    final cleanQuery = query.trim();

    if (cleanQuery.isEmpty) {
      final List<Map<String, dynamic>> maps = await db.rawQuery('''
        SELECT w.*, iw.status as inspectionStatus, iw.notes as inspectionNotes, iw.attachments as inspectionAttachments
        FROM windows w
        INNER JOIN inspection_windows iw ON w.id = iw.windowId
        WHERE iw.inspectionId IN ($idString)
        ORDER BY w.windowNumber ASC
      ''');
      return maps.map((map) => Window.fromMap(map)).toList();
    }

    final searchTerm = '%$cleanQuery%';
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT DISTINCT w.*, iw.status as inspectionStatus, iw.notes as inspectionNotes, iw.attachments as inspectionAttachments
      FROM windows w
      INNER JOIN inspection_windows iw ON w.id = iw.windowId
      LEFT JOIN inspection_window_errors iwe ON iw.id = iwe.inspectionWindowId
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
      )
      WHERE iw.inspectionId IN ($idString)
        AND (
          w.windowNumber LIKE ? 
          OR w.roomNumber LIKE ? 
          OR w.roomDesignation LIKE ?
          OR w.windowAlias LIKE ?
          OR w.provisionalAlias LIKE ?
          OR w.floor LIKE ?
          OR iw.notes LIKE ?
          OR iwe.errorCode LIKE ?
          OR iwe.notes LIKE ?
          OR ec.code LIKE ? 
          OR ec.description LIKE ?
          OR ec.category LIKE ?
        )
      ORDER BY w.windowNumber ASC
    ''', [
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm
    ]);
    return maps.map((map) => Window.fromMap(map)).toList();
  }

  static Future<Map<int, DoorErrorSummary>>
      getWindowErrorSummariesForInspection(int inspectionId) async {
    final db = await getDb();
    final List<Map<String, dynamic>> rows = await db.rawQuery('''
      SELECT 
        iw.windowId,
        COUNT(iwe.id) AS total_errors,
        SUM(CASE WHEN iwe.id IS NOT NULL AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_errors,
        SUM(CASE WHEN iwe.id IS NOT NULL AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_errors,
        SUM(CASE WHEN iwe.id IS NOT NULL AND (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) THEN 1 ELSE 0 END) AS notice_count,
        SUM(CASE WHEN iwe.id IS NOT NULL AND (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_notices,
        SUM(CASE WHEN iwe.id IS NOT NULL AND (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_notices,
        SUM(CASE WHEN iwe.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) THEN 1 ELSE 0 END) AS defect_count,
        SUM(CASE WHEN iwe.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_defects,
        SUM(CASE WHEN iwe.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(iwe.notes, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(iwe.severity, '')) = 'hinweis'
        ) AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_defects
      FROM inspection_windows iw
      LEFT JOIN inspection_window_errors iwe ON iw.id = iwe.inspectionWindowId
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
      )
      WHERE iw.inspectionId = ?
      GROUP BY iw.windowId
    ''', [inspectionId]);

    final Map<int, DoorErrorSummary> summaries = {};
    for (final row in rows) {
      final windowId = row['windowId'] as int;
      summaries[windowId] = DoorErrorSummary(
        totalErrors: (row['total_errors'] as num?)?.toInt() ?? 0,
        openErrors: (row['open_errors'] as num?)?.toInt() ?? 0,
        resolvedErrors: (row['resolved_errors'] as num?)?.toInt() ?? 0,
        defectCount: (row['defect_count'] as num?)?.toInt() ?? 0,
        openDefects: (row['open_defects'] as num?)?.toInt() ?? 0,
        resolvedDefects: (row['resolved_defects'] as num?)?.toInt() ?? 0,
        noticeCount: (row['notice_count'] as num?)?.toInt() ?? 0,
        openNotices: (row['open_notices'] as num?)?.toInt() ?? 0,
        resolvedNotices: (row['resolved_notices'] as num?)?.toInt() ?? 0,
      );
    }
    return summaries;
  }

  static Future<Map<int, String>> getWindowInspectionStatuses(
      int inspectionId) async {
    final db = await getDb();
    final rows = await db.query(
      'inspection_windows',
      columns: ['windowId', 'status'],
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
    final Map<int, String> map = {};
    for (final r in rows) {
      final windowId = r['windowId'] as int?;
      if (windowId != null) {
        map[windowId] = (r['status'] as String? ?? '').trim();
      }
    }
    return map;
  }

  static Future<void> setWindowInspectionStatus({
    required int inspectionId,
    required int windowId,
    required String status,
    String? notes,
  }) async {
    final db = await getDb();
    final updateData = <String, dynamic>{
      'status': status,
    };
    if (notes != null) {
      updateData['notes'] = notes;
    }
    await db.update(
      'inspection_windows',
      updateData,
      where: 'inspectionId = ? AND windowId = ?',
      whereArgs: [inspectionId, windowId],
    );
  }

  static Future<int> insertInspectionWindowError(
      InspectionWindowError error) async {
    final db = await getDb();

    if (error.id != null) {
      final existing = await db.query(
        'inspection_window_errors',
        where: 'id = ?',
        whereArgs: [error.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await db.update(
          'inspection_window_errors',
          error.toMap(),
          where: 'id = ?',
          whereArgs: [error.id],
        );
        return error.id!;
      }
    }

    if (error.inspectionWindowId > 0) {
      List<Map<String, dynamic>> existing = [];
      if (error.errorId != null) {
        existing = await db.query(
          'inspection_window_errors',
          columns: ['id'],
          where: 'inspectionWindowId = ? AND errorId = ?',
          whereArgs: [error.inspectionWindowId, error.errorId],
          limit: 1,
        );
      } else if (error.errorCode.isNotEmpty) {
        existing = await db.query(
          'inspection_window_errors',
          columns: ['id'],
          where: 'inspectionWindowId = ? AND errorCode = ?',
          whereArgs: [error.inspectionWindowId, error.errorCode],
          limit: 1,
        );
      }
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final updateError = error.copyWith(id: existingId);
        await db.update(
          'inspection_window_errors',
          updateError.toMap(),
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
    }

    return await db.insert(
      'inspection_window_errors',
      error.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<InspectionWindowError>> getInspectionWindowErrors(
      int inspectionWindowId) async {
    final db = await getDb();
    final rows = await db.query(
      'inspection_window_errors',
      where: 'inspectionWindowId = ?',
      whereArgs: [inspectionWindowId],
    );
    return rows.map((r) => InspectionWindowError.fromMap(r)).toList();
  }

  static Future<void> deleteInspectionWindowError(int id) async {
    final db = await getDb();
    await db
        .delete('inspection_window_errors', where: 'id = ?', whereArgs: [id]);
  }

  static Future<int> updateInspectionWindowError(
      InspectionWindowError error) async {
    final db = await getDb();
    if (error.id == null) return 0;
    return await db.update(
      'inspection_window_errors',
      error.toMap(),
      where: 'id = ?',
      whereArgs: [error.id],
    );
  }

  static Future<List<Map<String, dynamic>>> getErrorsForInspectionWindowIds(
      List<int> ids) async {
    if (ids.isEmpty) return [];
    final db = await getDb();
    final String idString = ids.join(',');
    return await db.rawQuery('''
      SELECT iwe.*, ec.code, ec.description, ec.category
      FROM inspection_window_errors iwe
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
      )
      WHERE iwe.inspectionWindowId IN ($idString)
    ''');
  }

  static Future<List<Map<String, dynamic>>> searchMasterWindowsDetailed({
    String query = '',
    String clientFilter = '',
    String projectFilter = '',
  }) async {
    final db = await getDb();
    final cleanQuery = query.trim();
    final cleanClient = clientFilter.trim();
    final cleanProject = projectFilter.trim();

    String whereClause = '1=1';
    List<dynamic> whereArgs = [];

    if (cleanProject.isNotEmpty && cleanProject != 'Alle') {
      whereClause += ' AND (i.projectNumber = ? OR i.objectAddress = ?)';
      whereArgs.addAll([cleanProject, cleanProject]);
    }

    if (cleanClient.isNotEmpty && cleanClient != 'Alle') {
      final matchingClients =
          await _resolveMatchingClientNames(db, cleanClient);
      final placeholders = List.filled(matchingClients.length, '?').join(', ');
      whereClause += ' AND i.clientName IN ($placeholders)';
      whereArgs.addAll(matchingClients);
    }

    if (cleanQuery.isNotEmpty) {
      final searchTerm = '%$cleanQuery%';
      whereClause += '''
        AND (
          w.windowNumber LIKE ? 
          OR w.windowAlias LIKE ?
          OR w.roomDesignation LIKE ?
          OR w.roomNumber LIKE ?
          OR w.floor LIKE ?
          OR w.material LIKE ?
          OR w.windowType LIKE ?
          OR w.fittings LIKE ?
          OR i.projectNumber LIKE ?
          OR i.clientName LIKE ?
          OR i.jobNumber LIKE ?
        )
      ''';
      whereArgs.addAll([
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
      ]);
    }

    final List<Map<String, dynamic>> rows = await db.rawQuery('''
      SELECT 
        w.*,
        i.inspectionId,
        i.projectNumber,
        i.clientName,
        i.jobNumber,
        i.objectAddress,
        i.date AS lastInspectionDate,
        (
          SELECT COUNT(*) 
          FROM inspection_window_errors iwe
          INNER JOIN inspection_windows iw2 ON iwe.inspectionWindowId = iw2.id
          LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
            (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
            (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
          )
          WHERE iw2.windowId = w.id
            AND LOWER(COALESCE(iwe.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt')
            AND NOT (
              LOWER(COALESCE(iwe.severity, '')) IN ('hinweis', 'notice')
              OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
              OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
              OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
              OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
              OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'hinweis%'
              OR COALESCE(ec.code, iwe.errorCode, '') LIKE '0.%'
              OR LOWER(COALESCE(ec.code, iwe.errorCode, '')) LIKE 'h-%'
              OR LOWER(COALESCE(iwe.notes, '')) LIKE '%[hinweis]%'
            )
        ) AS openErrorCount,
        (
          SELECT COUNT(*) 
          FROM inspection_window_errors iwe
          INNER JOIN inspection_windows iw2 ON iwe.inspectionWindowId = iw2.id
          WHERE iw2.windowId = w.id
        ) AS totalErrorCount
      FROM windows w
      LEFT JOIN inspection_windows iw ON w.id = iw.windowId
      LEFT JOIN inspections i ON iw.inspectionId = i.inspectionId
      WHERE $whereClause
      GROUP BY w.id
      ORDER BY w.windowNumber ASC, w.id DESC
    ''', whereArgs);

    return rows;
  }

  // ==========================================
  // RWA-Systeme (Smoke & Heat Ventilation)
  // ==========================================

  /// Inserts or updates an RWA system in place so existing PKs (and inspection history) are never orphaned.
  static Future<int> insertRwaSystem(RwaSystem rwa) async {
    final db = await getDb();
    final data = rwa.toMap()..remove('id');
    final alias = rwa.systemAlias?.trim();
    if (alias != null && alias.isEmpty) {
      data['systemAlias'] = null;
    }

    if (rwa.id != null) {
      final existingById = await db.query(
        'rwa_systems',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [rwa.id],
        limit: 1,
      );
      if (existingById.isNotEmpty) {
        await db.update('rwa_systems', data,
            where: 'id = ?', whereArgs: [rwa.id]);
        return rwa.id!;
      }
    }

    if (alias != null && alias.isNotEmpty) {
      final existingByAlias = await db.query(
        'rwa_systems',
        columns: ['id'],
        where: 'systemAlias = ?',
        whereArgs: [alias],
        limit: 1,
      );
      if (existingByAlias.isNotEmpty) {
        final existingId = existingByAlias.first['id'] as int;
        await db.update('rwa_systems', data,
            where: 'id = ?', whereArgs: [existingId]);
        return existingId;
      }
    }

    return await db.insert('rwa_systems', data);
  }

  static Future<void> updateRwaSystem(RwaSystem rwa) async {
    final db = await getDb();
    if (rwa.id == null) return;
    await db.update(
      'rwa_systems',
      rwa.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [rwa.id],
    );
  }

  static Future<void> deleteRwaSystem(int id) async {
    final db = await getDb();
    await db.transaction((txn) async {
      await txn.delete(
        'inspection_rwa_errors',
        where:
            'inspectionRwaId IN (SELECT id FROM inspection_rwa WHERE rwaSystemId = ?)',
        whereArgs: [id],
      );
      await txn.delete(
        'inspection_rwa_settings',
        where:
            'inspectionRwaId IN (SELECT id FROM inspection_rwa WHERE rwaSystemId = ?)',
        whereArgs: [id],
      );
      await txn
          .delete('inspection_rwa', where: 'rwaSystemId = ?', whereArgs: [id]);
      await txn.delete('rwa_systems', where: 'id = ?', whereArgs: [id]);
    });
  }

  static Future<RwaSystem?> getRwaSystemById(int id) async {
    final db = await getDb();
    final maps = await db.query(
      'rwa_systems',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return RwaSystem.fromMap(maps.first);
  }

  static Future<RwaSystem?> getRwaSystemByAlias(String alias) async {
    final db = await getDb();
    final clean = alias.trim();
    if (clean.isEmpty) return null;
    final maps = await db.query(
      'rwa_systems',
      where: 'systemAlias = ? OR provisionalAlias = ?',
      whereArgs: [clean, clean],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return RwaSystem.fromMap(maps.first);
  }

  static Future<RwaSystem?> findRwaSystemByBarcode(
    String barcode, {
    String? projectNumber,
    int? excludeRwaSystemId,
  }) async {
    final db = await getDb();
    final clean = barcode.trim();
    if (clean.isEmpty) return null;

    final String exactWhere = excludeRwaSystemId != null
        ? '(systemAlias = ? OR provisionalAlias = ?) AND id != ?'
        : 'systemAlias = ? OR provisionalAlias = ?';
    final List<dynamic> exactArgs = excludeRwaSystemId != null
        ? [clean, clean, excludeRwaSystemId]
        : [clean, clean];

    final exact = await db.query(
      'rwa_systems',
      where: exactWhere,
      whereArgs: exactArgs,
      limit: 1,
    );
    if (exact.isNotEmpty) return RwaSystem.fromMap(exact.first);

    if (projectNumber != null && projectNumber.trim().isNotEmpty) {
      final String projWhere = excludeRwaSystemId != null
          ? 'projectNumber = ? AND (LOWER(systemAlias) = LOWER(?) OR LOWER(provisionalAlias) = LOWER(?)) AND id != ?'
          : 'projectNumber = ? AND (LOWER(systemAlias) = LOWER(?) OR LOWER(provisionalAlias) = LOWER(?))';
      final List<dynamic> projArgs = excludeRwaSystemId != null
          ? [projectNumber.trim(), clean, clean, excludeRwaSystemId]
          : [projectNumber.trim(), clean, clean];

      final inProj = await db.query(
        'rwa_systems',
        where: projWhere,
        whereArgs: projArgs,
        limit: 1,
      );
      if (inProj.isNotEmpty) return RwaSystem.fromMap(inProj.first);
    }
    return null;
  }

  /// Updates the systemAlias (barcode) for a specific RWA system in Master DB.
  /// Preserves the existing alias into provisionalAlias if provisionalAlias is not set.
  static Future<int> updateRwaSystemAlias(int rwaId, String newAlias) async {
    final db = await getDb();
    final cleanAlias = newAlias.trim();

    if (cleanAlias.isNotEmpty) {
      final conflict = await db.query(
        'rwa_systems',
        columns: ['id'],
        where: '(systemAlias = ? OR provisionalAlias = ?) AND id != ?',
        whereArgs: [cleanAlias, cleanAlias, rwaId],
        limit: 1,
      );
      if (conflict.isNotEmpty) {
        throw Exception(
            'Alias "$cleanAlias" ist bereits an eine andere RWA-Anlage vergeben.');
      }
    }

    final current = await getRwaSystemById(rwaId);
    final String? provisional = (current != null &&
            current.provisionalAlias != null &&
            current.provisionalAlias!.trim().isNotEmpty)
        ? current.provisionalAlias
        : (current?.systemAlias != null &&
                current!.systemAlias!.trim().isNotEmpty)
            ? current.systemAlias
            : (cleanAlias.isNotEmpty ? cleanAlias : null);

    return await db.update(
      'rwa_systems',
      {
        'systemAlias': cleanAlias.isEmpty ? null : cleanAlias,
        'provisionalAlias': provisional,
      },
      where: 'id = ?',
      whereArgs: [rwaId],
    );
  }

  /// Ensures an auto-generated RWA alias is unique in Master DB by appending
  /// `-2`, `-3`, etc. if [baseAlias] is already taken by another RWA system.
  static Future<String> ensureUniqueRwaAlias(
    String baseAlias, {
    int? excludeRwaSystemId,
  }) async {
    final cleanBase = baseAlias.trim();
    if (cleanBase.isEmpty) return '';

    String candidate = cleanBase;
    int suffix = 2;
    while (await findRwaSystemByBarcode(
          candidate,
          excludeRwaSystemId: excludeRwaSystemId,
        ) !=
        null) {
      candidate = '$cleanBase-$suffix';
      suffix++;
    }
    return candidate;
  }

  static Future<int> insertInspectionRwa(Map<String, dynamic> data) async {
    final db = await getDb();
    final inspectionId = data['inspectionId'];
    final rwaSystemId = data['rwaSystemId'];

    if (inspectionId != null && rwaSystemId != null) {
      final existing = await db.query(
        'inspection_rwa',
        columns: ['id'],
        where: 'inspectionId = ? AND rwaSystemId = ?',
        whereArgs: [inspectionId, rwaSystemId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await db.update(
          'inspection_rwa',
          updateData,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
    }

    final insertData = Map<String, dynamic>.from(data);
    if (insertData['id'] == null) insertData.remove('id');
    return await db.insert(
      'inspection_rwa',
      insertData,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<Map<String, dynamic>>> getInspectionRwasByInspectionId(
      int inspectionId) async {
    final db = await getDb();
    return await db.query(
      'inspection_rwa',
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  static Future<void> updateInspectionRwaStatus({
    required int inspectionId,
    required int rwaSystemId,
    required String status,
    String? notes,
    String? attachments,
  }) async {
    final db = await getDb();
    final existing = await db.query(
      'inspection_rwa',
      columns: ['id'],
      where: 'inspectionId = ? AND rwaSystemId = ?',
      whereArgs: [inspectionId, rwaSystemId],
      limit: 1,
    );

    final values = <String, dynamic>{
      'status': status,
      if (notes != null) 'notes': notes,
      if (attachments != null) 'attachments': attachments,
    };

    if (existing.isNotEmpty) {
      await db.update(
        'inspection_rwa',
        values,
        where: 'inspectionId = ? AND rwaSystemId = ?',
        whereArgs: [inspectionId, rwaSystemId],
      );
    } else {
      values['inspectionId'] = inspectionId;
      values['rwaSystemId'] = rwaSystemId;
      await db.insert('inspection_rwa', values);
    }
  }

  static Future<List<RwaSystem>> getRwaSystemsByInspectionId(
      int inspectionId) async {
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT r.* 
      FROM rwa_systems r
      INNER JOIN inspection_rwa ir ON r.id = ir.rwaSystemId
      WHERE ir.inspectionId = ?
      ORDER BY r.id ASC
    ''', [inspectionId]);
    return rows.map((r) => RwaSystem.fromMap(r)).toList();
  }

  static Future<int> insertRwaInspectionSetting(
      RwaInspectionSetting setting) async {
    final db = await getDb();
    return await db.insert(
      'inspection_rwa_settings',
      setting.toMap()..remove('id'),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<RwaInspectionSetting>> getRwaInspectionSettings(
      int inspectionRwaId) async {
    final db = await getDb();
    final rows = await db.query(
      'inspection_rwa_settings',
      where: 'inspectionRwaId = ?',
      whereArgs: [inspectionRwaId],
      orderBy: 'id ASC',
    );
    return rows.map((r) => RwaInspectionSetting.fromMap(r)).toList();
  }

  static Future<void> saveRwaInspectionSettings(
      int inspectionRwaId, List<RwaInspectionSetting> settings) async {
    final db = await getDb();
    await db.transaction((txn) async {
      await txn.delete(
        'inspection_rwa_settings',
        where: 'inspectionRwaId = ?',
        whereArgs: [inspectionRwaId],
      );
      for (final s in settings) {
        await txn.insert(
          'inspection_rwa_settings',
          s.copyWith(inspectionRwaId: inspectionRwaId).toMap()..remove('id'),
        );
      }
    });
  }

  static Future<int> insertInspectionRwaError(InspectionRwaError error) async {
    final db = await getDb();
    int? resolvedErrorId = error.errorId;
    if (resolvedErrorId == null && error.errorCode.isNotEmpty) {
      final matches = await db.query(
        'error_catalog',
        columns: ['errorId'],
        where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'rwa'",
        whereArgs: [error.errorCode],
        limit: 1,
      );
      if (matches.isNotEmpty) {
        resolvedErrorId = matches.first['errorId'] as int;
      }
    }

    final data = error.toMap();
    data.remove('id');
    data['errorId'] = resolvedErrorId;

    if (error.id != null) {
      final existing = await db.query(
        'inspection_rwa_errors',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [error.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await db.update(
          'inspection_rwa_errors',
          data,
          where: 'id = ?',
          whereArgs: [error.id],
        );
        return error.id!;
      }
    }

    return await db.insert(
      'inspection_rwa_errors',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<InspectionRwaError>> getInspectionRwaErrors(
      int inspectionRwaId) async {
    final db = await getDb();
    final rows = await db.query(
      'inspection_rwa_errors',
      where: 'inspectionRwaId = ?',
      whereArgs: [inspectionRwaId],
    );
    return rows.map((r) => InspectionRwaError.fromMap(r)).toList();
  }

  static Future<void> deleteInspectionRwaError(int id) async {
    final db = await getDb();
    await db.delete('inspection_rwa_errors', where: 'id = ?', whereArgs: [id]);
  }

  static Future<List<Map<String, dynamic>>> searchMasterRwaDetailed({
    String query = '',
    String clientFilter = '',
    String projectFilter = '',
  }) async {
    final db = await getDb();
    final cleanQuery = query.trim();
    final cleanClient = clientFilter.trim();
    final cleanProject = projectFilter.trim();

    String whereClause = '1=1';
    List<dynamic> whereArgs = [];

    if (cleanProject.isNotEmpty && cleanProject != 'Alle') {
      whereClause += ' AND (i.projectNumber = ? OR i.objectAddress = ?)';
      whereArgs.addAll([cleanProject, cleanProject]);
    }

    if (cleanClient.isNotEmpty && cleanClient != 'Alle') {
      final matchingClients =
          await _resolveMatchingClientNames(db, cleanClient);
      final placeholders = List.filled(matchingClients.length, '?').join(', ');
      whereClause += ' AND i.clientName IN ($placeholders)';
      whereArgs.addAll(matchingClients);
    }

    if (cleanQuery.isNotEmpty) {
      whereClause += ''' AND (
        r.systemAlias LIKE ? 
        OR r.provisionalAlias LIKE ? 
        OR r.systemType LIKE ? 
        OR r.centralType LIKE ? 
        OR r.building LIKE ?
        OR r.objectAddress LIKE ?
      )''';
      final wildcard = '%$cleanQuery%';
      whereArgs
          .addAll([wildcard, wildcard, wildcard, wildcard, wildcard, wildcard]);
    }

    final rows = await db.rawQuery('''
      SELECT 
        r.*,
        i.inspectionId,
        i.clientName,
        i.date as inspectionDate,
        i.jobNumber,
        ir.id as inspectionRwaId,
        ir.status as inspectionStatus,
        (
          SELECT COUNT(*) 
          FROM inspection_rwa_errors ire
          INNER JOIN inspection_rwa ir2 ON ire.inspectionRwaId = ir2.id
          LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
            (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ire.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'rwa' LIMIT 1),
            (SELECT c.errorId FROM error_catalog c WHERE ire.errorCode IS NOT NULL AND ire.errorCode != '' AND c.code = ire.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'rwa' LIMIT 1)
          )
          WHERE ir2.rwaSystemId = r.id
            AND LOWER(COALESCE(ire.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt')
            AND NOT (
              LOWER(COALESCE(ire.severity, '')) IN ('hinweis', 'notice')
              OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
              OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
              OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
              OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
              OR LOWER(COALESCE(ec.code, ire.errorCode, '')) LIKE 'hinweis%'
              OR COALESCE(ec.code, ire.errorCode, '') LIKE '0.%'
              OR LOWER(COALESCE(ec.code, ire.errorCode, '')) LIKE 'h-%'
              OR LOWER(COALESCE(ire.notes, '')) LIKE '%[hinweis]%'
            )
        ) AS openErrorCount,
        (
          SELECT COUNT(*) 
          FROM inspection_rwa_errors ire
          INNER JOIN inspection_rwa ir2 ON ire.inspectionRwaId = ir2.id
          WHERE ir2.rwaSystemId = r.id
        ) AS totalErrorCount
      FROM rwa_systems r
      LEFT JOIN inspection_rwa ir ON r.id = ir.rwaSystemId
      LEFT JOIN inspections i ON ir.inspectionId = i.inspectionId
      WHERE $whereClause
      GROUP BY r.id
      ORDER BY r.id ASC
    ''', whereArgs);

    return rows;
  }

  /// Performs an automated database integrity audit and self-repair.
  /// Detects and removes orphaned records, fixes missing door aliases, and checks catalog consistency.
  static Future<IntegrityReport> verifyIntegrity() async {
    final db = await getDb();
    final List<String> logs = [];

    // 1. Remove orphaned inspection_doors, inspection_windows, inspection_rwa
    int orphanedJunctions = await db.rawDelete('''
      DELETE FROM inspection_doors 
      WHERE inspectionId NOT IN (SELECT inspectionId FROM inspections)
         OR doorId NOT IN (SELECT id FROM doors)
    ''');
    if (orphanedJunctions > 0) {
      logs.add(
          'Entfernt: $orphanedJunctions verwaiste Zuordnungen in inspection_doors.');
    }

    final orphanedWindowJunctions = await db.rawDelete('''
      DELETE FROM inspection_windows
      WHERE inspectionId NOT IN (SELECT inspectionId FROM inspections)
         OR windowId NOT IN (SELECT id FROM windows)
    ''');
    if (orphanedWindowJunctions > 0) {
      orphanedJunctions += orphanedWindowJunctions;
      logs.add(
          'Entfernt: $orphanedWindowJunctions verwaiste Zuordnungen in inspection_windows.');
    }

    final orphanedRwaJunctions = await db.rawDelete('''
      DELETE FROM inspection_rwa
      WHERE inspectionId NOT IN (SELECT inspectionId FROM inspections)
         OR rwaSystemId NOT IN (SELECT id FROM rwa_systems)
    ''');
    if (orphanedRwaJunctions > 0) {
      orphanedJunctions += orphanedRwaJunctions;
      logs.add(
          'Entfernt: $orphanedRwaJunctions verwaiste Zuordnungen in inspection_rwa.');
    }

    // 2. Remove orphaned errors & settings across Doors, Windows, and RWA
    int orphanedErrors = await db.rawDelete('''
      DELETE FROM inspection_door_errors 
      WHERE inspectionDoorId NOT IN (SELECT id FROM inspection_doors)
    ''');
    if (orphanedErrors > 0) {
      logs.add(
          'Entfernt: $orphanedErrors verwaiste Fehlereinträge in inspection_door_errors.');
    }

    final orphanedWindowErrors = await db.rawDelete('''
      DELETE FROM inspection_window_errors
      WHERE inspectionWindowId NOT IN (SELECT id FROM inspection_windows)
    ''');
    if (orphanedWindowErrors > 0) {
      orphanedErrors += orphanedWindowErrors;
      logs.add(
          'Entfernt: $orphanedWindowErrors verwaiste Fehlereinträge in inspection_window_errors.');
    }

    final orphanedRwaSettings = await db.rawDelete('''
      DELETE FROM inspection_rwa_settings
      WHERE inspectionRwaId NOT IN (SELECT id FROM inspection_rwa)
    ''');
    if (orphanedRwaSettings > 0) {
      orphanedJunctions += orphanedRwaSettings;
      logs.add(
          'Entfernt: $orphanedRwaSettings verwaiste Prüfpunkte in inspection_rwa_settings.');
    }

    final orphanedRwaErrors = await db.rawDelete('''
      DELETE FROM inspection_rwa_errors
      WHERE inspectionRwaId NOT IN (SELECT id FROM inspection_rwa)
    ''');
    if (orphanedRwaErrors > 0) {
      orphanedErrors += orphanedRwaErrors;
      logs.add(
          'Entfernt: $orphanedRwaErrors verwaiste Fehlereinträge in inspection_rwa_errors.');
    }

    // 3. Repair missing door aliases
    final unaliasedDoors = await db.query(
      'doors',
      where: "doorAlias IS NULL OR doorAlias = ''",
    );
    int repairedAliasesCount = 0;
    if (unaliasedDoors.isNotEmpty) {
      for (final row in unaliasedDoors) {
        final id = row['id'] as int;
        final doorNumber = row['doorNumber'] as String? ?? '0';
        final floor = row['floor'] as String? ?? '';

        final linkedInfo = await db.rawQuery('''
          SELECT i.clientName, i.objectAddress, i.projectNumber, i.buildingSection
          FROM inspection_doors id
          JOIN inspections i ON id.inspectionId = i.inspectionId
          WHERE id.doorId = ?
          LIMIT 1
        ''', [id]);

        final projectNumber = linkedInfo.isNotEmpty
            ? (linkedInfo.first['projectNumber'] as String? ?? '')
            : '';
        final buildingSection = linkedInfo.isNotEmpty
            ? (linkedInfo.first['buildingSection'] as String? ?? '')
            : '';
        final pos = row['pos'] ?? 0;

        String generated = Door.generateAlias(
            projectNumber: projectNumber,
            buildingSection: buildingSection,
            pos: pos,
            floor: floor,
            doorNumber: doorNumber);
        if (generated.isEmpty) generated = 'DOOR-$id';

        String uniqueAlias = generated;
        int suffix = 1;
        while (true) {
          final existing = await db.query('doors',
              columns: ['id'],
              where: 'doorAlias = ?',
              whereArgs: [uniqueAlias]);
          if (existing.isEmpty) break;
          final suffixStr = '-$suffix';
          final maxBaseLen = 12 - suffixStr.length;
          final base = generated.length > maxBaseLen
              ? generated.substring(0, maxBaseLen)
              : generated;
          uniqueAlias = '$base$suffixStr';
          suffix++;
        }

        await db.update('doors', {'doorAlias': uniqueAlias},
            where: 'id = ?', whereArgs: [id]);
        repairedAliasesCount++;
      }
      logs.add(
          'Repariert: $repairedAliasesCount fehlende Tür-Aliase neu generiert.');
    }

    // 4. Reconcile mismatched door aliases and merge duplicate doors caused by historical customer misspellings
    final allInspections = await db.query('inspections', columns: [
      'inspectionId',
      'clientName',
      'objectAddress',
      'projectNumber',
      'buildingSection'
    ]);
    int mergedDoorsCount = 0;
    int updatedAliasesCount = 0;

    for (final insp in allInspections) {
      final inspId = insp['inspectionId'] as int;
      final projectNumber = insp['projectNumber'] as String? ?? '';
      final buildingSection = insp['buildingSection'] as String? ?? '';

      final linkedDoors = await db.rawQuery('''
        SELECT d.* 
        FROM doors d
        INNER JOIN inspection_doors id ON d.id = id.doorId
        WHERE id.inspectionId = ?
      ''', [inspId]);

      for (final doorRow in linkedDoors) {
        final doorId = doorRow['id'] as int;
        // Skip doors linked to multiple inspections with differing projectNumber/buildingSection
        // so reconciliation never mutates/merges doors across distinct sections.
        final distinctScopes = await db.rawQuery('''
          SELECT DISTINCT LOWER(TRIM(COALESCE(i.projectNumber, ''))) || '|' ||
                          LOWER(TRIM(COALESCE(i.buildingSection, ''))) AS scopeKey
          FROM inspection_doors id2
          INNER JOIN inspections i ON id2.inspectionId = i.inspectionId
          WHERE id2.doorId = ?
        ''', [doorId]);
        if (distinctScopes.length > 1) continue;

        final doorNumber = doorRow['doorNumber'] as String? ?? '';
        final floor = doorRow['floor'] as String? ?? '';
        final pos = doorRow['pos'] ?? 0;
        final oldAlias = (doorRow['doorAlias'] as String? ?? '').trim();
        final provAlias = (doorRow['provisionalAlias'] as String? ?? '').trim();

        // Never overwrite a scanned physical barcode that differs from provisionalAlias
        if (oldAlias.isNotEmpty &&
            provAlias.isNotEmpty &&
            oldAlias != provAlias) {
          continue;
        }

        final newAlias = Door.generateAlias(
            projectNumber: projectNumber,
            buildingSection: buildingSection,
            pos: pos,
            floor: floor,
            doorNumber: doorNumber);
        if (newAlias.isEmpty || newAlias == oldAlias) continue;

        // Check for collision with another door
        final collision = await db.query(
          'doors',
          columns: ['id'],
          where: 'doorAlias = ? AND id != ?',
          whereArgs: [newAlias, doorId],
          limit: 1,
        );

        if (collision.isNotEmpty) {
          final targetId = collision.first['id'] as int;
          await mergeDuplicateDoors(
              targetDoorId: targetId, duplicateDoorId: doorId);
          mergedDoorsCount++;
        } else {
          await db.update(
              'doors',
              {
                'doorAlias': newAlias,
                'provisionalAlias': newAlias,
              },
              where: 'id = ?',
              whereArgs: [doorId]);
          updatedAliasesCount++;
        }
      }
    }

    if (mergedDoorsCount > 0) {
      logs.add(
          'Zusammengeführt: $mergedDoorsCount doppelte Türen durch Kundenkorrektur bereinigt.');
    }
    if (updatedAliasesCount > 0) {
      logs.add(
          'Aktualisiert: $updatedAliasesCount Tür-Aliase an neue Kundendaten angepasst.');
    }

    // Counts
    final totalInspections = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM inspections')) ??
        0;
    final totalDoors = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM doors')) ??
        0;
    final totalJunctions = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM inspection_doors')) ??
        0;
    final totalErrors = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM inspection_door_errors')) ??
        0;

    if (logs.isEmpty) {
      logs.add(
          'Datenbank ist zu 100% konsistent und gesund. Keine Fehler gefunden.');
    }

    return IntegrityReport(
      totalInspections: totalInspections,
      totalDoors: totalDoors,
      totalJunctions: totalJunctions,
      totalErrors: totalErrors,
      orphanedJunctionsRemoved: orphanedJunctions,
      orphanedErrorsRemoved: orphanedErrors,
      missingAliasesRepaired: repairedAliasesCount,
      repairLogs: logs,
      timestamp: DateTime.now(),
    );
  }

  static String _normalizeDate(dynamic val) {
    if (val == null) return '';
    final str = val.toString().trim();
    if (str.isEmpty) return '';
    if (str.contains('T')) {
      return str.split('T')[0];
    }
    if (str.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(str)) {
      return str.substring(0, 10);
    }
    return str;
  }

  static Future<int> insertInspection(
      Map<String, dynamic> inspectionData) async {
    final db = await getDb();
    final data = Map<String, dynamic>.from(inspectionData);
    data.remove('doorCount');
    data.remove('windowCount');
    data.remove('rwaCount');
    if (data.containsKey('date') && data['date'] != null) {
      data['date'] = _normalizeDate(data['date']);
    }
    if (data.containsKey('repairDate') && data['repairDate'] != null) {
      data['repairDate'] = _normalizeDate(data['repairDate']);
    }
    if (data.containsKey('buildingSection')) {
      data['buildingSection'] =
          BuildingSectionHelper.normalize(data['buildingSection']?.toString());
    } else {
      data['buildingSection'] = '';
    }
    return await db.insert(
      'inspections',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Finds an existing inspection matching [jobNumber] (case-insensitive, trimmed),
  /// optionally scoped by [buildingSection] and [assetType].
  static Future<Map<String, dynamic>?> findInspectionByJobNumber(
    String jobNumber, {
    String? buildingSection,
    String? assetType,
  }) async {
    final cleanJob = jobNumber.trim();
    if (cleanJob.isEmpty) return null;
    final db = await getDb();

    final whereParts = <String>['LOWER(TRIM(jobNumber)) = LOWER(?)'];
    final whereArgs = <dynamic>[cleanJob];

    if (buildingSection != null) {
      final cleanSec = BuildingSectionHelper.normalize(buildingSection);
      whereParts.add("LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?)");
      whereArgs.add(cleanSec);
    }
    if (assetType != null && assetType.trim().isNotEmpty) {
      whereParts.add("LOWER(COALESCE(assetType, 'door')) = LOWER(?)");
      whereArgs.add(assetType.trim());
    }

    final existing = await db.query(
      'inspections',
      where: whereParts.join(' AND '),
      whereArgs: whereArgs,
      limit: 1,
    );
    return existing.isNotEmpty ? existing.first : null;
  }

  /// Checks if an inspection matching (jobNumber, buildingSection, assetType) or
  /// (clientName, objectAddress, buildingSection, date, assetType) already exists.
  static Future<int?> findExistingInspectionId(
      Map<String, dynamic> inspectionData) async {
    final db = await getDb();
    final jobNumber = (inspectionData['jobNumber'] ?? '').toString().trim();
    final clientName = (inspectionData['clientName'] ?? '').toString().trim();
    final objectAddress =
        (inspectionData['objectAddress'] ?? '').toString().trim();
    final date = (inspectionData['date'] ?? '').toString().trim();
    final assetType =
        (inspectionData['assetType'] ?? 'door').toString().trim().toLowerCase();
    final buildingSection = BuildingSectionHelper.normalize(
        inspectionData['buildingSection']?.toString());

    List<Map<String, dynamic>> existing = [];
    if (jobNumber.isNotEmpty) {
      existing = await db.query(
        'inspections',
        columns: ['inspectionId'],
        where:
            "LOWER(TRIM(jobNumber)) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND LOWER(COALESCE(assetType, 'door')) = ?",
        whereArgs: [jobNumber, buildingSection, assetType],
        limit: 1,
      );
    }
    if (existing.isEmpty &&
        clientName.isNotEmpty &&
        objectAddress.isNotEmpty &&
        date.isNotEmpty) {
      existing = await db.query(
        'inspections',
        columns: ['inspectionId'],
        where:
            "LOWER(clientName) = LOWER(?) AND LOWER(objectAddress) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND date = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
        whereArgs: [
          clientName,
          objectAddress,
          buildingSection,
          date,
          assetType,
        ],
        limit: 1,
      );
    }

    if (existing.isNotEmpty) {
      return existing.first['inspectionId'] as int;
    }
    return null;
  }

  /// Fetches an existing inspection by (jobNumber, buildingSection, assetType) or
  /// (clientName, objectAddress, buildingSection, date, assetType), or inserts a
  /// new one if none exists to prevent duplicate inspection creation.
  static Future<int> getOrInsertInspection(
      Map<String, dynamic> inspectionData) async {
    final existingId = await findExistingInspectionId(inspectionData);
    if (existingId != null) {
      final updateData = Map<String, dynamic>.from(inspectionData);
      updateData['inspectionId'] = existingId;
      await updateInspection(updateData);
      return existingId;
    }

    return await insertInspection(inspectionData);
  }

  /// Returns distinct non-empty buildingSection values previously recorded for [projectNumber].
  static Future<List<String>> getExistingBuildingSectionsForProject(
      String projectNumber) async {
    final cleanProj = projectNumber.trim();
    if (cleanProj.isEmpty) return [];
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT DISTINCT TRIM(buildingSection) as sec
      FROM inspections
      WHERE LOWER(TRIM(projectNumber)) = LOWER(?)
        AND TRIM(COALESCE(buildingSection, '')) != ''
      ORDER BY sec ASC
    ''', [cleanProj]);
    return rows
        .map((r) => (r['sec'] ?? '').toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Checks if a job number already exists in the inspections table,
  /// optionally scoped by [buildingSection] and [assetType].
  static Future<bool> isJobNumberExists(
    String jobNumber, {
    String? buildingSection,
    String? assetType,
  }) async {
    final cleanJob = jobNumber.trim();
    if (cleanJob.isEmpty) return false;
    final db = await getDb();

    final whereParts = <String>['LOWER(TRIM(jobNumber)) = LOWER(?)'];
    final whereArgs = <dynamic>[cleanJob];

    if (buildingSection != null) {
      final cleanSec = BuildingSectionHelper.normalize(buildingSection);
      whereParts.add("LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?)");
      whereArgs.add(cleanSec);
    }
    if (assetType != null && assetType.trim().isNotEmpty) {
      whereParts.add("LOWER(COALESCE(assetType, 'door')) = LOWER(?)");
      whereArgs.add(assetType.trim());
    }

    final result = await db.query(
      'inspections',
      where: whereParts.join(' AND '),
      whereArgs: whereArgs,
      limit: 1,
    );
    return result.isNotEmpty;
  }

  /// Creates a new Auftrag ("Wartung" or "Reparatur") based on a previous event.
  ///
  /// - The new event must have a new, unique job number (cannot already exist in DB).
  /// - The date of the new event cannot be earlier than the previous event's date.
  /// - Door technical specifications are passed over.
  /// - Open errors ("Offen" / "Open") are passed to the new event with their notes preserved.
  /// - Solved errors ("gelöst" / "Resolved") are NOT passed to the new event, and their notes are cleared.
  ///
  /// If no previous event exists, creates a blank Auftrag template.
  static Future<int> createAuftragFromLatestInspection({
    required String projectNumber,
    required String objectAddress,
    required String clientName,
    required String jobNumber,
    required DateTime date,
    String buildingSection = '',
    String orderType = 'Wartung', // 'Wartung' or 'Reparatur'
    String assetType = 'door', // 'door', 'window', 'rwa', 'gate'
    DateTime? repairDate,
    String contactPerson = '',
    String inspectorName = '',
    bool cloneDoors = true,
    int? sourceInspectionId,
  }) async {
    final db = await getDb();
    final cleanProj = projectNumber.trim();
    final cleanAddr = objectAddress.trim();
    final cleanClient = clientName.trim();
    final cleanJob = jobNumber.trim();
    final cleanSection = BuildingSectionHelper.normalize(buildingSection);
    final cleanAssetType = assetType.trim().toLowerCase();

    if (cleanJob.isEmpty) {
      throw ArgumentError('Bitte eine Auftragsnummer eingeben.');
    }

    // 1. Validate composite uniqueness: (jobNumber, buildingSection, assetType)
    final existingJobs = await db.query(
      'inspections',
      where:
          "LOWER(TRIM(jobNumber)) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND LOWER(COALESCE(assetType, 'door')) = ?",
      whereArgs: [cleanJob, cleanSection, cleanAssetType],
      limit: 1,
    );
    if (existingJobs.isNotEmpty) {
      final sectionInfo =
          cleanSection.isNotEmpty ? ' (Bereich "$cleanSection")' : '';
      throw ArgumentError(
          'Ein Auftrag mit der Auftragsnummer "$cleanJob"$sectionInfo existiert bereits. Bitte einen anderen Gebäudeteil oder eine neue Nummer angeben.');
    }

    // 2. Locate the base previous inspection/event for this project/section
    Map<String, dynamic>? baseInspection;
    if (sourceInspectionId != null) {
      final found = await db.query(
        'inspections',
        where: 'inspectionId = ?',
        whereArgs: [sourceInspectionId],
        limit: 1,
      );
      if (found.isNotEmpty) baseInspection = found.first;
    }
    if (baseInspection == null && cleanProj.isNotEmpty) {
      // First look for exact match on (projectNumber, buildingSection, assetType)
      final foundSection = await db.query(
        'inspections',
        where:
            "projectNumber = ? AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND LOWER(COALESCE(assetType, 'door')) = ?",
        whereArgs: [cleanProj, cleanSection, cleanAssetType],
        orderBy: "COALESCE(repairDate, date) DESC, inspectionId DESC",
        limit: 1,
      );
      if (foundSection.isNotEmpty) {
        baseInspection = foundSection.first;
      } else if (cleanSection.isEmpty) {
        final found = await db.query(
          'inspections',
          where: "projectNumber = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
          whereArgs: [cleanProj, cleanAssetType],
          orderBy: "COALESCE(repairDate, date) DESC, inspectionId DESC",
          limit: 1,
        );
        if (found.isNotEmpty) baseInspection = found.first;
      }
    }
    if (baseInspection == null && cleanAddr.isNotEmpty) {
      final found = await db.query(
        'inspections',
        where:
            "objectAddress = ? AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND LOWER(COALESCE(assetType, 'door')) = ?",
        whereArgs: [cleanAddr, cleanSection, cleanAssetType],
        orderBy: "COALESCE(repairDate, date) DESC, inspectionId DESC",
        limit: 1,
      );
      if (found.isNotEmpty) baseInspection = found.first;
    }

    // 3. Validate Date Sequencing (subsequent event cannot be earlier than previous event)
    final DateTime newEffectiveDate =
        (orderType == 'Reparatur' && repairDate != null) ? repairDate : date;
    if (baseInspection != null) {
      final String? prevDateStr =
          baseInspection['repairDate']?.toString().trim().isNotEmpty == true
              ? baseInspection['repairDate']?.toString()
              : baseInspection['date']?.toString();
      if (prevDateStr != null && prevDateStr.isNotEmpty) {
        try {
          final prevDate = DateTime.parse(prevDateStr);
          final newDatePure = DateTime(newEffectiveDate.year,
              newEffectiveDate.month, newEffectiveDate.day);
          final prevDatePure =
              DateTime(prevDate.year, prevDate.month, prevDate.day);
          if (newDatePure.isBefore(prevDatePure)) {
            final fNew = DateFormat('dd.MM.yyyy').format(newEffectiveDate);
            final fPrev = DateFormat('dd.MM.yyyy').format(prevDate);
            throw ArgumentError(
                'Das Datum des Folge-Auftrags ($fNew) darf nicht vor dem Datum des vorherigen Auftrags ($fPrev) liegen.');
          }
        } catch (e) {
          if (e is ArgumentError) rethrow;
        }
      }
    }

    final resolvedProj = cleanProj.isNotEmpty
        ? cleanProj
        : (baseInspection != null
            ? (baseInspection['projectNumber']?.toString() ?? '')
            : '');
    final resolvedAddr = cleanAddr.isNotEmpty
        ? cleanAddr
        : (baseInspection != null
            ? (baseInspection['objectAddress']?.toString() ?? '')
            : '');
    final resolvedClient = cleanClient.isNotEmpty
        ? cleanClient
        : (baseInspection != null
            ? (baseInspection['clientName']?.toString() ?? '')
            : '');

    // 4. Create the new inspection record
    final resolvedSection = cleanSection.isNotEmpty
        ? cleanSection
        : (baseInspection != null
            ? BuildingSectionHelper.normalize(
                baseInspection['buildingSection']?.toString())
            : '');
    final inspectionData = {
      'projectNumber': resolvedProj,
      'objectAddress': resolvedAddr,
      'clientName': resolvedClient,
      'jobNumber': cleanJob,
      'buildingSection': resolvedSection,
      'date': _normalizeDate(date),
      'contactPerson': contactPerson.trim().isNotEmpty
          ? contactPerson.trim()
          : (baseInspection != null
              ? (baseInspection['contactPerson']?.toString() ?? '')
              : ''),
      'inspectorName': inspectorName.trim().isNotEmpty
          ? inspectorName.trim()
          : (baseInspection != null
              ? (baseInspection['inspectorName']?.toString() ?? '')
              : ''),
      'orderType': orderType,
      'assetType': cleanAssetType,
      'repairDate': orderType == 'Reparatur' && repairDate != null
          ? _normalizeDate(repairDate)
          : null,
      'isLocked': 0,
    };

    final newInspectionId = await insertInspection(inspectionData);

    // 5. Clone doors / windows / RWA systems and propagate open errors
    if (cloneDoors && baseInspection != null) {
      final prevInspId = baseInspection['inspectionId'] as int;
      final bool isWindow = cleanAssetType == 'window';
      final bool isRwa = cleanAssetType == 'rwa';

      if (isRwa) {
        final prevJunctions = await getInspectionRwasByInspectionId(prevInspId);

        bool isResolved(InspectionRwaError e) =>
            ErrorStatusHelper.isResolved(e.resolutionStatus);

        for (final j in prevJunctions) {
          final rwaSystemId = j['rwaSystemId'] as int;
          final prevJunctionId = j['id'] as int;
          final rwaErrors = await getInspectionRwaErrors(prevJunctionId);
          final openErrors = rwaErrors.where((e) => !isResolved(e)).toList();
          final prevSettings = await getRwaInspectionSettings(prevJunctionId);

          final String rwaNote =
              openErrors.isNotEmpty ? (j['notes']?.toString() ?? '') : '';

          final newJunctionId = await insertInspectionRwa({
            'inspectionId': newInspectionId,
            'rwaSystemId': rwaSystemId,
            'status': 'Pending',
            'notes': rwaNote,
            'attachments': null,
          });

          if (prevSettings.isNotEmpty) {
            final clonedSettings = prevSettings
                .map((s) => RwaInspectionSetting(
                      inspectionRwaId: newJunctionId,
                      settingName: s.settingName,
                      result: orderType == 'Reparatur' ? s.result : '',
                      rawResult: orderType == 'Reparatur' ? s.rawResult : '',
                      annotation: orderType == 'Reparatur' ? s.annotation : '',
                    ))
                .toList();
            await saveRwaInspectionSettings(newJunctionId, clonedSettings);
          }

          for (final err in openErrors) {
            await insertInspectionRwaError(InspectionRwaError(
              id: null,
              inspectionRwaId: newJunctionId,
              settingName: err.settingName,
              errorId: err.errorId,
              errorCode: err.errorCode,
              quantity: err.quantity,
              severity: err.severity,
              notes: err.notes,
              resolutionStatus: 'Open',
              attachments: err.attachments,
            ));
          }
        }
      } else if (isWindow) {
        final prevJunctions =
            await getInspectionWindowsByInspectionId(prevInspId);

        bool isResolved(dynamic e) {
          final res = (e is InspectionWindowError
              ? e.resolutionStatus
              : e['resolutionStatus']?.toString() ?? 'open');
          return ErrorStatusHelper.isResolved(res);
        }

        for (final j in prevJunctions) {
          final windowId = j['windowId'] as int;
          final prevJunctionId = j['id'] as int;
          final winErrors = await getInspectionWindowErrors(prevJunctionId);
          final openErrors = winErrors.where((e) => !isResolved(e)).toList();

          String winNote = '';
          if (openErrors.isNotEmpty) {
            winNote = j['notes']?.toString() ?? '';
          }

          final newJunctionId = await insertInspectionWindow({
            'inspectionId': newInspectionId,
            'windowId': windowId,
            'status': 'Pending',
            'notes': winNote,
            'attachments': null,
          });

          // Pass open errors to the new event; solved errors are omitted
          for (final err in openErrors) {
            final errorObj = InspectionWindowError(
              id: null,
              inspectionWindowId: newJunctionId,
              errorId: err.errorId,
              errorCode: err.errorCode,
              quantity: err.quantity,
              severity: err.severity,
              notes: err.notes,
              resolutionStatus: 'Open',
              attachments: err.attachments,
            );
            await insertInspectionWindowError(errorObj);
          }
        }
      } else {
        final prevJunctions =
            await getInspectionDoorsByInspectionId(prevInspId);
        final prevJunctionIds =
            prevJunctions.map((j) => j['id'] as int).toList();
        final prevErrors = await getErrorsForInspectionDoorIds(prevJunctionIds);

        bool isResolved(Map<String, dynamic> e) {
          return ErrorStatusHelper.isResolved(
              e['resolutionStatus']?.toString());
        }

        for (final j in prevJunctions) {
          final doorId = j['doorId'] as int;
          final prevJunctionId = j['id'] as int;
          final doorErrors = prevErrors
              .where((e) => e['inspectionDoorId'] == prevJunctionId)
              .toList();

          final openErrors = doorErrors.where((e) => !isResolved(e)).toList();

          // Open error notes and door notes of the open error remain,
          // but notes of resolved/gelöst errors are cleared.
          String doorNote = '';
          if (openErrors.isNotEmpty) {
            doorNote = j['notes']?.toString() ?? '';
          }

          final newJunctionId = await insertInspectionDoor({
            'inspectionId': newInspectionId,
            'doorId': doorId,
            'status': 'Pending',
            'notes': doorNote,
            'attachments': null,
          });

          // Pass open errors to the new event; solved errors are omitted
          for (final err in openErrors) {
            final errorObj = InspectionDoorError(
              id: null,
              inspectionDoorId: newJunctionId,
              errorId: err['errorId'] as int?,
              errorCode: err['errorCode']?.toString() ?? '',
              quantity: (err['quantity'] as num?)?.toInt() ?? 1,
              severity: err['severity']?.toString() ?? 'medium',
              notes: err['notes']?.toString() ?? '',
              resolutionStatus: 'Open',
              attachments: err['attachments']?.toString() ?? '',
            );
            await insertInspectionDoorError(errorObj);
          }
        }
      }
    }

    return newInspectionId;
  }

  /// Consolidates separate phase records (Wartung & Reparatur) for the same jobNumber into a single "Erledigt" Auftrag.
  /// Merges inspection records, preserves both inspection date and repairDate, and repoints junctions & door history.
  static Future<int?> consolidateJobToErledigt({
    required String jobNumber,
    String? projectNumber,
    String? buildingSection,
    String? assetType,
    int? preferredPrimaryId,
    bool allowLockedCompanionDeletion = false,
    DatabaseExecutor? executor,
  }) async {
    final cleanJob = jobNumber.trim();
    if (cleanJob.isEmpty) return null;

    Future<int?> runConsolidation(DatabaseExecutor dbExec) async {
      String whereClause = 'LOWER(TRIM(jobNumber)) = LOWER(?)';
      List<dynamic> whereArgs = [cleanJob];
      if (projectNumber != null && projectNumber.trim().isNotEmpty) {
        whereClause += ' AND projectNumber = ?';
        whereArgs.add(projectNumber.trim());
      }
      if (buildingSection != null) {
        final cleanSec = BuildingSectionHelper.normalize(buildingSection);
        whereClause +=
            " AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?)";
        whereArgs.add(cleanSec);
      }
      if (assetType != null && assetType.trim().isNotEmpty) {
        whereClause += " AND LOWER(COALESCE(assetType, 'door')) = LOWER(?)";
        whereArgs.add(assetType.trim());
      }

      final rawInspections = await dbExec.query(
        'inspections',
        where: whereClause,
        whereArgs: whereArgs,
        orderBy:
            "CASE WHEN orderType = 'Reparatur' THEN 1 WHEN orderType = 'Wartung' THEN 2 ELSE 3 END ASC, date DESC",
      );

      if (rawInspections.isEmpty) return null;

      // Reorder so preferredPrimaryId (e.g. from EditInspectionDialog) is retained as primary
      final inspections = List<Map<String, dynamic>>.from(rawInspections);
      if (preferredPrimaryId != null) {
        final prefIdx = inspections
            .indexWhere((r) => r['inspectionId'] == preferredPrimaryId);
        if (prefIdx > 0) {
          final pref = inspections.removeAt(prefIdx);
          inspections.insert(0, pref);
        }
      }

      final primary = inspections.first;
      final int primaryId = primary['inspectionId'] as int;

      // Extract best dates and metadata (preserving Craftnote sync status & buildingSection)
      String? bestRepairDate = primary['repairDate']?.toString();
      String? bestInspectionDate = primary['date']?.toString();
      String? bestInspector = primary['inspectorName']?.toString();
      String? bestClient = primary['clientName']?.toString();
      String? bestAddress = primary['objectAddress']?.toString();
      String? bestContact = primary['contactPerson']?.toString();
      String bestSection = BuildingSectionHelper.normalize(
          primary['buildingSection']?.toString());
      String bestCraftnoteStatus =
          (primary['craftnoteSyncStatus'] ?? 'none').toString();
      String? bestCraftnoteLastSync =
          primary['craftnoteLastSyncTime']?.toString();
      String? bestCraftnoteProjectId =
          primary['craftnoteProjectId']?.toString();
      String? bestCraftnoteFileId = primary['craftnoteFileId']?.toString();

      for (final insp in inspections) {
        final rDate = insp['repairDate']?.toString();
        if (bestRepairDate == null || bestRepairDate.isEmpty) {
          if (rDate != null && rDate.isNotEmpty) bestRepairDate = rDate;
        }
        final iDate = insp['date']?.toString();
        if (bestInspectionDate == null || bestInspectionDate.isEmpty) {
          if (iDate != null && iDate.isNotEmpty) bestInspectionDate = iDate;
        }
        final inspName = insp['inspectorName']?.toString();
        if (bestInspector == null || bestInspector.isEmpty) {
          if (inspName != null && inspName.isNotEmpty) bestInspector = inspName;
        }
        final cl = insp['clientName']?.toString();
        if ((bestClient == null || bestClient.trim().isEmpty) &&
            cl != null &&
            cl.trim().isNotEmpty) {
          bestClient = cl;
        }
        final addr = insp['objectAddress']?.toString();
        if ((bestAddress == null || bestAddress.trim().isEmpty) &&
            addr != null &&
            addr.trim().isNotEmpty) {
          bestAddress = addr;
        }
        final cont = insp['contactPerson']?.toString();
        if ((bestContact == null || bestContact.trim().isEmpty) &&
            cont != null &&
            cont.trim().isNotEmpty) {
          bestContact = cont;
        }
        final sec = BuildingSectionHelper.normalize(
            insp['buildingSection']?.toString());
        if (bestSection.isEmpty && sec.isNotEmpty) {
          bestSection = sec;
        }
        final cnStatus =
            (insp['craftnoteSyncStatus'] ?? 'none').toString().toLowerCase();
        if ((cnStatus == 'synced' || cnStatus == 'uploaded') &&
            bestCraftnoteStatus != 'synced') {
          bestCraftnoteStatus = 'synced';
          bestCraftnoteLastSync = insp['craftnoteLastSyncTime']?.toString() ??
              bestCraftnoteLastSync;
          bestCraftnoteProjectId =
              insp['craftnoteProjectId']?.toString() ?? bestCraftnoteProjectId;
          bestCraftnoteFileId =
              insp['craftnoteFileId']?.toString() ?? bestCraftnoteFileId;
        }
      }

      final bool hadReparatur = inspections.any((i) =>
          i['orderType'] == 'Reparatur' ||
          (i['repairDate'] != null &&
              i['repairDate'].toString().trim().isNotEmpty));
      if (!hadReparatur) {
        bestRepairDate = null;
      }

      // Update primary inspection to 'Erledigt'
      await dbExec.update(
        'inspections',
        {
          'orderType': 'Erledigt',
          'repairDate': bestRepairDate,
          'date': bestInspectionDate,
          'inspectorName': bestInspector,
          'clientName': bestClient,
          'objectAddress': bestAddress,
          'contactPerson': bestContact,
          'buildingSection': bestSection,
          'craftnoteSyncStatus': bestCraftnoteStatus,
          if (bestCraftnoteLastSync != null)
            'craftnoteLastSyncTime': bestCraftnoteLastSync,
          if (bestCraftnoteProjectId != null)
            'craftnoteProjectId': bestCraftnoteProjectId,
          if (bestCraftnoteFileId != null)
            'craftnoteFileId': bestCraftnoteFileId,
        },
        where: 'inspectionId = ?',
        whereArgs: [primaryId],
      );

      // Repoint junctions from companion inspections to primaryId and remove duplicates
      for (int i = 1; i < inspections.length; i++) {
        final companion = inspections[i];
        final companionId = companion['inspectionId'] as int;
        if (!allowLockedCompanionDeletion &&
            InspectionYearUtils.isInspectionLocked(
                companion['isLocked'], companion['date'])) {
          // Preserve locked historical companion inspection (Revisionssicherheit)
          continue;
        }

        // 1. Repoint Door junctions & errors
        final companionJunctions = await dbExec.query(
          'inspection_doors',
          where: 'inspectionId = ?',
          whereArgs: [companionId],
        );

        for (final cJunc in companionJunctions) {
          final cJuncId = cJunc['id'] as int;
          final cDoorId = cJunc['doorId'] as int;

          // Check if primary already has junction for this door
          final existingPrimaryJunc = await dbExec.query(
            'inspection_doors',
            where: 'inspectionId = ? AND doorId = ?',
            whereArgs: [primaryId, cDoorId],
            limit: 1,
          );

          if (existingPrimaryJunc.isNotEmpty) {
            // Primary (latest imported inspection state) already contains the authoritative error state for this door.
            // Delete companion errors for this companion junction to avoid duplicate "Open" vs "Resolved" error entries.
            await dbExec.delete(
              'inspection_door_errors',
              where: 'inspectionDoorId = ?',
              whereArgs: [cJuncId],
            );
            await dbExec.delete('inspection_doors',
                where: 'id = ?', whereArgs: [cJuncId]);
          } else {
            // Move junction to primary if door only existed in companion inspection
            await dbExec.update(
              'inspection_doors',
              {'inspectionId': primaryId},
              where: 'id = ?',
              whereArgs: [cJuncId],
            );
          }
        }

        // 2. Repoint Window junctions & errors
        final companionWindowJunctions = await dbExec.query(
          'inspection_windows',
          where: 'inspectionId = ?',
          whereArgs: [companionId],
        );
        for (final cWJunc in companionWindowJunctions) {
          final cWJuncId = cWJunc['id'] as int;
          final cWinId = cWJunc['windowId'] as int;
          final existingPrimaryWJunc = await dbExec.query(
            'inspection_windows',
            where: 'inspectionId = ? AND windowId = ?',
            whereArgs: [primaryId, cWinId],
            limit: 1,
          );
          if (existingPrimaryWJunc.isNotEmpty) {
            await dbExec.delete(
              'inspection_window_errors',
              where: 'inspectionWindowId = ?',
              whereArgs: [cWJuncId],
            );
            await dbExec.delete('inspection_windows',
                where: 'id = ?', whereArgs: [cWJuncId]);
          } else {
            await dbExec.update(
              'inspection_windows',
              {'inspectionId': primaryId},
              where: 'id = ?',
              whereArgs: [cWJuncId],
            );
          }
        }

        // 3. Repoint RWA junctions, checklist settings & errors
        final companionRwaJunctions = await dbExec.query(
          'inspection_rwa',
          where: 'inspectionId = ?',
          whereArgs: [companionId],
        );
        for (final cRJunc in companionRwaJunctions) {
          final cRJuncId = cRJunc['id'] as int;
          final cRwaId = cRJunc['rwaSystemId'] as int;
          final existingPrimaryRJunc = await dbExec.query(
            'inspection_rwa',
            where: 'inspectionId = ? AND rwaSystemId = ?',
            whereArgs: [primaryId, cRwaId],
            limit: 1,
          );
          if (existingPrimaryRJunc.isNotEmpty) {
            await dbExec.delete(
              'inspection_rwa_errors',
              where: 'inspectionRwaId = ?',
              whereArgs: [cRJuncId],
            );
            await dbExec.delete(
              'inspection_rwa_settings',
              where: 'inspectionRwaId = ?',
              whereArgs: [cRJuncId],
            );
            await dbExec.delete('inspection_rwa',
                where: 'id = ?', whereArgs: [cRJuncId]);
          } else {
            await dbExec.update(
              'inspection_rwa',
              {'inspectionId': primaryId},
              where: 'id = ?',
              whereArgs: [cRJuncId],
            );
          }
        }

        // Delete companion inspection row
        await dbExec.delete('inspections',
            where: 'inspectionId = ?', whereArgs: [companionId]);
      }

      // Ensure primaryId has no duplicate junctions for the same doorId
      final primaryJunctions = await dbExec.query(
        'inspection_doors',
        where: 'inspectionId = ?',
        whereArgs: [primaryId],
        orderBy: 'id ASC',
      );
      final Set<int> seenDoorIds = {};
      for (final pJunc in primaryJunctions) {
        final pJuncId = pJunc['id'] as int;
        final pDoorId = pJunc['doorId'] as int;
        if (seenDoorIds.contains(pDoorId)) {
          // Duplicate junction on primary, delete extra junction and its errors
          await dbExec.delete('inspection_door_errors',
              where: 'inspectionDoorId = ?', whereArgs: [pJuncId]);
          await dbExec.delete('inspection_doors',
              where: 'id = ?', whereArgs: [pJuncId]);
        } else {
          seenDoorIds.add(pDoorId);
        }
      }

      // Ensure primaryId has no duplicate junctions for the same windowId
      final primaryWindowJunctions = await dbExec.query(
        'inspection_windows',
        where: 'inspectionId = ?',
        whereArgs: [primaryId],
        orderBy: 'id ASC',
      );
      final Set<int> seenWindowIds = {};
      for (final pWJunc in primaryWindowJunctions) {
        final pWJuncId = pWJunc['id'] as int;
        final pWinId = pWJunc['windowId'] as int;
        if (seenWindowIds.contains(pWinId)) {
          await dbExec.delete('inspection_window_errors',
              where: 'inspectionWindowId = ?', whereArgs: [pWJuncId]);
          await dbExec.delete('inspection_windows',
              where: 'id = ?', whereArgs: [pWJuncId]);
        } else {
          seenWindowIds.add(pWinId);
        }
      }

      // Ensure primaryId has no duplicate junctions for the same rwaSystemId
      final primaryRwaJunctions = await dbExec.query(
        'inspection_rwa',
        where: 'inspectionId = ?',
        whereArgs: [primaryId],
        orderBy: 'id ASC',
      );
      final Set<int> seenRwaIds = {};
      for (final pRJunc in primaryRwaJunctions) {
        final pRJuncId = pRJunc['id'] as int;
        final pRwaId = pRJunc['rwaSystemId'] as int;
        if (seenRwaIds.contains(pRwaId)) {
          await dbExec.delete('inspection_rwa_errors',
              where: 'inspectionRwaId = ?', whereArgs: [pRJuncId]);
          await dbExec.delete('inspection_rwa_settings',
              where: 'inspectionRwaId = ?', whereArgs: [pRJuncId]);
          await dbExec
              .delete('inspection_rwa', where: 'id = ?', whereArgs: [pRJuncId]);
        } else {
          seenRwaIds.add(pRwaId);
        }
      }

      return primaryId;
    }

    if (executor != null) {
      return await runConsolidation(executor);
    } else {
      final db = await getDb();
      return await db.transaction((txn) async => await runConsolidation(txn));
    }
  }

  static Future<Map<String, dynamic>?> getInspectionById(
      int inspectionId) async {
    final db = await getDb();
    final maps = await db.query(
      'inspections',
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return maps.first;
  }

  static Future<void> updateInspection(
      Map<String, dynamic> inspectionData) async {
    final db = await getDb();
    final id = inspectionData['inspectionId'];
    if (id == null) return;

    // Fetch existing inspection data before updating to check if alias-driving metadata changed
    final existingRows = await db.query(
      'inspections',
      columns: ['clientName', 'objectAddress', 'projectNumber', 'buildingSection'],
      where: 'inspectionId = ?',
      whereArgs: [id],
      limit: 1,
    );

    final String oldClient = existingRows.isNotEmpty
        ? (existingRows.first['clientName'] as String? ?? '')
        : '';
    final String oldAddress = existingRows.isNotEmpty
        ? (existingRows.first['objectAddress'] as String? ?? '')
        : '';
    final String oldProject = existingRows.isNotEmpty
        ? (existingRows.first['projectNumber'] as String? ?? '').trim()
        : '';
    final String oldSection = existingRows.isNotEmpty
        ? BuildingSectionHelper.normalize(
            existingRows.first['buildingSection']?.toString())
        : '';

    final data = Map<String, dynamic>.from(inspectionData);
    data.remove('doorCount');
    data.remove('windowCount');
    data.remove('rwaCount');
    if (data.containsKey('date') && data['date'] != null) {
      data['date'] = _normalizeDate(data['date']);
    }
    if (data.containsKey('repairDate') && data['repairDate'] != null) {
      data['repairDate'] = _normalizeDate(data['repairDate']);
    }
    if (data.containsKey('buildingSection')) {
      data['buildingSection'] =
          BuildingSectionHelper.normalize(data['buildingSection']?.toString());
    }

    await db.update(
      'inspections',
      data,
      where: 'inspectionId = ?',
      whereArgs: [id],
    );

    final String newClient =
        inspectionData['clientName']?.toString().trim() ?? oldClient;
    final String newAddress =
        inspectionData['objectAddress']?.toString().trim() ?? oldAddress;
    final String newProject =
        inspectionData['projectNumber']?.toString().trim() ?? oldProject;
    final String newSection = inspectionData.containsKey('buildingSection')
        ? BuildingSectionHelper.normalize(
            inspectionData['buildingSection']?.toString())
        : oldSection;

    // Refresh provisional/generated aliases across Doors, Windows, and RWA
    if (newClient != oldClient ||
        newAddress != oldAddress ||
        newProject != oldProject ||
        newSection != oldSection) {
      final int parsedId = (id is int) ? id : int.parse(id.toString());
      await updateDoorAliasesForInspection(
        inspectionId: parsedId,
        newClientName: newClient,
        newObjectAddress: newAddress,
      );
      await updateWindowAliasesForInspection(
        inspectionId: parsedId,
        newProjectNumber: newProject,
        newBuildingSection: newSection,
      );
      await updateRwaAliasesForInspection(
        inspectionId: parsedId,
        newProjectNumber: newProject,
        newObjectAddress: newAddress,
        newBuildingSection: newSection,
      );
    }
  }

  /// Refreshes generated window aliases for an inspection when projectNumber/buildingSection changes
  /// (preserving scanned physical barcodes where windowAlias != provisionalAlias).
  static Future<void> updateWindowAliasesForInspection({
    required int inspectionId,
    required String newProjectNumber,
    required String newBuildingSection,
  }) async {
    final db = await getDb();
    final linkedWindows = await db.rawQuery('''
      SELECT w.* FROM windows w
      INNER JOIN inspection_windows iw ON w.id = iw.windowId
      WHERE iw.inspectionId = ?
    ''', [inspectionId]);
    for (final row in linkedWindows) {
      final w = Window.fromMap(row);
      if (w.id == null) continue;
      final oldAlias = (w.windowAlias ?? '').trim();
      final prov = (w.provisionalAlias ?? '').trim();
      if (oldAlias.isNotEmpty && prov.isNotEmpty && oldAlias != prov) continue;
      final newAlias = Window.generateAlias(
        projectNumber: newProjectNumber,
        buildingSection: newBuildingSection,
        windowNumber: w.windowNumber,
      );
      if (newAlias.isEmpty || newAlias == oldAlias) continue;
      final collision = await db.query('windows',
          columns: ['id'],
          where: 'windowAlias = ? AND id != ?',
          whereArgs: [newAlias, w.id],
          limit: 1);
      if (collision.isEmpty) {
        await db.update(
          'windows',
          {'windowAlias': newAlias, 'provisionalAlias': newAlias},
          where: 'id = ?',
          whereArgs: [w.id],
        );
      }
    }
  }

  /// Refreshes RWA projectNumber/objectAddress & generated aliases for an inspection
  /// (preserving scanned physical barcodes where systemAlias != provisionalAlias).
  static Future<void> updateRwaAliasesForInspection({
    required int inspectionId,
    required String newProjectNumber,
    required String newObjectAddress,
    required String newBuildingSection,
  }) async {
    final db = await getDb();
    final linkedRwas = await db.rawQuery('''
      SELECT r.* FROM rwa_systems r
      INNER JOIN inspection_rwa ir ON r.id = ir.rwaSystemId
      WHERE ir.inspectionId = ?
    ''', [inspectionId]);
    for (final row in linkedRwas) {
      final r = RwaSystem.fromMap(row);
      if (r.id == null) continue;
      final updates = <String, dynamic>{
        if (newProjectNumber.isNotEmpty) 'projectNumber': newProjectNumber,
        if (newObjectAddress.isNotEmpty) 'objectAddress': newObjectAddress,
      };
      final oldAlias = (r.systemAlias ?? '').trim();
      final prov = (r.provisionalAlias ?? '').trim();
      final hasPhysical =
          oldAlias.isNotEmpty && prov.isNotEmpty && oldAlias != prov;
      if (!hasPhysical) {
        final newAlias = RwaSystem.generateAlias(
          projectNumber: newProjectNumber,
          objectAddress: newObjectAddress.isNotEmpty
              ? newObjectAddress
              : r.objectAddress,
          building:
              r.building.trim().isNotEmpty ? r.building : newBuildingSection,
          floor: r.floor,
          room: r.room,
        );
        if (newAlias.isNotEmpty && newAlias != oldAlias) {
          final collision = await db.query('rwa_systems',
              columns: ['id'],
              where: 'systemAlias = ? AND id != ?',
              whereArgs: [newAlias, r.id],
              limit: 1);
          if (collision.isEmpty) {
            updates['systemAlias'] = newAlias;
            updates['provisionalAlias'] = newAlias;
          }
        }
      }
      if (updates.isNotEmpty) {
        await db.update('rwa_systems', updates,
            where: 'id = ?', whereArgs: [r.id]);
      }
    }
  }

  /// Updates project number and/or building address across all inspections linked to a project/building anchor.
  /// When projectNumber or objectAddress changes, aliases for Doors, Windows, and RWA are also refreshed.
  static Future<int> updateProjectBuildingData({
    required String currentProjectNumber,
    required String newProjectNumber,
    required String newObjectAddress,
  }) async {
    final db = await getDb();
    final cleanCurrentProj = currentProjectNumber.trim();
    final cleanNewProj = newProjectNumber.trim();
    final cleanNewAddress = newObjectAddress.trim();

    if (cleanCurrentProj.isEmpty) {
      return 0;
    }

    final targetInspections = await db.query(
      'inspections',
      columns: ['inspectionId', 'clientName', 'buildingSection'],
      where: 'projectNumber = ?',
      whereArgs: [cleanCurrentProj],
    );

    int updatedCount = 0;
    for (final insp in targetInspections) {
      final inspId = insp['inspectionId'] as int;
      final clientName = (insp['clientName'] as String? ?? '').trim();
      final section = BuildingSectionHelper.normalize(
          insp['buildingSection']?.toString());
      await db.update(
        'inspections',
        {
          'projectNumber': cleanNewProj,
          'objectAddress': cleanNewAddress,
        },
        where: 'inspectionId = ?',
        whereArgs: [inspId],
      );
      await updateDoorAliasesForInspection(
        inspectionId: inspId,
        newClientName: clientName,
        newObjectAddress: cleanNewAddress,
      );
      await updateWindowAliasesForInspection(
        inspectionId: inspId,
        newProjectNumber: cleanNewProj,
        newBuildingSection: section,
      );
      await updateRwaAliasesForInspection(
        inspectionId: inspId,
        newProjectNumber: cleanNewProj,
        newObjectAddress: cleanNewAddress,
        newBuildingSection: section,
      );
      updatedCount++;
    }
    return updatedCount;
  }

  /// Returns all distinct projects (projectNumber + objectAddress) for Liegenschaft filtering
  static Future<List<Map<String, String>>> getAllMasterProjects() async {
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT DISTINCT projectNumber, objectAddress
      FROM inspections
      WHERE (projectNumber IS NOT NULL AND TRIM(projectNumber) != '')
         OR (objectAddress IS NOT NULL AND TRIM(objectAddress) != '')
      ORDER BY projectNumber ASC, objectAddress ASC
    ''');
    return rows
        .map((r) => {
              'projectNumber': (r['projectNumber'] as String? ?? '').trim(),
              'objectAddress': (r['objectAddress'] as String? ?? '').trim(),
            })
        .toList();
  }

  /// Updates doorAliases for all doors linked to an inspection when customer or address changes.
  /// If alias generation causes a collision with an existing door in the DB, it merges the duplicate doors.
  static Future<void> updateDoorAliasesForInspection({
    required int inspectionId,
    required String newClientName,
    required String newObjectAddress,
  }) async {
    final db = await getDb();

    final inspRows = await db.query('inspections',
        columns: ['projectNumber', 'buildingSection'],
        where: 'inspectionId = ?',
        whereArgs: [inspectionId]);
    final projectNumber = inspRows.isNotEmpty
        ? (inspRows.first['projectNumber'] as String? ?? '')
        : '';
    final buildingSection = inspRows.isNotEmpty
        ? BuildingSectionHelper.normalize(
            inspRows.first['buildingSection']?.toString())
        : '';

    final List<Map<String, dynamic>> linkedDoors = await db.rawQuery('''
      SELECT d.* 
      FROM doors d
      INNER JOIN inspection_doors id ON d.id = id.doorId
      WHERE id.inspectionId = ?
    ''', [inspectionId]);

    for (final doorRow in linkedDoors) {
      final int doorId = doorRow['id'] as int;
      final String doorNumber = doorRow['doorNumber'] as String? ?? '';
      final String floor = doorRow['floor'] as String? ?? '';

      final String newAlias = Door.generateAlias(
        projectNumber: projectNumber,
        buildingSection: buildingSection,
        pos: doorRow['pos'] ?? 0,
        floor: floor,
        doorNumber: doorNumber,
      );

      if (newAlias.isEmpty) continue;

      final String oldAlias = (doorRow['doorAlias'] as String? ?? '').trim();
      final String oldProv =
          (doorRow['provisionalAlias'] as String? ?? '').trim();

      // Protect scanned physical barcodes: if doorAlias differs from provisionalAlias,
      // preserve doorAlias and only refresh provisionalAlias.
      final bool hasPhysicalBarcode =
          oldAlias.isNotEmpty && oldProv.isNotEmpty && oldAlias != oldProv;
      if (hasPhysicalBarcode) {
        if (newAlias != oldProv) {
          await db.update(
            'doors',
            {'provisionalAlias': newAlias},
            where: 'id = ?',
            whereArgs: [doorId],
          );
        }
        continue;
      }

      if (newAlias == oldAlias && newAlias == oldProv) continue;

      // Check if another door already has this newAlias
      final existingWithAlias = await db.query(
        'doors',
        columns: ['id'],
        where: 'doorAlias = ? AND id != ?',
        whereArgs: [newAlias, doorId],
        limit: 1,
      );

      if (existingWithAlias.isNotEmpty) {
        // ALIAS COLLISION -> Merge duplicate doorId into targetExistingDoorId
        final int targetExistingDoorId = existingWithAlias.first['id'] as int;
        await mergeDuplicateDoors(
            targetDoorId: targetExistingDoorId, duplicateDoorId: doorId);
      } else {
        // Update both doorAlias and provisionalAlias together
        await db.update(
          'doors',
          {'doorAlias': newAlias, 'provisionalAlias': newAlias},
          where: 'id = ?',
          whereArgs: [doorId],
        );
      }
    }
  }

  /// Merges a duplicate door into a target door record, reassigning all inspection junctions & defects.
  static Future<void> mergeDuplicateDoors({
    required int targetDoorId,
    required int duplicateDoorId,
  }) async {
    if (targetDoorId == duplicateDoorId) return;
    final db = await getDb();

    await db.transaction((txn) async {
      final duplicateJunctions = await txn.query(
        'inspection_doors',
        where: 'doorId = ?',
        whereArgs: [duplicateDoorId],
      );

      for (final j in duplicateJunctions) {
        final jId = j['id'] as int;
        final jInspId = j['inspectionId'] as int;

        final existingJunctionForTarget = await txn.query(
          'inspection_doors',
          where: 'doorId = ? AND inspectionId = ?',
          whereArgs: [targetDoorId, jInspId],
          limit: 1,
        );

        if (existingJunctionForTarget.isNotEmpty) {
          final targetJunctionId =
              existingJunctionForTarget.first['id'] as int;
          // Preserve duplicate junction notes/attachments if target lacks them
          final targetNotes =
              (existingJunctionForTarget.first['notes'] ?? '').toString().trim();
          final dupNotes = (j['notes'] ?? '').toString().trim();
          final targetAtt =
              (existingJunctionForTarget.first['attachments'] ?? '')
                  .toString()
                  .trim();
          final dupAtt = (j['attachments'] ?? '').toString().trim();
          final jUpdates = <String, dynamic>{};
          if (targetNotes.isEmpty && dupNotes.isNotEmpty) {
            jUpdates['notes'] = dupNotes;
          }
          if (dupAtt.isNotEmpty) {
            jUpdates['attachments'] =
                targetAtt.isEmpty ? dupAtt : '$targetAtt,$dupAtt';
          }
          if (jUpdates.isNotEmpty) {
            await txn.update('inspection_doors', jUpdates,
                where: 'id = ?', whereArgs: [targetJunctionId]);
          }

          await txn.rawUpdate('''
            UPDATE inspection_door_errors 
            SET inspectionDoorId = ? 
            WHERE inspectionDoorId = ?
          ''', [targetJunctionId, jId]);

          await txn.delete('inspection_doors',
              where: 'id = ?', whereArgs: [jId]);
        } else {
          await txn.update(
            'inspection_doors',
            {'doorId': targetDoorId},
            where: 'id = ?',
            whereArgs: [jId],
          );
        }
      }

      await txn.delete('doors', where: 'id = ?', whereArgs: [duplicateDoorId]);
    });
  }

  /// Searches inspections by client name, job number, date, or door/window number.
  /// Supports optional clientFilter, projectFilter, assetTypeFilter and limits results to 100 jobs for performance.
  static Future<List<Map<String, dynamic>>> searchInspections(
    String query, {
    String clientFilter = '',
    String projectFilter = '',
    String assetTypeFilter = '',
  }) async {
    final db = await getDb();
    final cleanQuery = query.trim();
    final cleanClient = clientFilter.trim();
    final cleanProject = projectFilter.trim();
    final cleanAssetType = assetTypeFilter.trim().toLowerCase();

    String where = '1=1';
    List<dynamic> whereArgs = [];

    if (cleanProject.isNotEmpty && cleanProject != 'Alle') {
      where += ' AND (i.projectNumber = ? OR i.objectAddress = ?)';
      whereArgs.addAll([cleanProject, cleanProject]);
    }

    if (cleanClient.isNotEmpty && cleanClient != 'Alle') {
      final matchingClients =
          await _resolveMatchingClientNames(db, cleanClient);
      final placeholders = List.filled(matchingClients.length, '?').join(', ');
      where += ' AND i.clientName IN ($placeholders)';
      whereArgs.addAll(matchingClients);
    }

    if (cleanAssetType.isNotEmpty && cleanAssetType != 'alle') {
      where += " AND LOWER(COALESCE(i.assetType, 'door')) = ?";
      whereArgs.add(cleanAssetType);
    }

    if (cleanQuery.isNotEmpty) {
      final searchTerm = '%$cleanQuery%';
      where += ''' AND (
        i.projectNumber LIKE ?
        OR i.clientName LIKE ? 
        OR i.jobNumber LIKE ? 
        OR i.buildingSection LIKE ?
        OR i.date LIKE ? 
        OR i.objectAddress LIKE ? 
        OR d.doorNumber LIKE ?
        OR d.doorAlias LIKE ?
        OR d.roomNumber LIKE ?
        OR d.roomDesignation LIKE ?
        OR d.floor LIKE ?
        OR w.windowNumber LIKE ?
        OR w.windowAlias LIKE ?
        OR r.systemAlias LIKE ?
        OR r.building LIKE ?
        OR r.room LIKE ?
      )''';
      whereArgs.addAll([
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
      ]);
    }

    return await db.rawQuery('''
      SELECT i.*, 
        (SELECT COUNT(DISTINCT id2.doorId) FROM inspection_doors id2 WHERE id2.inspectionId = i.inspectionId) as doorCount,
        (SELECT COUNT(DISTINCT iw2.windowId) FROM inspection_windows iw2 WHERE iw2.inspectionId = i.inspectionId) as windowCount,
        (SELECT COUNT(DISTINCT ir2.rwaSystemId) FROM inspection_rwa ir2 WHERE ir2.inspectionId = i.inspectionId) as rwaCount
      FROM inspections i
      LEFT JOIN inspection_doors id ON i.inspectionId = id.inspectionId
      LEFT JOIN doors d ON id.doorId = d.id
      LEFT JOIN inspection_windows iw ON i.inspectionId = iw.inspectionId
      LEFT JOIN windows w ON iw.windowId = w.id
      LEFT JOIN inspection_rwa ir ON i.inspectionId = ir.inspectionId
      LEFT JOIN rwa_systems r ON ir.rwaSystemId = r.id
      WHERE $where
      GROUP BY i.inspectionId
      ORDER BY i.date DESC
      LIMIT 5000
    ''', whereArgs);
  }

  /// Performs a global search across all doors in the master database.
  /// Using the doorAlias allows searching by Customer, Address, or Door Number.
  static Future<List<Door>> searchDoorsGlobal(String query) async {
    final db = await getDb();
    if (query.trim().isEmpty) {
      return await getAllDoors();
    }
    final searchTerm = '%$query%';
    final List<Map<String, dynamic>> results = await db.query(
      'doors',
      where: 'doorAlias LIKE ? OR doorNumber LIKE ? OR roomDesignation LIKE ?',
      whereArgs: [searchTerm, searchTerm, searchTerm],
      limit: 50,
    );
    return results.map((m) => Door.fromMap(m)).toList();
  }

  /// Fetches inspection IDs based on Client and Object.
  /// Allows for "Wide Spectrum" selection (Latest vs All History).
  static Future<List<int>> getInspectionIdsByCriteria({
    required String clientName,
    required String objectAddress,
    bool latestOnly = false,
  }) async {
    final db = await getDb();
    final List<Map<String, dynamic>> maps = await db.query(
      'inspections',
      columns: ['inspectionId'],
      where: 'clientName = ? AND objectAddress = ?',
      whereArgs: [clientName, objectAddress],
      orderBy: 'date DESC',
      limit: latestOnly ? 1 : null,
    );
    return maps.map((m) => m['inspectionId'] as int).toList();
  }

  /// Returns raw master `doors` rows associated with a list of inspection IDs,
  /// preserving each door's permanent `doors.notes` without aliasing `inspection_doors.notes`.
  static Future<List<Door>> getRawDoorsByInspectionIds(
      List<int> inspectionIds) async {
    if (inspectionIds.isEmpty) return [];
    final db = await getDb();
    final String idString = inspectionIds.join(',');
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT DISTINCT d.*
      FROM doors d
      INNER JOIN inspection_doors id ON d.id = id.doorId
      WHERE id.inspectionId IN ($idString)
      ORDER BY d.pos ASC, d.doorNumber ASC
    ''');
    return maps.map((map) => Door.fromMap(map)).toList();
  }

  /// Returns all doors associated with a list of inspection IDs.
  /// Supports optional query to search by door number, room description, room designation, error description/code/notes.
  static Future<List<Door>> getDoorsByInspectionIds(List<int> inspectionIds,
      {String query = ''}) async {
    if (inspectionIds.isEmpty) return [];
    final db = await getDb();
    final String idString = inspectionIds.join(',');
    final cleanQuery = query.trim();

    if (cleanQuery.isEmpty) {
      final List<Map<String, dynamic>> maps = await db.rawQuery('''
        SELECT DISTINCT d.*, COALESCE(NULLIF(TRIM(id.notes), ''), d.notes, '') AS notes
        FROM doors d
        INNER JOIN inspection_doors id ON d.id = id.doorId
        WHERE id.inspectionId IN ($idString)
        ORDER BY d.pos ASC, d.doorNumber ASC
      ''');
      return maps.map((map) => Door.fromMap(map)).toList();
    }

    final searchTerm = '%$cleanQuery%';
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT DISTINCT d.*, COALESCE(NULLIF(TRIM(id.notes), ''), d.notes, '') AS notes
      FROM doors d
      INNER JOIN inspection_doors id ON d.id = id.doorId
      LEFT JOIN inspection_door_errors ide ON id.id = ide.inspectionDoorId
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
      )
      WHERE id.inspectionId IN ($idString)
        AND (
          d.doorNumber LIKE ? 
          OR d.roomNumber LIKE ? 
          OR d.roomDesignation LIKE ?
          OR d.doorAlias LIKE ?
          OR d.floor LIKE ?
          OR id.notes LIKE ?
          OR ide.errorCode LIKE ?
          OR ide.notes LIKE ?
          OR ec.code LIKE ? 
          OR ec.description LIKE ?
          OR ec.category LIKE ?
        )
      ORDER BY d.pos ASC, d.doorNumber ASC
    ''', [
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm,
      searchTerm
    ]);

    return maps.map((map) => Door.fromMap(map)).toList();
  }

  /// Returns a map of doorId -> DoorErrorSummary for a given inspection ID.
  static Future<Map<int, DoorErrorSummary>> getDoorErrorSummariesForInspection(
      int inspectionId) async {
    final db = await getDb();
    final List<Map<String, dynamic>> rows = await db.rawQuery('''
      SELECT 
        id.doorId,
        COUNT(ide.id) AS total_errors,
        SUM(CASE WHEN ide.id IS NOT NULL AND LOWER(COALESCE(ide.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_errors,
        SUM(CASE WHEN ide.id IS NOT NULL AND LOWER(COALESCE(ide.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_errors,
        SUM(CASE WHEN ide.id IS NOT NULL AND (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) THEN 1 ELSE 0 END) AS notice_count,
        SUM(CASE WHEN ide.id IS NOT NULL AND (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) AND LOWER(COALESCE(ide.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_notices,
        SUM(CASE WHEN ide.id IS NOT NULL AND (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) AND LOWER(COALESCE(ide.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_notices,
        SUM(CASE WHEN ide.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) THEN 1 ELSE 0 END) AS defect_count,
        SUM(CASE WHEN ide.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) AND LOWER(COALESCE(ide.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS open_defects,
        SUM(CASE WHEN ide.id IS NOT NULL AND NOT (
          LOWER(COALESCE(ide.severity, '')) IN ('hinweis', 'notice')
          OR LOWER(COALESCE(ec.category, '')) LIKE '%hinweis%'
          OR LOWER(COALESCE(ec.category, '')) LIKE '%anmerkung%'
          OR LOWER(COALESCE(ec.category, '')) = 'empfehlung'
          OR LOWER(COALESCE(ec.description, '')) LIKE 'hinweis%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'hinweis%'
          OR COALESCE(ec.code, ide.errorCode, '') LIKE '0.%'
          OR LOWER(COALESCE(ec.code, ide.errorCode, '')) LIKE 'h-%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE '%[hinweis]%'
          OR LOWER(COALESCE(ide.notes, '')) LIKE 'hinweis%'
        ) AND LOWER(COALESCE(ide.resolutionStatus, 'open')) IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt') THEN 1 ELSE 0 END) AS resolved_defects
      FROM inspection_doors id
      LEFT JOIN inspection_door_errors ide ON id.id = ide.inspectionDoorId
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
      )
      WHERE id.inspectionId = ?
      GROUP BY id.doorId
    ''', [inspectionId]);

    final Map<int, DoorErrorSummary> map = {};
    for (final row in rows) {
      final doorId = row['doorId'] as int?;
      if (doorId != null) {
        final total = (row['total_errors'] as num?)?.toInt() ?? 0;
        final open = (row['open_errors'] as num?)?.toInt() ?? 0;
        final resolved = (row['resolved_errors'] as num?)?.toInt() ?? 0;
        final defects = (row['defect_count'] as num?)?.toInt() ?? 0;
        final openDefects = (row['open_defects'] as num?)?.toInt() ?? 0;
        final resolvedDefects = (row['resolved_defects'] as num?)?.toInt() ?? 0;
        final notices = (row['notice_count'] as num?)?.toInt() ?? 0;
        final openNotices = (row['open_notices'] as num?)?.toInt() ?? 0;
        final resolvedNotices = (row['resolved_notices'] as num?)?.toInt() ?? 0;
        map[doorId] = DoorErrorSummary(
          totalErrors: total,
          openErrors: open,
          resolvedErrors: resolved,
          defectCount: defects,
          openDefects: openDefects,
          resolvedDefects: resolvedDefects,
          noticeCount: notices,
          openNotices: openNotices,
          resolvedNotices: resolvedNotices,
        );
      }
    }
    return map;
  }

  /// Retrieves the complete historical timeline for a door ("Tür-Akte").
  /// Identified by either doorId or doorAlias.
  static Future<Map<String, dynamic>?> getDoorHistoryData(
      {int? doorId, String? doorAlias}) async {
    final db = await getDb();

    // 1. Fetch Master Door
    List<Map<String, dynamic>> doorRows = [];
    if (doorId != null) {
      doorRows = await db.query('doors',
          where: 'id = ?', whereArgs: [doorId], limit: 1);
    } else if (doorAlias != null && doorAlias.isNotEmpty) {
      doorRows = await db.query('doors',
          where: 'doorAlias = ? OR provisionalAlias = ?',
          whereArgs: [doorAlias, doorAlias],
          limit: 1);
    }

    if (doorRows.isEmpty) return null;
    final doorMap = doorRows.first;
    final targetDoorId = doorMap['id'] as int;
    final door = Door.fromMap(doorMap);

    // 2. Fetch all inspection doors entries linked to this door, joined with inspections
    final List<Map<String, dynamic>> inspectionRows = await db.rawQuery('''
      SELECT 
        id.id AS junctionId,
        id.status AS junctionStatus,
        id.notes AS junctionNotes,
        id.attachments AS junctionAttachments,
        i.inspectionId,
        i.clientName,
        i.objectAddress,
        i.buildingSection,
        i.date,
        i.contactPerson,
        i.inspectorName,
        i.jobNumber,
        i.projectNumber,
        i.orderType,
        i.repairDate
      FROM inspection_doors id
      INNER JOIN inspections i ON id.inspectionId = i.inspectionId
      WHERE id.doorId = ?
      ORDER BY i.date DESC, i.inspectionId DESC
    ''', [targetDoorId]);

    // 3. For each inspection, fetch associated defects
    List<Map<String, dynamic>> historyItems = [];
    int totalLifetimeErrors = 0;
    int currentOpenErrors = 0;
    int resolvedErrors = 0;

    for (var row in inspectionRows) {
      final junctionId = row['junctionId'] as int;
      final errors = await db.rawQuery('''
        SELECT 
          ide.id AS errorInstanceId,
          ide.errorCode,
          ide.quantity,
          ide.severity,
          ide.notes,
          ide.resolutionStatus,
          ide.attachments,
          ec.description AS catalogDescription,
          ec.category AS catalogCategory,
          ec.recommendation AS catalogRecommendation,
          ec.normReference AS catalogNormReference
        FROM inspection_door_errors ide
        LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
          (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
          (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
        )
        WHERE ide.inspectionDoorId = ?
      ''', [junctionId]);

      int rowErrorCount = errors.length;
      totalLifetimeErrors += rowErrorCount;

      for (var e in errors) {
        final status = e['resolutionStatus']?.toString();
        final isNotice = ErrorStatusHelper.isNotice(
          errorCode: e['errorCode']?.toString(),
          severity: e['severity']?.toString(),
          category: e['catalogCategory']?.toString(),
          description: e['catalogDescription']?.toString(),
          notes: e['notes']?.toString(),
        );
        if (ErrorStatusHelper.isResolved(status)) {
          resolvedErrors++;
        } else if (!isNotice) {
          currentOpenErrors++;
        }
      }

      historyItems.add({
        'inspection': row,
        'errors': errors,
        'errorCount': rowErrorCount,
      });
    }

    // 4. Compute Health Status (excluding informational Hinweis entries)
    String healthStatus = 'green';
    if (currentOpenErrors > 0) {
      bool hasHighSeverity = historyItems.any((item) {
        final errors = item['errors'] as List<Map<String, dynamic>>;
        return errors.any((e) {
          final sev = (e['severity']?.toString() ?? 'medium').toLowerCase();
          final isResolved =
              ErrorStatusHelper.isResolved(e['resolutionStatus']?.toString());
          final isNotice = ErrorStatusHelper.isNotice(
            errorCode: e['errorCode']?.toString(),
            severity: e['severity']?.toString(),
            category: e['catalogCategory']?.toString(),
            description: e['catalogDescription']?.toString(),
            notes: e['notes']?.toString(),
          );
          return !isNotice &&
              !isResolved &&
              (sev == 'high' ||
                  sev == 'critical' ||
                  sev == 'hoch' ||
                  sev == 'kritisch');
        });
      });
      healthStatus = hasHighSeverity ? 'red' : 'yellow';
    }

    return {
      'door': door,
      'historyItems': historyItems,
      'totalInspections': historyItems.length,
      'totalLifetimeErrors': totalLifetimeErrors,
      'currentOpenErrors': currentOpenErrors,
      'resolvedErrors': resolvedErrors,
      'healthStatus': healthStatus,
    };
  }

  static Future<Map<String, dynamic>?> getWindowHistoryData(
      {int? windowId, String? windowAlias}) async {
    final db = await getDb();

    // 1. Fetch Window
    List<Map<String, dynamic>> windowRows = [];
    if (windowId != null) {
      windowRows = await db.query('windows',
          where: 'id = ?', whereArgs: [windowId], limit: 1);
    } else if (windowAlias != null && windowAlias.isNotEmpty) {
      windowRows = await db.query('windows',
          where: 'windowAlias = ?', whereArgs: [windowAlias], limit: 1);
      if (windowRows.isEmpty) {
        windowRows = await db.query('windows',
            where: 'provisionalAlias = ?', whereArgs: [windowAlias], limit: 1);
      }
    }

    if (windowRows.isEmpty) return null;
    final windowMap = windowRows.first;
    final targetWindowId = windowMap['id'] as int;
    final window = Window.fromMap(windowMap);

    // 2. Fetch all inspection_windows entries linked to this window, joined with inspections
    final List<Map<String, dynamic>> inspectionRows = await db.rawQuery('''
      SELECT 
        iw.id AS junctionId,
        iw.status AS junctionStatus,
        iw.notes AS junctionNotes,
        iw.attachments AS junctionAttachments,
        i.inspectionId,
        i.clientName,
        i.objectAddress,
        i.buildingSection,
        i.date,
        i.contactPerson,
        i.inspectorName,
        i.jobNumber,
        i.projectNumber,
        i.orderType,
        i.repairDate
      FROM inspection_windows iw
      INNER JOIN inspections i ON iw.inspectionId = i.inspectionId
      WHERE iw.windowId = ?
      ORDER BY i.date DESC, i.inspectionId DESC
    ''', [targetWindowId]);

    // 3. For each inspection, fetch associated defects
    List<Map<String, dynamic>> historyItems = [];
    int totalLifetimeErrors = 0;
    int currentOpenErrors = 0;
    int resolvedErrors = 0;

    for (var row in inspectionRows) {
      final junctionId = row['junctionId'] as int;
      final errors = await db.rawQuery('''
        SELECT 
          iwe.id AS errorInstanceId,
          iwe.errorCode,
          iwe.quantity,
          iwe.severity,
          iwe.notes,
          iwe.resolutionStatus,
          iwe.attachments,
          ec.description AS catalogDescription,
          ec.category AS catalogCategory,
          ec.recommendation AS catalogRecommendation,
          ec.normReference AS catalogNormReference
        FROM inspection_window_errors iwe
        LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
          (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
          (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
        )
        WHERE iwe.inspectionWindowId = ?
      ''', [junctionId]);

      int rowErrorCount = errors.length;
      totalLifetimeErrors += rowErrorCount;

      for (var e in errors) {
        final status = e['resolutionStatus']?.toString();
        final isNotice = ErrorStatusHelper.isNotice(
          errorCode: e['errorCode']?.toString(),
          severity: e['severity']?.toString(),
          category: e['catalogCategory']?.toString(),
          description: e['catalogDescription']?.toString(),
          notes: e['notes']?.toString(),
          assetType: 'window',
        );
        if (ErrorStatusHelper.isResolved(status)) {
          resolvedErrors++;
        } else if (!isNotice) {
          currentOpenErrors++;
        }
      }

      historyItems.add({
        'inspection': row,
        'errors': errors,
        'errorCount': rowErrorCount,
      });
    }

    // 4. Compute Health Status (excluding informational Hinweis entries)
    String healthStatus = 'green';
    if (currentOpenErrors > 0) {
      bool hasHighSeverity = historyItems.any((item) {
        final errors = item['errors'] as List<Map<String, dynamic>>;
        return errors.any((e) {
          final sev = (e['severity']?.toString() ?? 'medium').toLowerCase();
          final isResolved =
              ErrorStatusHelper.isResolved(e['resolutionStatus']?.toString());
          final isNotice = ErrorStatusHelper.isNotice(
            errorCode: e['errorCode']?.toString(),
            severity: e['severity']?.toString(),
            category: e['catalogCategory']?.toString(),
            description: e['catalogDescription']?.toString(),
            notes: e['notes']?.toString(),
            assetType: 'window',
          );
          return !isNotice &&
              !isResolved &&
              (sev == 'high' ||
                  sev == 'critical' ||
                  sev == 'hoch' ||
                  sev == 'kritisch');
        });
      });
      healthStatus = hasHighSeverity ? 'red' : 'yellow';
    } else if (!window.windowFunctionOK ||
        (window.hasRaffstore && window.raffstoreOK == false)) {
      healthStatus = 'yellow';
    }

    return {
      'window': window,
      'historyItems': historyItems,
      'totalInspections': historyItems.length,
      'totalLifetimeErrors': totalLifetimeErrors,
      'currentOpenErrors': currentOpenErrors,
      'resolvedErrors': resolvedErrors,
      'healthStatus': healthStatus,
    };
  }

  static Future<int> insertInspectionDoor(Map<String, dynamic> data) async {
    final db = await getDb();
    final inspectionId = data['inspectionId'];
    final doorId = data['doorId'];

    if (inspectionId != null && doorId != null) {
      final existing = await db.query(
        'inspection_doors',
        columns: ['id'],
        where: 'inspectionId = ? AND doorId = ?',
        whereArgs: [inspectionId, doorId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data);
        updateData['id'] = existingId;
        await db.update(
          'inspection_doors',
          updateData,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
    }

    return await db.insert(
      'inspection_doors',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Fetches all junction records for a specific inspection from Main DB
  static Future<List<Map<String, dynamic>>> getInspectionDoorsByInspectionId(
      int inspectionId) async {
    final db = await getDb();
    return await db.query(
      'inspection_doors',
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
  }

  /// Updates or sets the status of a door for a given inspection (e.g. 'Inspected', 'Pending').
  static Future<void> updateInspectionDoorStatus({
    required int inspectionId,
    required int doorId,
    required String status,
    String? notes,
    String? attachments,
  }) async {
    final db = await getDb();
    final existing = await db.query(
      'inspection_doors',
      columns: ['id'],
      where: 'inspectionId = ? AND doorId = ?',
      whereArgs: [inspectionId, doorId],
      limit: 1,
    );

    final Map<String, dynamic> data = {'status': status};
    if (notes != null) data['notes'] = notes;
    if (attachments != null) data['attachments'] = attachments;

    if (existing.isNotEmpty) {
      await db.update(
        'inspection_doors',
        data,
        where: 'inspectionId = ? AND doorId = ?',
        whereArgs: [inspectionId, doorId],
      );
    } else {
      data['inspectionId'] = inspectionId;
      data['doorId'] = doorId;
      await db.insert('inspection_doors', data);
    }
  }

  /// Updates only the attachments for a door in a given inspection.
  static Future<void> updateInspectionDoorAttachments({
    required int inspectionId,
    required int doorId,
    required String? attachments,
  }) async {
    final db = await getDb();
    final existing = await db.query(
      'inspection_doors',
      columns: ['id'],
      where: 'inspectionId = ? AND doorId = ?',
      whereArgs: [inspectionId, doorId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      await db.update(
        'inspection_doors',
        {'attachments': attachments},
        where: 'inspectionId = ? AND doorId = ?',
        whereArgs: [inspectionId, doorId],
      );
    }
  }

  /// Sets or updates the inspection status of a door.
  static Future<void> setDoorInspectionStatus({
    required int inspectionId,
    required int doorId,
    required String status,
    String? notes,
  }) =>
      updateInspectionDoorStatus(
        inspectionId: inspectionId,
        doorId: doorId,
        status: status,
        notes: notes,
      );

  /// Returns a map of doorId -> status for all doors in an inspection.
  static Future<Map<int, String>> getDoorInspectionStatuses(
      int inspectionId) async {
    final db = await getDb();
    final rows = await db.query(
      'inspection_doors',
      columns: ['doorId', 'status'],
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
    );
    final Map<int, String> map = {};
    for (final r in rows) {
      final doorId = r['doorId'] as int?;
      if (doorId != null) {
        map[doorId] = (r['status'] as String? ?? '').trim();
      }
    }
    return map;
  }

  static Future<Set<String>> _getInspectionDoorErrorsColumns(
      DatabaseExecutor db) async {
    try {
      final List<Map<String, dynamic>> tableInfo =
          await db.rawQuery('PRAGMA table_info(inspection_door_errors)');
      return tableInfo.map((row) => row['name'] as String).toSet();
    } catch (e) {
      print('Error getting table info for inspection_door_errors: $e');
      return {};
    }
  }

  static Future<String> _fetchLargeAttachments(
    DatabaseExecutor db,
    int errorId, {
    String tableName = 'inspection_door_errors',
  }) async {
    final StringBuffer sb = StringBuffer();
    int offset = 1; // SQLite SUBSTR is 1-indexed
    const int chunkSize =
        1000 * 1024; // 1MB chunks (approx 1,000,000 characters)

    while (true) {
      try {
        final chunkQuery = await db.rawQuery('''
          SELECT SUBSTR(attachments, ?, ?) as chunk
          FROM $tableName
          WHERE id = ?
        ''', [offset, chunkSize, errorId]);

        if (chunkQuery.isEmpty) break;
        final String chunk = chunkQuery.first['chunk'] as String? ?? '';
        if (chunk.isEmpty) break;

        sb.write(chunk);
        if (chunk.length < chunkSize) {
          break;
        }
        offset += chunk.length;
      } catch (e) {
        print(
            'Error reading chunk for error ID $errorId at offset $offset: $e');
        break;
      }
    }
    return sb.toString();
  }

  /// Fetches all errors for a set of inspection door IDs from Main DB
  static Future<List<Map<String, dynamic>>> getErrorsForInspectionDoorIds(
      List<int> ids) async {
    if (ids.isEmpty) return [];
    final db = await getDb();
    final String idString = ids.join(',');

    final Set<String> existingColumns =
        await _getInspectionDoorErrorsColumns(db);
    final List<String> selectCols = [];
    final List<String> possibleCols = [
      'id',
      'inspectionDoorId',
      'errorId',
      'errorCode',
      'quantity',
      'severity',
      'notes',
      'resolutionStatus'
    ];
    for (final col in possibleCols) {
      if (existingColumns.contains(col)) {
        selectCols.add('ide.$col');
      }
    }
    final String selectString = selectCols.join(', ');

    final List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT $selectString,
             COALESCE(ec.code, ide.errorCode, 'UNKNOWN') AS code,
             COALESCE(ec.description, ide.notes, 'Keine Beschreibung') AS description
      FROM inspection_door_errors ide
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
      )
      WHERE ide.inspectionDoorId IN ($idString)
    ''');

    final List<Map<String, dynamic>> finalResults = [];
    for (final row in results) {
      final int? errorId = row['id'] as int?;
      String attachments = '';
      if (errorId != null && existingColumns.contains('attachments')) {
        try {
          final attachmentQuery = await db.query(
            'inspection_door_errors',
            columns: ['attachments'],
            where: 'id = ?',
            whereArgs: [errorId],
          );
          if (attachmentQuery.isNotEmpty) {
            attachments = attachmentQuery.first['attachments'] as String? ?? '';
          }
        } catch (e) {
          print(
              'Error loading attachments for error ID $errorId (might be too big for CursorWindow): $e');
          attachments = await _fetchLargeAttachments(db, errorId);
        }
      }

      final rowWithAttachments = Map<String, dynamic>.from(row);
      rowWithAttachments['attachments'] = attachments;
      finalResults.add(rowWithAttachments);
    }
    return finalResults;
  }

  static Future<List<Door>> getAllDoors() async {
    final db = await getDb();
    final maps = await db.query('doors');
    return maps.map((map) => Door.fromMap(map)).toList();
  }

  /// Resolves all distinct raw `inspections.clientName` values in [db] whose
  /// canonical normalized key matches [clientFilter] so selections from
  /// `getAllMasterClients()` match stored legal-suffix variants (e.g. "GmbH").
  static Future<List<String>> _resolveMatchingClientNames(
      Database db, String clientFilter) async {
    final targetKey = CustomerNormalizer.getCanonicalKey(clientFilter);
    final rows = await db.rawQuery('''
      SELECT DISTINCT clientName
      FROM inspections
      WHERE clientName IS NOT NULL AND TRIM(clientName) != ''
    ''');
    final matches = <String>{clientFilter};
    for (final row in rows) {
      final raw = (row['clientName']?.toString() ?? '').trim();
      if (raw.isEmpty) continue;
      if (CustomerNormalizer.getCanonicalKey(raw) == targetKey) {
        matches.add(raw);
      }
    }
    return matches.toList();
  }

  /// Returns all distinct client names from Master DB for filtering
  static Future<List<String>> getAllMasterClients() async {
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT DISTINCT clientName 
      FROM inspections 
      WHERE clientName IS NOT NULL AND TRIM(clientName) != ''
      ORDER BY clientName ASC
    ''');

    final Map<String, String> canonicalMap = {};
    for (final row in rows) {
      final rawName = (row['clientName'] as String? ?? '').trim();
      if (rawName.isEmpty) continue;
      final key = CustomerNormalizer.getCanonicalKey(rawName);
      final cleanName = CustomerNormalizer.getCanonicalName(rawName);
      if (!canonicalMap.containsKey(key)) {
        canonicalMap[key] = cleanName;
      }
    }

    final result = canonicalMap.values.toList();
    result.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return result;
  }

  /// Returns detailed master door records joined with client and inspection info
  static Future<List<Map<String, dynamic>>> searchMasterDoorsDetailed({
    String query = '',
    String clientFilter = '',
    String projectFilter = '',
  }) async {
    final db = await getDb();
    final cleanQuery = query.trim();
    final cleanClient = clientFilter.trim();
    final cleanProject = projectFilter.trim();

    String whereClause = '1=1';
    List<dynamic> whereArgs = [];

    if (cleanProject.isNotEmpty && cleanProject != 'Alle') {
      whereClause += ' AND (i.projectNumber = ? OR i.objectAddress = ?)';
      whereArgs.addAll([cleanProject, cleanProject]);
    }

    if (cleanClient.isNotEmpty && cleanClient != 'Alle') {
      final matchingClients =
          await _resolveMatchingClientNames(db, cleanClient);
      final placeholders = List.filled(matchingClients.length, '?').join(', ');
      whereClause += ' AND i.clientName IN ($placeholders)';
      whereArgs.addAll(matchingClients);
    }

    if (cleanQuery.isNotEmpty) {
      final searchTerm = '%$cleanQuery%';
      whereClause += '''
        AND (
          d.doorNumber LIKE ? 
          OR d.doorAlias LIKE ?
          OR d.roomDesignation LIKE ?
          OR d.roomNumber LIKE ?
          OR d.floor LIKE ?
          OR d.manufacturer LIKE ?
          OR i.projectNumber LIKE ?
          OR i.clientName LIKE ?
          OR i.jobNumber LIKE ?
          OR i.objectAddress LIKE ?
        )
      ''';
      whereArgs.addAll([
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
        searchTerm,
      ]);
    }

    final List<Map<String, dynamic>> rows = await db.rawQuery('''
      SELECT 
        d.*,
        i.inspectionId,
        i.projectNumber,
        i.clientName,
        i.jobNumber,
        i.objectAddress,
        i.date AS lastInspectionDate,
        (
          SELECT COUNT(*) 
          FROM inspection_door_errors ide
          INNER JOIN inspection_doors id2 ON ide.inspectionDoorId = id2.id
          LEFT JOIN error_catalog ec2 ON ec2.errorId = COALESCE(
            (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
            (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
          )
          WHERE id2.doorId = d.id
            AND LOWER(COALESCE(ide.resolutionStatus, 'open')) NOT IN ('resolved', 'gelöst', 'geloest', 'behoben', 'beholfen', 'erledigt')
            AND NOT (
              LOWER(COALESCE(ide.severity, '')) = 'hinweis'
              OR LOWER(COALESCE(ec2.category, '')) LIKE '%hinweis%'
              OR LOWER(COALESCE(ec2.category, '')) LIKE '%anmerkung%'
              OR LOWER(COALESCE(ec2.description, '')) LIKE 'hinweis%'
              OR LOWER(COALESCE(ec2.code, ide.errorCode, '')) LIKE 'hinweis%'
              OR COALESCE(ec2.code, ide.errorCode, '') LIKE '0.%'
              OR LOWER(COALESCE(ec2.code, ide.errorCode, '')) LIKE 'h-%'
            )
        ) AS openErrorCount,
        (
          SELECT COUNT(*) 
          FROM inspection_door_errors ide
          INNER JOIN inspection_doors id2 ON ide.inspectionDoorId = id2.id
          WHERE id2.doorId = d.id
        ) AS totalErrorCount
      FROM doors d
      LEFT JOIN inspection_doors id ON d.id = id.doorId
      LEFT JOIN inspections i ON id.inspectionId = i.inspectionId
      WHERE $whereClause
      GROUP BY d.id
      ORDER BY d.doorNumber ASC, d.id DESC
    ''', whereArgs);

    return rows;
  }

  /// Exports an inspection package (.db) from Master DB to the specified or default destination folder
  static Future<String> exportJobPackage(List<int> inspectionIds,
      {String? destinationPath}) async {
    String exportPath = destinationPath ?? '';
    if (exportPath.isEmpty) {
      final Directory docDir = await getApplicationDocumentsDirectory();
      final String downloadPath =
          (await getDownloadsDirectory())?.path ?? docDir.path;
      Map<String, dynamic>? inspData;
      if (inspectionIds.isNotEmpty) {
        inspData = await getInspectionById(inspectionIds.first);
      }
      final defaultFileName = FileExportHelper.buildPackageFileName(
        jobNumber: inspData?['jobNumber']?.toString() ??
            inspData?['auftragsnummer']?.toString(),
        projectNumber: inspData?['projectNumber']?.toString(),
        objectAddress: inspData?['objectAddress']?.toString() ??
            inspData?['clientName']?.toString(),
        buildingSection: inspectionIds.length == 1
            ? (inspData?['buildingSection']?.toString())
            : null,
        packageType: 'inspektion_paket',
      );
      exportPath = join(downloadPath, defaultFileName);
    }

    await LocalDatabaseService.exportJobPackageFromMasterToPath(
      inspectionIds: inspectionIds,
      destinationPath: exportPath,
    );
    return exportPath;
  }

  /// Exports an inspection package (.db) strictly scoped to specific selected door IDs.
  static Future<String> exportDoorsPackage(List<int> doorIds,
      {String? destinationPath}) async {
    if (doorIds.isEmpty) {
      throw Exception('Keine Türen für den Paket-Export ausgewählt.');
    }
    final db = await getDb();
    final placeholders = List.filled(doorIds.length, '?').join(',');
    final rows = await db.rawQuery(
      'SELECT DISTINCT inspectionId FROM inspection_doors WHERE doorId IN ($placeholders)',
      doorIds,
    );
    final inspectionIds = rows.map((r) => r['inspectionId'] as int).toList();
    if (inspectionIds.isEmpty) {
      throw Exception('Keine zugeordneten Aufträge für diese Türen gefunden.');
    }
    final exportedPath = await exportJobPackage(inspectionIds,
        destinationPath: destinationPath);
    // Prune the exported package DB strictly to the requested doorIds
    final pkgDb = await openDatabase(exportedPath);
    try {
      await pkgDb.transaction((txn) async {
        await txn.delete(
          'inspection_door_errors',
          where:
              'inspectionDoorId IN (SELECT id FROM inspection_doors WHERE doorId NOT IN ($placeholders))',
          whereArgs: doorIds,
        );
        await txn.delete(
          'inspection_doors',
          where: 'doorId NOT IN ($placeholders)',
          whereArgs: doorIds,
        );
        await txn.delete(
          'doors',
          where: 'id NOT IN ($placeholders)',
          whereArgs: doorIds,
        );
        // Remove unrelated windows / RWA from a door-specific package
        for (final t in const [
          'inspection_window_errors',
          'inspection_windows',
          'windows',
          'inspection_rwa_errors',
          'inspection_rwa_settings',
          'inspection_rwa',
          'rwa_systems',
        ]) {
          try {
            await txn.delete(t);
          } catch (_) {}
        }
      });
      await pkgDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } finally {
      await pkgDb.close();
    }
    await _deleteSqliteSidecars(exportedPath);
    return exportedPath;
  }

  static Future<void> updateDoor(Door door) async {
    final db = await getDb();
    await db.update(
      'doors',
      door.toMap(),
      where: 'id = ?',
      whereArgs: [door.id!],
    );
  }

  static Future<void> deleteDoor(int id) async {
    await deleteDoors([id]);
  }

  static Future<void> deleteDoors(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await getDb();
    final idList = ids.join(',');
    await db.transaction((txn) async {
      await txn.execute('''
        DELETE FROM inspection_door_errors 
        WHERE inspectionDoorId IN (SELECT id FROM inspection_doors WHERE doorId IN ($idList))
      ''');
      await txn.delete('inspection_doors', where: 'doorId IN ($idList)');
      await txn.delete('doors', where: 'id IN ($idList)');
    });
  }

  /// Return all entries for a specific category (optionally scoped by [assetType]).
  static Future<List<ErrorCatalog>> getErrorCatalogByCategory(
    String category, {
    String? assetType,
  }) async {
    final db = await getDb();
    String where = 'category = ?';
    final List<dynamic> whereArgs = [category];
    if (assetType != null &&
        assetType.trim().isNotEmpty &&
        assetType.trim().toLowerCase() != 'all') {
      where += " AND LOWER(COALESCE(assetType, 'door')) = ?";
      whereArgs.add(assetType.trim().toLowerCase());
    }
    final maps = await db.query(
      'error_catalog',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'code',
    );
    return maps.map((m) => ErrorCatalog.fromMap(m)).toList();
  }

  /// Fetches a single error catalog entry by its primary key.
  static Future<ErrorCatalog?> getErrorCatalogItemById(int id) async {
    final db = await getDb();
    final maps = await db.query(
      'error_catalog',
      where: 'errorId = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return ErrorCatalog.fromMap(maps.first);
  }

  // ─────────────────────────────────────────────────────────────
  // INSPECTION DOOR ERRORS
  // ─────────────────────────────────────────────────────────────

  /// Save an error found on a door during an inspection.
  static Future<int> insertInspectionDoorError(
    InspectionDoorError error, {
    bool preserveExistingDetails = false,
  }) async {
    final db = await getDb();

    if (error.id != null) {
      final existing = await db.query(
        'inspection_door_errors',
        where: 'id = ?',
        whereArgs: [error.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        await db.update(
          'inspection_door_errors',
          error.toMap(),
          where: 'id = ?',
          whereArgs: [error.id],
        );
        return error.id!;
      }
    }

    if (error.inspectionDoorId > 0) {
      List<Map<String, dynamic>> existing = [];
      if (error.errorId != null) {
        existing = await db.query(
          'inspection_door_errors',
          where: 'inspectionDoorId = ? AND errorId = ?',
          whereArgs: [error.inspectionDoorId, error.errorId],
          limit: 1,
        );
      } else if (error.errorCode.isNotEmpty) {
        existing = await db.query(
          'inspection_door_errors',
          where: 'inspectionDoorId = ? AND errorCode = ?',
          whereArgs: [error.inspectionDoorId, error.errorCode],
          limit: 1,
        );
      }
      if (existing.isNotEmpty) {
        final existingRow = existing.first;
        final existingId = existingRow['id'] as int;
        InspectionDoorError updateError = error.copyWith(id: existingId);

        if (preserveExistingDetails) {
          final existingAttachments =
              (existingRow['attachments'] ?? '').toString().trim();
          final existingNotes = (existingRow['notes'] ?? '').toString().trim();
          final existingResStatus =
              (existingRow['resolutionStatus'] ?? '').toString().trim();

          final incomingAttachments = updateError.attachments.trim();
          final incomingNotes = updateError.notes.trim();
          final incomingResStatus = updateError.resolutionStatus.trim();

          final bool isPlaceholderNote = incomingNotes.isEmpty ||
              incomingNotes == 'Keine Notizen für Fehler';
          final bool existingHasRealNote = existingNotes.isNotEmpty &&
              existingNotes != 'Keine Notizen für Fehler';
          final bool keepExistingStatus =
              incomingResStatus.toLowerCase() == 'open' &&
                  existingResStatus.isNotEmpty &&
                  existingResStatus.toLowerCase() != 'open';

          updateError = updateError.copyWith(
            attachments: incomingAttachments.isEmpty &&
                    existingAttachments.isNotEmpty
                ? existingAttachments
                : updateError.attachments,
            notes: isPlaceholderNote && existingHasRealNote
                ? existingNotes
                : updateError.notes,
            resolutionStatus: keepExistingStatus
                ? existingResStatus
                : updateError.resolutionStatus,
          );
        }

        await db.update(
          'inspection_door_errors',
          updateError.toMap(),
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }
    }

    return await db.insert(
      'inspection_door_errors',
      error.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> deleteInspectionDoorError(int id) async {
    final db = await getDb();
    await db.delete('inspection_door_errors', where: 'id = ?', whereArgs: [id]);
  }

  /// Load all errors recorded for a specific inspection-door record.
  static Future<List<InspectionDoorError>> getErrorsForInspectionDoor(
      int inspectionDoorId) async {
    final db = await getDb();

    final Set<String> existingColumns =
        await _getInspectionDoorErrorsColumns(db);
    final List<String> selectCols = [];
    final List<String> possibleCols = [
      'id',
      'inspectionDoorId',
      'errorId',
      'errorCode',
      'quantity',
      'severity',
      'notes',
      'resolutionStatus'
    ];
    for (final col in possibleCols) {
      if (existingColumns.contains(col)) {
        selectCols.add(col);
      }
    }

    final maps = await db.query(
      'inspection_door_errors',
      columns: selectCols,
      where: 'inspectionDoorId = ?',
      whereArgs: [inspectionDoorId],
    );

    final List<InspectionDoorError> errors = [];
    for (final map in maps) {
      final int? errorId = map['id'] as int?;
      String attachments = '';
      if (errorId != null && existingColumns.contains('attachments')) {
        try {
          final attachmentQuery = await db.query(
            'inspection_door_errors',
            columns: ['attachments'],
            where: 'id = ?',
            whereArgs: [errorId],
          );
          if (attachmentQuery.isNotEmpty) {
            attachments = attachmentQuery.first['attachments'] as String? ?? '';
          }
        } catch (e) {
          print('Error loading attachments for error ID $errorId: $e');
          attachments = await _fetchLargeAttachments(db, errorId);
        }
      }

      final Map<String, dynamic> fullMap = Map<String, dynamic>.from(map);
      fullMap['attachments'] = attachments;
      errors.add(InspectionDoorError.fromMap(fullMap));
    }
    return errors;
  }

  /// Fetches detailed errors joined with error_catalog info for a single inspection door from Main DB.
  static Future<List<Map<String, dynamic>>> getDetailedErrorsForInspectionDoor(
      int inspectionDoorId) async {
    final db = await getDb();

    final Set<String> existingColumns =
        await _getInspectionDoorErrorsColumns(db);
    final List<String> selectCols = [];
    final List<String> possibleCols = [
      'id',
      'inspectionDoorId',
      'errorId',
      'errorCode',
      'quantity',
      'severity',
      'notes',
      'resolutionStatus'
    ];
    for (final col in possibleCols) {
      if (existingColumns.contains(col)) {
        selectCols.add('ide.$col');
      }
    }
    final String selectString = selectCols.join(', ');

    final List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT $selectString,
             COALESCE(ec.code, ide.errorCode, 'UNKNOWN') AS code,
             COALESCE(ec.description, ide.notes, 'Keine Beschreibung') AS description,
             COALESCE(ec.category, '') AS category
      FROM inspection_door_errors ide
      LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
        (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
        (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
      )
      WHERE ide.inspectionDoorId = ?
    ''', [inspectionDoorId]);

    final List<Map<String, dynamic>> finalResults = [];
    for (final row in results) {
      final int? errorId = row['id'] as int?;
      String attachments = '';
      if (errorId != null && existingColumns.contains('attachments')) {
        try {
          final attachmentQuery = await db.query(
            'inspection_door_errors',
            columns: ['attachments'],
            where: 'id = ?',
            whereArgs: [errorId],
          );
          if (attachmentQuery.isNotEmpty) {
            attachments = attachmentQuery.first['attachments'] as String? ?? '';
          }
        } catch (e) {
          print('Error loading attachments for error ID $errorId: $e');
          attachments = await _fetchLargeAttachments(db, errorId);
        }
      }

      final rowWithAttachments = Map<String, dynamic>.from(row);
      rowWithAttachments['attachments'] = attachments;
      finalResults.add(rowWithAttachments);
    }
    return finalResults;
  }

  static String _normalizeCatalogAssetType(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return normalized.isEmpty ? 'door' : normalized;
  }

  /// Inserts or updates an error catalog entry strictly scoped to its `(code, assetType)`.
  /// Different inspection objects (`door`, `window`, `rwa`) are completely independent and
  /// may share identical error codes without ever overwriting each other.
  static Future<int> insertErrorCatalog(ErrorCatalog error) async {
    final db = await getDb();
    final assetType = _normalizeCatalogAssetType(error.assetType);
    final data = error.copyWith(assetType: assetType).toMap();

    if (error.errorId != null) {
      final existingById = await db.query(
        'error_catalog',
        columns: ['errorId', 'code', 'assetType'],
        where: 'errorId = ?',
        whereArgs: [error.errorId],
        limit: 1,
      );
      if (existingById.isNotEmpty) {
        final oldCode = (existingById.first['code'] ?? '').toString().trim();
        final oldAsset = _normalizeCatalogAssetType(
            existingById.first['assetType']?.toString());
        final updateData = Map<String, dynamic>.from(data)..remove('errorId');
        await db.transaction((txn) async {
          await txn.update(
            'error_catalog',
            updateData,
            where: 'errorId = ?',
            whereArgs: [error.errorId],
          );
          if (oldCode.isNotEmpty && oldCode != error.code) {
            final table = oldAsset == 'window'
                ? 'inspection_window_errors'
                : (oldAsset == 'rwa'
                    ? 'inspection_rwa_errors'
                    : 'inspection_door_errors');
            await txn.update(
              table,
              {'errorCode': error.code},
              where: 'errorId = ?',
              whereArgs: [error.errorId],
            );
          }
        });
        return error.errorId!;
      }
    }

    final existingByCodeAndAsset = await db.query(
      'error_catalog',
      columns: ['errorId', 'status'],
      where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
      whereArgs: [error.code, assetType],
      limit: 1,
    );
    if (existingByCodeAndAsset.isNotEmpty) {
      final existingId = existingByCodeAndAsset.first['errorId'] as int;
      final existingStatus =
          (existingByCodeAndAsset.first['status']?.toString() ?? '')
              .trim()
              .toLowerCase();
      final incomingStatus = error.status.trim().toLowerCase();
      if (existingStatus == 'approved' && incomingStatus == 'pending') {
        throw StateError(
            'Katalog-Code "${error.code}" ist bereits offiziell freigegeben und kann nicht als provisorisch überschrieben werden.');
      }
      final updateData = Map<String, dynamic>.from(data)..remove('errorId');
      await db.update(
        'error_catalog',
        updateData,
        where: 'errorId = ?',
        whereArgs: [existingId],
      );
      return existingId;
    }

    return await db.insert(
      'error_catalog',
      data,
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  /// Search error catalog by code or description (optionally scoped by [assetType]).
  static Future<List<ErrorCatalog>> searchErrorCatalog(
    String query, {
    int? limit,
    String? assetType,
  }) async {
    final db = await getDb();
    if (query.trim().isEmpty) {
      return getAllErrorCatalog(assetType: assetType);
    }
    String where =
        '(LOWER(code) LIKE LOWER(?) OR LOWER(description) LIKE LOWER(?))';
    final List<dynamic> whereArgs = ['%$query%', '%$query%'];
    if (assetType != null &&
        assetType.trim().isNotEmpty &&
        assetType.trim().toLowerCase() != 'all') {
      where += " AND LOWER(COALESCE(assetType, 'door')) = ?";
      whereArgs.add(assetType.trim().toLowerCase());
    }
    final maps = await db.query(
      'error_catalog',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'category, code',
      limit: limit,
    );
    return maps.map((m) => ErrorCatalog.fromMap(m)).toList();
  }

  static Future<void> clearErrorCatalog() async {
    final db = await getDb();
    await db.delete('error_catalog');
  }

  /// Merges an inspection result package (.db file) from an inspector into the Master DB.
  /// Uses Job Number (auftragsnummer) and Door Alias as correlation keys.
  static Future<ImportReport> importAndMergePackage(String packagePath) async {
    final masterDb = await getDb();
    final absolutePackagePath = File(packagePath).absolute.path;
    final packageDb = await openDatabase(absolutePackagePath, readOnly: true);

    int newDoorsCount = 0;
    int updatedDoorsCount = 0;
    int newWindowsCount = 0;
    int updatedWindowsCount = 0;
    int newRwaCount = 0;
    int updatedRwaCount = 0;
    int newInspectionsCount = 0;
    int updatedInspectionsCount = 0;
    int totalErrorsImported = 0;
    int totalAttachmentsImported = 0;
    String packageAssetType = 'door';
    final List<DoorChangeItem> doorChanges = [];
    final List<String> newCatalogProposals = [];
    final List<InspectionFileReportItem> fileReports = [];
    final List<DoorConflict> packageDoorConflicts = [];
    final List<LegacyMigrationAudit> legacyAudits = [];
    final List<int> importedInspectionIds = [];

    try {
      int packageVersion = 0;
      try {
        final verResult = await packageDb.rawQuery('PRAGMA user_version');
        if (verResult.isNotEmpty) {
          packageVersion = (verResult.first.values.first as num?)?.toInt() ?? 0;
        }
      } catch (_) {}
      const int targetVersion = LocalDatabaseService.currentDatabaseVersion;

      final Set<String> packageDoorCols =
          await _getTableColumns(packageDb, 'doors');
      final Set<String> packageInspCols =
          await _getTableColumns(packageDb, 'inspections');

      final List<String> convertedProperties = [];
      if (packageDoorCols.contains('lintelHeightUnder1m')) {
        convertedProperties.add(
            'Altes Attribut "lintelHeightUnder1m" (unter 1m) automatisch auf Schema-Standard "lintelHeightInsideOver1m" überführt');
      }
      if (packageDoorCols.contains('lintelHeightOver1m')) {
        convertedProperties.add(
            'Altes Attribut "lintelHeightOver1m" (über 1m) automatisch auf Schema-Standard "lintelHeightInsideOver1m" überführt');
      }
      if (packageDoorCols.contains('customerName')) {
        convertedProperties.add(
            'Metadatum "customerName" in Türzeilen erkannt und kompatibel überführt');
      }
      if (!packageInspCols.contains('orderType')) {
        convertedProperties.add(
            'Fehlende Auftragsphase ("orderType") in Prüfungen automatisch mit "Wartung" initialisiert');
      }
      if (!packageInspCols.contains('isLocked')) {
        convertedProperties.add(
            'Sperrstatus ("isLocked") für Altdaten automatisch mit entsperrt (0) initialisiert');
      }

      await masterDb.transaction((txn) async {
        // 1. Get all data from package
        final pDoors = await packageDb.query('doors');
        final pInspections = await packageDb.query('inspections');
        final pJunctions = await packageDb.query('inspection_doors');

        final List<Map<String, dynamic>> pErrors = [];
        final Set<String> existingColumns =
            await _getInspectionDoorErrorsColumns(packageDb);
        final List<String> selectCols = [];
        final List<String> possibleCols = [
          'id',
          'inspectionDoorId',
          'errorId',
          'errorCode',
          'quantity',
          'severity',
          'notes',
          'resolutionStatus'
        ];
        for (final col in possibleCols) {
          if (existingColumns.contains(col)) {
            selectCols.add(col);
          }
        }

        final rawErrors = await packageDb.query(
          'inspection_door_errors',
          columns: selectCols,
        );
        for (final row in rawErrors) {
          final int? errorId = row['id'] as int?;
          String attachments = '';
          if (errorId != null && existingColumns.contains('attachments')) {
            try {
              final attachmentQuery = await packageDb.query(
                'inspection_door_errors',
                columns: ['attachments'],
                where: 'id = ?',
                whereArgs: [errorId],
              );
              if (attachmentQuery.isNotEmpty) {
                attachments =
                    attachmentQuery.first['attachments'] as String? ?? '';
              }
            } catch (e) {
              print(
                  'Error loading attachments from package for error ID $errorId: $e');
              attachments = await _fetchLargeAttachments(packageDb, errorId);
            }
          }
          final fullRow = Map<String, dynamic>.from(row);
          fullRow['attachments'] = attachments;
          pErrors.add(fullRow);
          if (attachments.isNotEmpty) {
            totalAttachmentsImported++;
          }
        }
        totalErrorsImported = pErrors.length;

        // Import ALL catalog entries (not just Pending) to enable errorId remapping
        final pCatalog = await packageDb.query('error_catalog');
        if (pCatalog.isNotEmpty) {
          convertedProperties.add(
              'ID-Remapping für ${pCatalog.length} Mängelkatalog-Einträge via Fehlercode durchgeführt (FK-Konsistenz)');
        }

        // Check for placeholder properties in doors
        int placeholderApprovalCount = 0;
        int placeholderManufacturerNumCount = 0;
        int placeholderDopCount = 0;
        int placeholderYearCount = 0;
        int placeholderFireProtCount = 0;
        int placeholderSmokeProtCount = 0;
        final List<String> placeholderSampleDoors = [];

        for (final row in pDoors) {
          final doorNum =
              (row['doorNumber'] ?? row['doorAlias'] ?? '').toString().trim();
          bool hasPlaceholder = false;

          final appNo = (row['approvalNumber'] ?? '').toString().trim();
          if (appNo == '?' || appNo.isEmpty) {
            placeholderApprovalCount++;
            hasPlaceholder = true;
          }
          final mfgNo = (row['manufacturerNumber'] ?? '').toString().trim();
          if (mfgNo == '?' || mfgNo.isEmpty) {
            placeholderManufacturerNumCount++;
            hasPlaceholder = true;
          }
          final dop = (row['dopNumber'] ?? '').toString().trim();
          if (dop == '?' || dop.isEmpty) {
            placeholderDopCount++;
            hasPlaceholder = true;
          }
          final year = (row['manufactureYear'] ?? '').toString().trim();
          if (year == '?' || year.isEmpty) {
            placeholderYearCount++;
            hasPlaceholder = true;
          }
          final fp = (row['fireProtection'] ?? '').toString().trim();
          if (fp == '?') {
            placeholderFireProtCount++;
            hasPlaceholder = true;
          }
          final sp = (row['smokeProtection'] ?? '').toString().trim();
          if (sp == '?') {
            placeholderSmokeProtCount++;
            hasPlaceholder = true;
          }

          if (hasPlaceholder &&
              placeholderSampleDoors.length < 8 &&
              doorNum.isNotEmpty) {
            if (!placeholderSampleDoors.contains(doorNum)) {
              placeholderSampleDoors.add(doorNum);
            }
          }
        }

        final Map<String, int> placeholderDoorProperties = {};
        if (placeholderApprovalCount > 0) {
          placeholderDoorProperties['Zulassungsnummer (approvalNumber)'] =
              placeholderApprovalCount;
        }
        if (placeholderManufacturerNumCount > 0) {
          placeholderDoorProperties['Herstellernummer (manufacturerNumber)'] =
              placeholderManufacturerNumCount;
        }
        if (placeholderDopCount > 0) {
          placeholderDoorProperties['Leistungserklärung / DoP (dopNumber)'] =
              placeholderDopCount;
        }
        if (placeholderYearCount > 0) {
          placeholderDoorProperties['Baujahr (manufactureYear)'] =
              placeholderYearCount;
        }
        if (placeholderFireProtCount > 0) {
          placeholderDoorProperties['Brandschutzklasse (fireProtection)'] =
              placeholderFireProtCount;
        }
        if (placeholderSmokeProtCount > 0) {
          placeholderDoorProperties['Rauchschutzklasse (smokeProtection)'] =
              placeholderSmokeProtCount;
        }

        final bool isLegacy =
            packageVersion < targetVersion || convertedProperties.isNotEmpty;
        if (isLegacy) {
          final firstInsp = pInspections.isNotEmpty
              ? pInspections.first
              : <String, dynamic>{};
          final firstJobNum =
              (firstInsp['jobNumber'] ?? firstInsp['auftragsnummer'] ?? '')
                  .toString();
          final firstClient = (firstInsp['clientName'] ?? '').toString();
          final firstAddress = (firstInsp['objectAddress'] ?? '').toString();
          final firstRepairDate = firstInsp['repairDate']?.toString();

          legacyAudits.add(LegacyMigrationAudit(
            fileName: basename(packagePath),
            packageVersion: packageVersion,
            targetVersion: targetVersion,
            jobNumber: firstJobNum,
            clientName: firstClient,
            objectAddress: firstAddress,
            defaultOrderType: 'Wartung',
            repairDate: firstRepairDate,
            newFeatures: const [
              'Mehrstufige Auftragsphasen (Wartung ➔ Reparatur ➔ Erledigt) mit getrenntem Reparaturdatum',
              'Auftragssperre & Schreibschutz (isLocked) für Revisionssicherheit',
              'Erweiterte Sturzhöhen-Parameter (Innen/Außen getrennt, inkl. Messwerte)',
              'Dynamische Dropdown-Optionen mit Whitelist-Validierung',
            ],
            convertedProperties: convertedProperties,
            placeholderDoorProperties: placeholderDoorProperties,
            placeholderSampleDoors: placeholderSampleDoors,
            managerActionHints: const [
              '1. Überprüfen Sie den importierten Auftrag in der Auftragsübersicht (Standardmäßig als Phase "Wartung" angelegt).',
              '2. Öffnen Sie die Türverwaltung im Master-Portal, um bei Bedarf mit "?" markierte Felder (z.B. Zulassungsnummer, Herstellernummer, Baujahr) manuell nachzupflegen.',
              '3. Falls eine Reparatur durchgeführt wurde oder wird, wechseln Sie die Phase auf "Reparatur" bzw. tragen Sie das Reparaturdatum ein.',
              '4. Nach Abschluss aller Nacharbeiten kann der Auftrag über das Schloss-Symbol gesperrt (isLocked) werden.',
            ],
          ));
        }

        // 2. Merge ALL Catalog Entries and build catalogIdMap (packageId → masterId)
        //    Keyed by `(code, assetType)` so Door, Window, and RWA catalogs remain
        //    completely independent and IDs remap accurately across different DBs.
        final masterCatalogColumns =
            await _getTableColumns(txn, 'error_catalog');
        final Map<int, int> catalogIdMap = {};
        for (var row in pCatalog) {
          final packageCatalogId = row['errorId'] as int;
          final code = (row['code']?.toString() ?? '').trim();
          final rawStatus = row['status']?.toString().trim();
          final status = (rawStatus != null && rawStatus.isNotEmpty)
              ? rawStatus
              : 'Approved';
          final description = row['description']?.toString() ?? '';
          final assetType =
              _normalizeCatalogAssetType(row['assetType']?.toString());
          if (code.isEmpty) continue;
          final data = Map<String, dynamic>.from(row)
            ..remove('errorId')
            ..['code'] = code
            ..['status'] = status
            ..['assetType'] = assetType;
          data.removeWhere((key, _) => !masterCatalogColumns.contains(key));

          int masterCatalogId = 0;
          final existing = await txn.query('error_catalog',
              columns: ['errorId'],
              where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
              whereArgs: [code, assetType],
              limit: 1);
          if (existing.isNotEmpty) {
            masterCatalogId = existing.first['errorId'] as int;
            // Only overwrite if the incoming entry is Pending (a new proposal)
            if (status == 'Pending') {
              await txn.update('error_catalog', data,
                  where: "errorId = ? AND status = 'Pending'",
                  whereArgs: [masterCatalogId]);
            }
          } else {
            masterCatalogId = await txn.insert('error_catalog', data,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            if (masterCatalogId <= 0) {
              // Recover real positive ID if INSERT OR IGNORE hit a constraint
              final retry = await txn.query('error_catalog',
                  columns: ['errorId'],
                  where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
                  whereArgs: [code, assetType],
                  limit: 1);
              if (retry.isNotEmpty) {
                masterCatalogId = retry.first['errorId'] as int;
              }
            } else if (status == 'Pending') {
              newCatalogProposals.add('$code: $description');
            }
          }
          if (masterCatalogId > 0) {
            catalogIdMap[packageCatalogId] = masterCatalogId;
          }
        }

        // Build catalogId -> code map for backfilling errorCode across Doors/Windows/RWA
        final Map<int, String> masterIdToCodeGlobal = {};
        final allMasterCatalogRows =
            await txn.query('error_catalog', columns: ['errorId', 'code']);
        for (final cr in allMasterCatalogRows) {
          final eid = cr['errorId'] as int?;
          final c = (cr['code']?.toString() ?? '').trim();
          if (eid != null && c.isNotEmpty) {
            masterIdToCodeGlobal[eid] = c;
          }
        }

        // 3. Merge Inspections FIRST so lockedMasterInspectionIds & lockedPackageInspectionIds
        //    are known before touching Master asset rows (doors, windows, rwa_systems).
        final masterInspectionColumns =
            await _getTableColumns(txn, 'inspections');
        Map<int, int> inspectionIdMap = {};
        final Set<int> lockedMasterInspectionIds = {};
        final Set<int> lockedPackageInspectionIds = {};

        for (var row in pInspections) {
          final jobNum = (row['jobNumber'] ?? row['auftragsnummer'] ?? '')
              .toString()
              .trim();
          final packageId = row['inspectionId'] as int;
          var incomingOrderType = row['orderType']?.toString().trim();
          if (incomingOrderType == null || incomingOrderType.isEmpty) {
            incomingOrderType = 'Wartung';
          }
          final incomingSection = BuildingSectionHelper.normalize(
              row['buildingSection']?.toString());
          final incomingAssetType =
              (row['assetType'] ?? 'door').toString().trim().toLowerCase();
          final effectiveAssetType =
              incomingAssetType.isEmpty ? 'door' : incomingAssetType;

          // Match strictly by (jobNumber, buildingSection, assetType, orderType) ONLY when jobNum is non-empty.
          // Never fall back across different orderTypes (e.g. Reparatur must never overwrite or be blocked by Wartung).
          List<Map<String, dynamic>> existing = [];
          if (jobNum.isNotEmpty) {
            existing = await txn.query(
              'inspections',
              where:
                  "LOWER(TRIM(jobNumber)) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND LOWER(COALESCE(assetType, 'door')) = ? AND LOWER(COALESCE(NULLIF(TRIM(orderType), ''), 'wartung')) = LOWER(?)",
              whereArgs: [
                jobNum,
                incomingSection,
                effectiveAssetType,
                incomingOrderType,
              ],
              limit: 1,
            );
          }

          int masterId;
          final data = Map<String, dynamic>.from(row)
            ..remove('inspectionId')
            ..remove('doorCount')
            ..remove('windowCount')
            ..remove('rwaCount');
          if (jobNum.isNotEmpty) {
            data['jobNumber'] = jobNum;
          }
          data['orderType'] = incomingOrderType;
          data['buildingSection'] = incomingSection;
          data.removeWhere((key, _) => !masterInspectionColumns.contains(key));

          if (existing.isNotEmpty) {
            masterId = existing.first['inspectionId'] as int;
            final bool isMasterLocked = InspectionYearUtils.isInspectionLocked(
                existing.first['isLocked'], existing.first['date']);
            if (isMasterLocked) {
              // Preserve locked Master inspection immutability (Revisionssicherheit)
              lockedMasterInspectionIds.add(masterId);
              lockedPackageInspectionIds.add(packageId);
            } else {
              // Preserve existing Master Craftnote linkage when incoming offline package has none
              final incomingCnStatus =
                  (data['craftnoteSyncStatus']?.toString() ?? '')
                      .trim()
                      .toLowerCase();
              if (incomingCnStatus.isEmpty || incomingCnStatus == 'none') {
                data.remove('craftnoteProjectId');
                data.remove('craftnoteFileId');
                data.remove('craftnoteSyncStatus');
                data.remove('craftnoteLastSyncTime');
              }
              await txn.update('inspections', data,
                  where: 'inspectionId = ?', whereArgs: [masterId]);
              updatedInspectionsCount++;
            }
          } else {
            // Preserve legacy previous-year read-only lock when incoming package omitted isLocked
            if (!row.containsKey('isLocked') &&
                InspectionYearUtils.isPreviousYear(row['date'])) {
              data['isLocked'] = 1;
            }
            masterId = await txn.insert('inspections', data);
            newInspectionsCount++;
          }
          inspectionIdMap[packageId] = masterId;
        }

        // Helper: returns true if an asset in the package is linked ONLY to locked inspections
        bool isPackageAssetLockedOnly(
            int pkgAssetId,
            List<Map<String, dynamic>> pkgJunctions,
            String assetIdCol) {
          if (lockedPackageInspectionIds.isEmpty) return false;
          final linkedInspIds = pkgJunctions
              .where((j) => j[assetIdCol] == pkgAssetId)
              .map((j) => j['inspectionId'] as int?)
              .whereType<int>()
              .toList();
          if (linkedInspIds.isEmpty) {
            return pInspections.isNotEmpty &&
                lockedPackageInspectionIds.length == pInspections.length;
          }
          return linkedInspIds
              .every((id) => lockedPackageInspectionIds.contains(id));
        }

        // 4. Merge Doors and create ID Mapping (Package ID -> Master ID)
        final masterDoorColumns = await _getTableColumns(txn, 'doors');
        Map<int, int> doorIdMap = {};
        for (var row in pDoors) {
          final alias = (row['doorAlias'] as String? ?? '').trim();
          final provAlias = (row['provisionalAlias'] as String? ?? '').trim();
          final packageId = row['id'] as int;
          final incomingDoor = Door.fromMap(row);

          List<Map<String, dynamic>> existing = [];
          if (alias.isNotEmpty) {
            existing = await txn.query(
              'doors',
              where: 'doorAlias = ? OR provisionalAlias = ?',
              whereArgs: [alias, alias],
              limit: 1,
            );
          }
          if (existing.isEmpty && provAlias.isNotEmpty) {
            existing = await txn.query(
              'doors',
              where: 'doorAlias = ? OR provisionalAlias = ?',
              whereArgs: [provAlias, provAlias],
              limit: 1,
            );
          }
          final doorNumber = incomingDoor.doorNumber.trim();
          if (existing.isEmpty &&
              alias.isEmpty &&
              provAlias.isEmpty &&
              doorNumber.isNotEmpty) {
            existing = await txn.query(
              'doors',
              where:
                  "doorNumber = ? AND (doorAlias IS NULL OR TRIM(doorAlias) = '')",
              whereArgs: [doorNumber],
              limit: 1,
            );
          }
          final Door? existingDoor =
              existing.isNotEmpty ? Door.fromMap(existing.first) : null;

          final bool assetLockedOnly =
              isPackageAssetLockedOnly(packageId, pJunctions, 'doorId');

          if (existing.isNotEmpty && assetLockedOnly) {
            // Do not mutate Master door technical specs for locked inspections
            doorIdMap[packageId] = existing.first['id'] as int;
            continue;
          }

          // Detect new custom dropdown options AND safety/technical compliance conflicts
          final dropdownConflicts = DoorValidator.detectDropdownOptionConflicts(
              incomingDoor,
              existing: existingDoor);
          if (dropdownConflicts.isNotEmpty) {
            packageDoorConflicts.addAll(dropdownConflicts);
          }

          bool hasBlockingOrSafetyConflict = false;
          final Set<String> unapprovedDropdownFields =
              dropdownConflicts.map((c) => c.fieldName).toSet();
          if (existingDoor != null) {
            final fieldConflicts =
                DoorValidator.detectConflicts(incomingDoor, existingDoor);
            final safetyOrIdentityConflicts = fieldConflicts
                .where((c) =>
                    c.type == DoorConflictType.safetyFlagChange ||
                    c.type == DoorConflictType.identityCollision)
                .toList();
            if (safetyOrIdentityConflicts.isNotEmpty) {
              packageDoorConflicts.addAll(safetyOrIdentityConflicts);
              hasBlockingOrSafetyConflict = true;
            }
          }

          int masterId;
          final doorMap = incomingDoor.toMap()..remove('id');
          if ((doorMap['doorAlias']?.toString().trim() ?? '').isEmpty) {
            doorMap['doorAlias'] = null;
          }
          final data = <String, dynamic>{};
          for (final entry in doorMap.entries) {
            if (masterDoorColumns.contains(entry.key)) {
              data[entry.key] = entry.value;
            }
          }

          if (existing.isNotEmpty) {
            masterId = existing.first['id'] as int;
            if (!hasBlockingOrSafetyConflict) {
              final safeUpdateData = Map<String, dynamic>.from(data);
              for (final field in unapprovedDropdownFields) {
                safeUpdateData.remove(field);
              }
              if (safeUpdateData.isNotEmpty) {
                await txn.update('doors', safeUpdateData,
                    where: 'id = ?', whereArgs: [masterId]);
                updatedDoorsCount++;
              }
            }
          } else {
            masterId = await txn.insert('doors', data);
            newDoorsCount++;
          }
          doorIdMap[packageId] = masterId;
        }

        // 5. Merge Junctions (inspection_doors)
        final masterJunctionColumns =
            await _getTableColumns(txn, 'inspection_doors');
        Map<int, int> junctionIdMap = {};
        for (var row in pJunctions) {
          final packageId = row['id'] as int;
          final packageDoorId = row['doorId'] as int?;
          final mDoorId = doorIdMap[packageDoorId];
          final mInspId = inspectionIdMap[row['inspectionId']];

          if (mDoorId == null ||
              mInspId == null ||
              lockedMasterInspectionIds.contains(mInspId)) {
            continue;
          }

          final data = Map<String, dynamic>.from(row)
            ..['doorId'] = mDoorId
            ..['inspectionId'] = mInspId
            ..remove('id');
          data.removeWhere((key, _) => !masterJunctionColumns.contains(key));

          final isNewJunction = (await txn.query('inspection_doors',
                  where: 'inspectionId = ? AND doorId = ?',
                  whereArgs: [mInspId, mDoorId],
                  limit: 1))
              .isEmpty;

          // Check if this door/job combo already has a junction
          final existing = await txn.query('inspection_doors',
              where: 'inspectionId = ? AND doorId = ?',
              whereArgs: [mInspId, mDoorId],
              limit: 1);

          int masterId;
          if (existing.isNotEmpty) {
            masterId = existing.first['id'] as int;
            await txn.update('inspection_doors', data,
                where: 'id = ?', whereArgs: [masterId]);
          } else {
            masterId = await txn.insert('inspection_doors', data);
          }
          junctionIdMap[packageId] = masterId;

          // Track door change detail for summary
          if (packageDoorId != null) {
            final doorRow = pDoors.firstWhere((d) => d['id'] == packageDoorId,
                orElse: () => {});
            final alias = doorRow['doorAlias'] as String? ?? '';
            final doorNum = doorRow['doorNumber'] as String? ?? '';
            final roomDesig = doorRow['roomDesignation'] as String? ?? '';
            final floor = doorRow['floor'] as String? ?? '';
            final pos = (doorRow['pos'] as num?)?.toInt();
            final status = row['status'] as String? ?? 'InProgress';

            // Count defects for this junction
            final junctionErrorCount =
                pErrors.where((e) => e['inspectionDoorId'] == packageId).length;

            doorChanges.add(DoorChangeItem(
              doorAlias: alias,
              doorNumber: doorNum,
              roomDesignation: roomDesig,
              floor: floor,
              pos: pos,
              changeType: isNewJunction ? 'new' : 'updated',
              status: status,
              errorCount: junctionErrorCount,
            ));
          }
        }

        // Build reverse lookup: masterCatalogId → code for errorCode population
        final Map<int, String> masterIdToCode = {};
        for (final entry in catalogIdMap.entries) {
          final masterCatId = entry.value;
          // Look up code for this master catalog entry
          final catRow = await txn.query('error_catalog',
              columns: ['code'],
              where: 'errorId = ?',
              whereArgs: [masterCatId],
              limit: 1);
          if (catRow.isNotEmpty) {
            masterIdToCode[masterCatId] = catRow.first['code'] as String? ?? '';
          }
        }

        // 6. Merge Errors — remap errorId via catalogIdMap to prevent FK mismatch
        final masterErrorColumns =
            await _getTableColumns(txn, 'inspection_door_errors');
        for (var row in pErrors) {
          final mJunctionId = junctionIdMap[row['inspectionDoorId']];
          if (mJunctionId == null) continue;

          final packageErrorId = row['errorId'] as int?;
          int? mappedErrorId =
              packageErrorId != null ? catalogIdMap[packageErrorId] : null;
          if (mappedErrorId != null && mappedErrorId <= 0) {
            mappedErrorId = null;
          }

          final String rawErrorCode = row['errorCode'] as String? ?? '';
          if (mappedErrorId == null && rawErrorCode.isNotEmpty) {
            final fallback = await txn.query('error_catalog',
                columns: ['errorId'],
                where:
                    "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'door'",
                whereArgs: [rawErrorCode],
                limit: 1);
            if (fallback.isNotEmpty) {
              mappedErrorId = fallback.first['errorId'] as int;
            }
          }

          final errorCode =
              (mappedErrorId != null ? masterIdToCode[mappedErrorId] : null) ??
                  rawErrorCode;

          final data = Map<String, dynamic>.from(row)
            ..['inspectionDoorId'] = mJunctionId
            ..['errorId'] = mappedErrorId
            ..['errorCode'] = errorCode
            ..remove('id');
          data.removeWhere((key, _) => !masterErrorColumns.contains(key));

          List<Map<String, dynamic>> existingErrors = [];
          if (errorCode.isNotEmpty) {
            existingErrors = await txn.query(
              'inspection_door_errors',
              where: 'inspectionDoorId = ? AND errorCode = ?',
              whereArgs: [mJunctionId, errorCode],
              limit: 1,
            );
          }
          if (existingErrors.isEmpty && mappedErrorId != null) {
            existingErrors = await txn.query(
              'inspection_door_errors',
              where: 'inspectionDoorId = ? AND errorId = ?',
              whereArgs: [mJunctionId, mappedErrorId],
              limit: 1,
            );
          }

          if (existingErrors.isNotEmpty) {
            final existingMasterErrorId = existingErrors.first['id'] as int;
            await txn.update(
              'inspection_door_errors',
              data,
              where: 'id = ?',
              whereArgs: [existingMasterErrorId],
            );
          } else {
            await txn.insert(
              'inspection_door_errors',
              data,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }

        // 7. Merge RWA Systems & Inspections if present in package
        final packageTables = (await packageDb
                .rawQuery("SELECT name FROM sqlite_master WHERE type='table'"))
            .map((r) => r['name'] as String)
            .toSet();

        if (packageTables.contains('rwa_systems')) {
          final pRwaSystems = await packageDb.query('rwa_systems');
          final pRwaJunctions = packageTables.contains('inspection_rwa')
              ? await packageDb.query('inspection_rwa')
              : <Map<String, dynamic>>[];
          final pRwaSettings = packageTables.contains('inspection_rwa_settings')
              ? await packageDb.query('inspection_rwa_settings')
              : <Map<String, dynamic>>[];

          final List<Map<String, dynamic>> pRwaErrors = [];
          if (packageTables.contains('inspection_rwa_errors')) {
            final rwaErrCols =
                await _getTableColumns(packageDb, 'inspection_rwa_errors');
            final rwaSelectCols = [
              'id',
              'inspectionRwaId',
              'settingName',
              'errorId',
              'errorCode',
              'quantity',
              'severity',
              'notes',
              'resolutionStatus',
            ].where((c) => rwaErrCols.contains(c)).toList();

            final rawRwaErrors = await packageDb.query(
              'inspection_rwa_errors',
              columns: rwaSelectCols,
            );
            for (final row in rawRwaErrors) {
              final int? errId = row['id'] as int?;
              String attachments = '';
              if (errId != null && rwaErrCols.contains('attachments')) {
                try {
                  final attQuery = await packageDb.query(
                    'inspection_rwa_errors',
                    columns: ['attachments'],
                    where: 'id = ?',
                    whereArgs: [errId],
                  );
                  if (attQuery.isNotEmpty) {
                    attachments =
                        attQuery.first['attachments'] as String? ?? '';
                  }
                } catch (_) {
                  attachments = await _fetchLargeAttachments(
                    packageDb,
                    errId,
                    tableName: 'inspection_rwa_errors',
                  );
                }
              }
              final fullRow = Map<String, dynamic>.from(row);
              fullRow['attachments'] = attachments;
              pRwaErrors.add(fullRow);
              if (attachments.isNotEmpty) {
                totalAttachmentsImported++;
              }
            }
            totalErrorsImported += pRwaErrors.length;
          }

          final masterRwaColumns = await _getTableColumns(txn, 'rwa_systems');
          final Map<int, int> rwaIdMap = {};

          for (final row in pRwaSystems) {
            final packageRwaId = row['id'] as int;
            final alias = (row['systemAlias'] as String? ?? '').trim();
            final provAlias = (row['provisionalAlias'] as String? ?? '').trim();

            List<Map<String, dynamic>> existingRwa = [];
            if (alias.isNotEmpty) {
              existingRwa = await txn.query('rwa_systems',
                  where: 'systemAlias = ? OR provisionalAlias = ?',
                  whereArgs: [alias, alias],
                  limit: 1);
            }
            if (existingRwa.isEmpty && provAlias.isNotEmpty) {
              existingRwa = await txn.query('rwa_systems',
                  where: 'systemAlias = ? OR provisionalAlias = ?',
                  whereArgs: [provAlias, provAlias],
                  limit: 1);
            }

            final data = Map<String, dynamic>.from(row)..remove('id');
            if ((data['systemAlias']?.toString().trim() ?? '').isEmpty) {
              data['systemAlias'] = null;
            }
            data.removeWhere((key, _) => !masterRwaColumns.contains(key));

            final bool rwaLockedOnly = isPackageAssetLockedOnly(
                packageRwaId, pRwaJunctions, 'rwaSystemId');

            int mRwaId;
            if (existingRwa.isNotEmpty) {
              mRwaId = existingRwa.first['id'] as int;
              if (!rwaLockedOnly) {
                await txn.update('rwa_systems', data,
                    where: 'id = ?', whereArgs: [mRwaId]);
                updatedRwaCount++;
              }
            } else {
              mRwaId = await txn.insert('rwa_systems', data);
              newRwaCount++;
            }
            rwaIdMap[packageRwaId] = mRwaId;

            final rwaAlias = alias.isNotEmpty
                ? alias
                : (provAlias.isNotEmpty ? provAlias : 'RWA-$packageRwaId');
            final rwaNum = row['systemNumber'] as String? ?? '';
            final rwaLocation = [
              if (row['building'] != null &&
                  row['building'].toString().isNotEmpty)
                row['building'].toString(),
              if (row['floor'] != null && row['floor'].toString().isNotEmpty)
                row['floor'].toString(),
              if (row['room'] != null && row['room'].toString().isNotEmpty)
                row['room'].toString(),
            ].join(' / ');
            final linkedPkgJunctionIds = pRwaJunctions
                .where((j) => j['rwaSystemId'] == packageRwaId)
                .map((j) => j['id'])
                .toSet();
            final rwaErrCount = pRwaErrors
                .where(
                    (e) => linkedPkgJunctionIds.contains(e['inspectionRwaId']))
                .length;
            doorChanges.add(DoorChangeItem(
              doorAlias: rwaAlias,
              doorNumber: rwaNum.isNotEmpty ? rwaNum : rwaAlias,
              roomDesignation:
                  rwaLocation.isNotEmpty ? rwaLocation : 'RWA-Anlage',
              floor: row['floor'] as String? ?? '',
              changeType: existingRwa.isNotEmpty ? 'updated' : 'new',
              status: 'Geprüft',
              errorCount: rwaErrCount,
              assetType: 'rwa',
            ));
          }

          final masterRwaJunctionCols =
              await _getTableColumns(txn, 'inspection_rwa');
          final Map<int, int> rwaJunctionIdMap = {};

          for (final row in pRwaJunctions) {
            final packageJId = row['id'] as int;
            final pRwaId = row['rwaSystemId'] as int?;
            final mRwaId = rwaIdMap[pRwaId];
            final mInspId = inspectionIdMap[row['inspectionId']];
            if (mRwaId == null ||
                mInspId == null ||
                lockedMasterInspectionIds.contains(mInspId)) {
              continue;
            }

            final data = Map<String, dynamic>.from(row)
              ..['rwaSystemId'] = mRwaId
              ..['inspectionId'] = mInspId
              ..remove('id');
            data.removeWhere((key, _) => !masterRwaJunctionCols.contains(key));

            final existingJ = await txn.query('inspection_rwa',
                where: 'inspectionId = ? AND rwaSystemId = ?',
                whereArgs: [mInspId, mRwaId],
                limit: 1);
            int mJId;
            if (existingJ.isNotEmpty) {
              mJId = existingJ.first['id'] as int;
              await txn.update('inspection_rwa', data,
                  where: 'id = ?', whereArgs: [mJId]);
            } else {
              mJId = await txn.insert('inspection_rwa', data);
            }
            rwaJunctionIdMap[packageJId] = mJId;
          }

          final masterRwaSettingCols =
              await _getTableColumns(txn, 'inspection_rwa_settings');
          for (final row in pRwaSettings) {
            final mJId = rwaJunctionIdMap[row['inspectionRwaId']];
            if (mJId == null) continue;

            final data = Map<String, dynamic>.from(row)
              ..['inspectionRwaId'] = mJId
              ..remove('id');
            data.removeWhere((key, _) => !masterRwaSettingCols.contains(key));

            final sName = row['settingName'] as String? ?? '';
            final existingS = await txn.query('inspection_rwa_settings',
                where: 'inspectionRwaId = ? AND settingName = ?',
                whereArgs: [mJId, sName],
                limit: 1);
            if (existingS.isNotEmpty) {
              await txn.update('inspection_rwa_settings', data,
                  where: 'id = ?', whereArgs: [existingS.first['id']]);
            } else {
              await txn.insert('inspection_rwa_settings', data);
            }
          }

          final masterRwaErrorCols =
              await _getTableColumns(txn, 'inspection_rwa_errors');
          for (final row in pRwaErrors) {
            final mJId = rwaJunctionIdMap[row['inspectionRwaId']];
            if (mJId == null) continue;

            var code = (row['errorCode'] as String? ?? '').trim();
            final packageRwaErrorId = row['errorId'] as int?;
            int? mappedRwaErrorId = packageRwaErrorId != null
                ? catalogIdMap[packageRwaErrorId]
                : null;
            if (mappedRwaErrorId != null && mappedRwaErrorId <= 0) {
              mappedRwaErrorId = null;
            }
            if (code.isEmpty && mappedRwaErrorId != null) {
              code = masterIdToCodeGlobal[mappedRwaErrorId] ?? '';
            }
            if (mappedRwaErrorId == null && code.isNotEmpty) {
              final rwaCatFallback = await txn.query(
                'error_catalog',
                columns: ['errorId'],
                where:
                    "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'rwa'",
                whereArgs: [code],
                limit: 1,
              );
              if (rwaCatFallback.isNotEmpty) {
                mappedRwaErrorId = rwaCatFallback.first['errorId'] as int;
              }
            }

            final data = Map<String, dynamic>.from(row)
              ..['inspectionRwaId'] = mJId
              ..['errorId'] = mappedRwaErrorId
              ..['errorCode'] = code
              ..remove('id');
            data.removeWhere((key, _) => !masterRwaErrorCols.contains(key));

            final sName = row['settingName'] as String? ?? '';
            List<Map<String, dynamic>> existingErr = [];
            if (code.isNotEmpty) {
              existingErr = await txn.query('inspection_rwa_errors',
                  where:
                      'inspectionRwaId = ? AND settingName = ? AND errorCode = ?',
                  whereArgs: [mJId, sName, code],
                  limit: 1);
            } else {
              final errNotes = (row['notes']?.toString() ?? '').trim();
              existingErr = await txn.query('inspection_rwa_errors',
                  where:
                      "inspectionRwaId = ? AND settingName = ? AND (errorCode IS NULL OR errorCode = '') AND COALESCE(notes, '') = ?",
                  whereArgs: [mJId, sName, errNotes],
                  limit: 1);
            }
            if (existingErr.isNotEmpty) {
              await txn.update('inspection_rwa_errors', data,
                  where: 'id = ?', whereArgs: [existingErr.first['id']]);
            } else {
              await txn.insert('inspection_rwa_errors', data);
            }
          }
        }

        // 8. Merge Windows, Junctions & Errors if present in package (P1-1)
        if (packageTables.contains('windows')) {
          final pWindows = await packageDb.query('windows');
          final pWindowJunctions = packageTables.contains('inspection_windows')
              ? await packageDb.query('inspection_windows')
              : <Map<String, dynamic>>[];

          final List<Map<String, dynamic>> pWindowErrors = [];
          if (packageTables.contains('inspection_window_errors')) {
            final winErrCols =
                await _getTableColumns(packageDb, 'inspection_window_errors');
            final winSelectCols = [
              'id',
              'inspectionWindowId',
              'errorId',
              'errorCode',
              'quantity',
              'severity',
              'notes',
              'resolutionStatus',
            ].where((c) => winErrCols.contains(c)).toList();

            final rawWinErrors = await packageDb.query(
              'inspection_window_errors',
              columns: winSelectCols,
            );
            for (final row in rawWinErrors) {
              final int? errId = row['id'] as int?;
              String attachments = '';
              if (errId != null && winErrCols.contains('attachments')) {
                try {
                  final attQuery = await packageDb.query(
                    'inspection_window_errors',
                    columns: ['attachments'],
                    where: 'id = ?',
                    whereArgs: [errId],
                  );
                  if (attQuery.isNotEmpty) {
                    attachments =
                        attQuery.first['attachments'] as String? ?? '';
                  }
                } catch (_) {
                  attachments = await _fetchLargeAttachments(
                    packageDb,
                    errId,
                    tableName: 'inspection_window_errors',
                  );
                }
              }
              final fullRow = Map<String, dynamic>.from(row);
              fullRow['attachments'] = attachments;
              pWindowErrors.add(fullRow);
              if (attachments.isNotEmpty) {
                totalAttachmentsImported++;
              }
            }
            totalErrorsImported += pWindowErrors.length;
          }

          final masterWindowCols = await _getTableColumns(txn, 'windows');
          final Map<int, int> windowIdMap = {};
          for (final row in pWindows) {
            final packageWinId = row['id'] as int;
            final alias = (row['windowAlias'] as String? ?? '').trim();
            final provAlias = (row['provisionalAlias'] as String? ?? '').trim();
            final winNumber = (row['windowNumber'] as String? ?? '').trim();

            List<Map<String, dynamic>> existingWin = [];
            if (alias.isNotEmpty) {
              existingWin = await txn.query(
                'windows',
                columns: ['id'],
                where: 'windowAlias = ? OR provisionalAlias = ?',
                whereArgs: [alias, alias],
                limit: 1,
              );
            }
            if (existingWin.isEmpty && provAlias.isNotEmpty) {
              existingWin = await txn.query(
                'windows',
                columns: ['id'],
                where: 'windowAlias = ? OR provisionalAlias = ?',
                whereArgs: [provAlias, provAlias],
                limit: 1,
              );
            }
            if (existingWin.isEmpty &&
                winNumber.isNotEmpty &&
                alias.isEmpty &&
                provAlias.isEmpty) {
              existingWin = await txn.query(
                'windows',
                columns: ['id'],
                where:
                    "windowNumber = ? AND (windowAlias IS NULL OR TRIM(windowAlias) = '')",
                whereArgs: [winNumber],
                limit: 1,
              );
            }

            final data = Map<String, dynamic>.from(row)..remove('id');
            if ((data['windowAlias']?.toString().trim() ?? '').isEmpty) {
              data['windowAlias'] = null;
            }
            data.removeWhere((key, _) => !masterWindowCols.contains(key));

            final bool winLockedOnly = isPackageAssetLockedOnly(
                packageWinId, pWindowJunctions, 'windowId');

            int mWinId;
            if (existingWin.isNotEmpty) {
              mWinId = existingWin.first['id'] as int;
              if (!winLockedOnly) {
                await txn.update('windows', data,
                    where: 'id = ?', whereArgs: [mWinId]);
                updatedWindowsCount++;
              }
            } else {
              mWinId = await txn.insert('windows', data);
              newWindowsCount++;
            }
            windowIdMap[packageWinId] = mWinId;
          }

          final masterWinJunctionCols =
              await _getTableColumns(txn, 'inspection_windows');
          final Map<int, int> windowJunctionIdMap = {};
          for (final row in pWindowJunctions) {
            final packageJId = row['id'] as int;
            final packageWinId = row['windowId'] as int?;
            final mWinId =
                packageWinId != null ? windowIdMap[packageWinId] : null;
            final mInspId = inspectionIdMap[row['inspectionId']];
            if (mWinId == null ||
                mInspId == null ||
                lockedMasterInspectionIds.contains(mInspId)) {
              continue;
            }

            final data = Map<String, dynamic>.from(row)
              ..['windowId'] = mWinId
              ..['inspectionId'] = mInspId
              ..remove('id');
            data.removeWhere((key, _) => !masterWinJunctionCols.contains(key));

            final existingJ = await txn.query(
              'inspection_windows',
              columns: ['id'],
              where: 'inspectionId = ? AND windowId = ?',
              whereArgs: [mInspId, mWinId],
              limit: 1,
            );
            int mJId;
            final bool isNewJ = existingJ.isEmpty;
            if (!isNewJ) {
              mJId = existingJ.first['id'] as int;
              await txn.update('inspection_windows', data,
                  where: 'id = ?', whereArgs: [mJId]);
            } else {
              mJId = await txn.insert('inspection_windows', data);
            }
            windowJunctionIdMap[packageJId] = mJId;

            final winRow = pWindows.firstWhere((w) => w['id'] == packageWinId,
                orElse: () => {});
            final wAlias = (winRow['windowAlias'] as String? ??
                    winRow['provisionalAlias'] as String? ??
                    'WIN-$packageWinId')
                .trim();
            final wNum = (winRow['windowNumber'] as String? ?? '').trim();
            final wRoom = (winRow['roomDesignation'] as String? ?? '').trim();
            final wFloor = (winRow['floor'] as String? ?? '').trim();
            final jErrCount = pWindowErrors
                .where((e) => e['inspectionWindowId'] == packageJId)
                .length;

            doorChanges.add(DoorChangeItem(
              doorAlias: wAlias,
              doorNumber: wNum.isNotEmpty ? wNum : wAlias,
              roomDesignation: wRoom.isNotEmpty ? wRoom : 'Fenster',
              floor: wFloor,
              changeType: isNewJ ? 'new' : 'updated',
              status: row['status'] as String? ?? 'Inspected',
              errorCount: jErrCount,
              assetType: 'window',
            ));
          }

          final masterWinErrorCols =
              await _getTableColumns(txn, 'inspection_window_errors');
          for (final row in pWindowErrors) {
            final mJId = windowJunctionIdMap[row['inspectionWindowId']];
            if (mJId == null) continue;

            final packageErrId = row['errorId'] as int?;
            int? mappedErrorId =
                packageErrId != null ? catalogIdMap[packageErrId] : null;
            if (mappedErrorId != null && mappedErrorId <= 0) {
              mappedErrorId = null;
            }
            final rawCode = row['errorCode'] as String? ?? '';
            if (mappedErrorId == null && rawCode.isNotEmpty) {
              final winCatFallback = await txn.query(
                'error_catalog',
                columns: ['errorId'],
                where:
                    "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'window'",
                whereArgs: [rawCode],
                limit: 1,
              );
              if (winCatFallback.isNotEmpty) {
                mappedErrorId = winCatFallback.first['errorId'] as int;
              }
            }
            final errorCode = (mappedErrorId != null
                    ? masterIdToCode[mappedErrorId]
                    : null) ??
                rawCode;

            final data = Map<String, dynamic>.from(row)
              ..['inspectionWindowId'] = mJId
              ..['errorId'] = mappedErrorId
              ..['errorCode'] = errorCode
              ..remove('id');
            data.removeWhere((key, _) => !masterWinErrorCols.contains(key));

            List<Map<String, dynamic>> existingErr = [];
            if (errorCode.isNotEmpty) {
              existingErr = await txn.query(
                'inspection_window_errors',
                columns: ['id'],
                where: 'inspectionWindowId = ? AND errorCode = ?',
                whereArgs: [mJId, errorCode],
                limit: 1,
              );
            }
            if (existingErr.isEmpty && mappedErrorId != null) {
              existingErr = await txn.query(
                'inspection_window_errors',
                columns: ['id'],
                where: 'inspectionWindowId = ? AND errorId = ?',
                whereArgs: [mJId, mappedErrorId],
                limit: 1,
              );
            }
            if (existingErr.isNotEmpty) {
              await txn.update('inspection_window_errors', data,
                  where: 'id = ?', whereArgs: [existingErr.first['id']]);
            } else {
              await txn.insert('inspection_window_errors', data);
            }
          }
        }

        // Never auto-consolidate phases on package import: Wartung & Reparatur remain
        // distinct until the Manager explicitly marks an Auftrag as 'Erledigt'.
        importedInspectionIds.addAll(inspectionIdMap.values.toSet());

        packageAssetType = 'door';
        if (pInspections.isNotEmpty &&
            pInspections.first['assetType'] != null) {
          packageAssetType =
              pInspections.first['assetType'].toString().toLowerCase();
        } else if (newRwaCount + updatedRwaCount > 0 &&
            newDoorsCount + updatedDoorsCount == 0 &&
            newWindowsCount + updatedWindowsCount == 0) {
          packageAssetType = 'rwa';
        } else if (newWindowsCount + updatedWindowsCount > 0 &&
            newDoorsCount + updatedDoorsCount == 0) {
          packageAssetType = 'window';
        }

        fileReports.add(InspectionFileReportItem(
          fileName: basename(packagePath),
          clientName: pInspections.isNotEmpty
              ? (pInspections.first['clientName'] as String? ?? '')
              : '',
          objectAddress: pInspections.isNotEmpty
              ? (pInspections.first['objectAddress'] as String? ?? '')
              : '',
          jobNumber: pInspections.isNotEmpty
              ? (pInspections.first['jobNumber'] as String? ?? '')
              : '',
          inspectionDate: pInspections.isNotEmpty
              ? (pInspections.first['date'] as String? ?? '')
              : '',
          assetType: packageAssetType,
          newDoorsCount: newDoorsCount,
          updatedDoorsCount: updatedDoorsCount,
          newWindowsCount: newWindowsCount,
          updatedWindowsCount: updatedWindowsCount,
          newRwaCount: newRwaCount,
          updatedRwaCount: updatedRwaCount,
          defectsRecordedCount: totalErrorsImported,
          attachmentsCount: totalAttachmentsImported,
          doorChanges: doorChanges,
          status: 'Erfolgreich',
        ));
      });

      return ImportReport(
        packageName: basename(packagePath),
        importedAt: DateTime.now(),
        assetType: packageAssetType,
        newDoorsCount: newDoorsCount,
        updatedDoorsCount: updatedDoorsCount,
        newWindowsCount: newWindowsCount,
        updatedWindowsCount: updatedWindowsCount,
        newRwaCount: newRwaCount,
        updatedRwaCount: updatedRwaCount,
        newInspectionsCount: newInspectionsCount,
        updatedInspectionsCount: updatedInspectionsCount,
        totalErrorsImported: totalErrorsImported,
        totalAttachmentsImported: totalAttachmentsImported,
        doorChanges: doorChanges,
        newCatalogProposals: newCatalogProposals,
        fileReports: fileReports,
        doorConflicts: packageDoorConflicts,
        legacyAudits: legacyAudits,
        importedInspectionIds: importedInspectionIds,
      );
    } finally {
      await packageDb.close();
    }
  }

  static Future<Set<String>> _getTableColumns(
      DatabaseExecutor db, String tableName) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info($tableName)');
      return rows.map((r) => r['name'] as String).toSet();
    } catch (_) {
      return {};
    }
  }

  static String _cleanCatalogDesc(String text) {
    return text
        .replaceFirst(
            RegExp(r'^(Hinweis|Mangel):\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^[xX]\s+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
  }

  static Future<ImportResult> mergeErrorCatalog(
    List<ErrorCatalog> errors, {
    bool autoResolve = false,
  }) async {
    final db = await getDb();

    return await db.transaction<ImportResult>((txn) async {
      final existingRows = await txn.query('error_catalog');
      final existingByCode = <String, ErrorCatalog>{};
      final existingByDescription = <String, ErrorCatalog>{};

      for (final row in existingRows) {
        final item = ErrorCatalog.fromMap(row);
        final assetKey = _normalizeCatalogAssetType(item.assetType);
        existingByCode['$assetKey|${item.code.toLowerCase()}'] = item;
        final cleanDesc = _cleanCatalogDesc(item.description);
        if (cleanDesc.isNotEmpty) {
          existingByDescription['$assetKey|$cleanDesc'] = item;
        }
      }

      int insertedCount = 0;
      int duplicateCount = 0;
      final conflicts = <ImportConflict>[];

      for (final error in errors) {
        final assetKey = _normalizeCatalogAssetType(error.assetType);
        final normalizedError = error.copyWith(assetType: assetKey);
        final cleanIncomingDesc =
            _cleanCatalogDesc(normalizedError.description);
        final codeKey = '$assetKey|${normalizedError.code.toLowerCase()}';
        final existingForCode = existingByCode[codeKey];

        if (existingForCode != null) {
          final cleanExistingDesc =
              _cleanCatalogDesc(existingForCode.description);
          if (cleanExistingDesc == cleanIncomingDesc) {
            duplicateCount++;
            continue;
          }
          if (autoResolve) {
            await txn.update(
              'error_catalog',
              {
                'description': normalizedError.description,
                'category': normalizedError.category,
                'severity': normalizedError.severity,
              },
              where: 'errorId = ?',
              whereArgs: [existingForCode.errorId],
            );
            duplicateCount++;
            continue;
          }
          conflicts.add(ImportConflict(
            code: normalizedError.code,
            description: normalizedError.description,
            incoming: normalizedError,
            existing: existingForCode,
            reason:
                'Bestehender Eintrag mit Code "${normalizedError.code}" hat andere Beschreibung ("${existingForCode.description}")',
          ));
          continue;
        }

        final descKey = '$assetKey|$cleanIncomingDesc';
        final existingForDescription = cleanIncomingDesc.isNotEmpty
            ? existingByDescription[descKey]
            : null;
        if (existingForDescription != null &&
            existingForDescription.code.toLowerCase() !=
                normalizedError.code.toLowerCase() &&
            cleanIncomingDesc.length > 5) {
          if (autoResolve) {
            final insId = await txn.insert(
              'error_catalog',
              normalizedError.toMap()..remove('errorId'),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            if (insId > 0) insertedCount++;
            continue;
          }
          conflicts.add(ImportConflict(
            code: normalizedError.code,
            description: normalizedError.description,
            incoming: normalizedError,
            existing: existingForDescription,
            reason:
                'Bestehender Eintrag mit identischer Beschreibung hat anderen Code (${existingForDescription.code})',
          ));
          continue;
        }

        final insId = await txn.insert(
          'error_catalog',
          normalizedError.toMap()..remove('errorId'),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (insId > 0) insertedCount++;
        existingByCode[codeKey] = normalizedError;
        if (cleanIncomingDesc.isNotEmpty) {
          existingByDescription[descKey] = normalizedError;
        }
      }

      return ImportResult(
        insertedCount: insertedCount,
        duplicateCount: duplicateCount,
        conflicts: conflicts,
      );
    });
  }

  static Future<void> applyConflictResolutions(
      List<ConflictResolution> resolutions) async {
    final db = await getDb();
    await db.transaction((txn) async {
      for (final resolution in resolutions) {
        switch (resolution.action) {
          case ResolutionAction.keepExisting:
            break;
          case ResolutionAction.replaceExisting:
            final targetAssetType = _normalizeCatalogAssetType(
                resolution.conflict.incoming.assetType);
            final targetCode = (resolution.newCode?.trim().isNotEmpty == true)
                ? resolution.newCode!.trim()
                : (resolution.conflict.existing?.code.trim().isNotEmpty == true
                    ? resolution.conflict.existing!.code.trim()
                    : resolution.conflict.code);
            final replaceData = resolution.conflict.incoming
                .copyWith(code: targetCode, assetType: targetAssetType)
                .toMap()
              ..remove('errorId');
            final existingId = resolution.conflict.existing?.errorId;
            if (existingId != null && existingId > 0) {
              await txn.update(
                'error_catalog',
                replaceData,
                where: 'errorId = ?',
                whereArgs: [existingId],
              );
            } else {
              await txn.update(
                'error_catalog',
                replaceData,
                where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
                whereArgs: [targetCode, targetAssetType],
              );
            }
            break;
          case ResolutionAction.addAsNew:
            final targetAssetType = _normalizeCatalogAssetType(
                resolution.conflict.incoming.assetType);
            final newError = resolution.conflict.incoming.copyWith(
              code: resolution.newCode ?? '${resolution.conflict.code}_new',
              assetType: targetAssetType,
            );
            await txn.insert(
              'error_catalog',
              newError.toMap()..remove('errorId'),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            break;
          case ResolutionAction.skip:
            break;
        }
      }
    });

    // In debug mode, persist changes to dynamic temp error catalog without modifying default repository files
    await saveDynamicErrorCatalog();
  }

  /// Exports current error catalog to dynamic temp file (in debug mode) or external JSON file on disk.
  /// Never modifies git-tracked default files in the project root.
  static Future<void> saveDynamicErrorCatalog() async {
    try {
      final allErrors = await getAllErrorCatalog(assetType: 'door');
      final map = <String, dynamic>{};
      for (final e in allErrors) {
        map[e.code] = {
          'description': e.description,
          'category': e.category,
          'severity': e.severity,
          'recommendation': e.recommendation,
          'normReference': e.normReference,
          'status': e.status,
        };
      }
      final dbPath = await getDatabasesPath();
      final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));
      if (!await externalDir.exists()) {
        await externalDir.create(recursive: true);
      }
      final encoder = const JsonEncoder.withIndent('  ');
      final content = encoder.convert(map);

      if (kDebugMode && !Platform.environment.containsKey('FLUTTER_TEST')) {
        final tempFile =
            File(join(externalDir.path, 'temp_error_catalog.json'));
        await tempFile.writeAsString(content);
        print(
            '[Catalog] (Debug) Saved dynamic error catalog to ${tempFile.path}');
      } else if (!kDebugMode) {
        final externalFile = File(join(externalDir.path, 'error_catalog.json'));
        await externalFile.writeAsString(content);
        print('[Catalog] Saved external error catalog to ${externalFile.path}');
      }
    } catch (e) {
      print('[Catalog] Error saving dynamic error catalog: $e');
    }
  }

  /// Retrieves or creates a legacy defect entry under category 'Altdaten'
  /// with continuous letter-prefixed numbering (ALT-001, ALT-002, ...)
  /// and status 'Historical' so it does not interfere with the official catalog.
  static Future<ErrorCatalog> getOrCreateLegacyError(
    String rawDescription, {
    String assetType = 'door',
  }) async {
    final db = await getDb();
    final normalizedAsset = _normalizeCatalogAssetType(assetType);
    final cleanDesc = rawDescription.trim().isEmpty
        ? 'Sonstiger historischer Mangel / Altdaten'
        : rawDescription.trim();

    // 1. Check if an entry with this exact description already exists under 'Altdaten' for this assetType
    final existing = await db.query(
      'error_catalog',
      where:
          "category = 'Altdaten' AND LOWER(COALESCE(assetType, 'door')) = ? AND LOWER(TRIM(description)) = LOWER(?)",
      whereArgs: [normalizedAsset, cleanDesc],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return ErrorCatalog.fromMap(existing.first);
    }

    // 2. Query all existing ALT-xxx codes for this assetType to compute the next continuous sequence number
    final allLegacy = await db.query(
      'error_catalog',
      columns: ['code'],
      where:
          "category = 'Altdaten' AND LOWER(COALESCE(assetType, 'door')) = ? AND code LIKE 'ALT-%'",
      whereArgs: [normalizedAsset],
    );

    int maxNum = 0;
    final regex = RegExp(r'^ALT-(\d+)$', caseSensitive: false);
    for (final row in allLegacy) {
      final codeStr = row['code'] as String? ?? '';
      final match = regex.firstMatch(codeStr);
      if (match != null) {
        final num = int.tryParse(match.group(1)!) ?? 0;
        if (num > maxNum) {
          maxNum = num;
        }
      }
    }

    final nextNum = maxNum + 1;
    final nextCode = 'ALT-${nextNum.toString().padLeft(3, '0')}';

    final legacyError = ErrorCatalog(
      code: nextCode,
      description: cleanDesc,
      category: 'Altdaten',
      severity: 'medium',
      status: 'Historical',
      assetType: normalizedAsset,
    );

    final id = await db.insert('error_catalog', legacyError.toMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore);
    if (id > 0) {
      return legacyError.copyWith(errorId: id);
    }

    final retry = await db.query(
      'error_catalog',
      where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
      whereArgs: [nextCode, normalizedAsset],
      limit: 1,
    );
    if (retry.isNotEmpty) {
      return ErrorCatalog.fromMap(retry.first);
    }
    return legacyError;
  }

  /// System fallback for generic unknown historical defect columns.
  static Future<ErrorCatalog> getOrCreateFallbackLegacyError() async {
    return getOrCreateLegacyError('Sonstiger historischer Mangel / Altdaten');
  }

  /// Records a successful API upload for later reference/deletion
  static Future<void> recordApiUpload(
      String jobNumber, String fileName, int documentId) async {
    final db = await getDb();
    await db.insert('api_uploads', {
      'jobNumber': jobNumber,
      'fileName': fileName,
      'documentId': documentId,
      'uploadDate': DateTime.now().toIso8601String(),
    });
  }

  /// Deletes specific inspections and all associated multi-asset data
  /// (Door/Window/RWA junctions, checklist settings, defect rows, and orphaned assets).
  static Future<void> deleteInspections(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await getDb();
    final idString = ids.join(',');

    await db.transaction((txn) async {
      // 1. Delete associated Door errors & junctions
      await txn.execute('''
        DELETE FROM inspection_door_errors 
        WHERE inspectionDoorId IN (SELECT id FROM inspection_doors WHERE inspectionId IN ($idString))
      ''');
      await txn.delete('inspection_doors',
          where: 'inspectionId IN ($idString)');

      // 2. Delete associated Window errors & junctions
      await txn.execute('''
        DELETE FROM inspection_window_errors
        WHERE inspectionWindowId IN (SELECT id FROM inspection_windows WHERE inspectionId IN ($idString))
      ''');
      await txn.delete('inspection_windows',
          where: 'inspectionId IN ($idString)');

      // 3. Delete associated RWA errors, checklist settings & junctions
      await txn.execute('''
        DELETE FROM inspection_rwa_errors
        WHERE inspectionRwaId IN (SELECT id FROM inspection_rwa WHERE inspectionId IN ($idString))
      ''');
      await txn.execute('''
        DELETE FROM inspection_rwa_settings
        WHERE inspectionRwaId IN (SELECT id FROM inspection_rwa WHERE inspectionId IN ($idString))
      ''');
      await txn.delete('inspection_rwa', where: 'inspectionId IN ($idString)');

      // 4. Delete the job records themselves
      await txn.delete('inspections', where: 'inspectionId IN ($idString)');

      // 5. Clean up orphaned master assets no longer linked to any remaining inspection
      await txn.execute('''
        DELETE FROM doors 
        WHERE id NOT IN (SELECT DISTINCT doorId FROM inspection_doors WHERE doorId IS NOT NULL)
      ''');
      await txn.execute('''
        DELETE FROM windows
        WHERE id NOT IN (SELECT DISTINCT windowId FROM inspection_windows WHERE windowId IS NOT NULL)
      ''');
      await txn.execute('''
        DELETE FROM rwa_systems
        WHERE id NOT IN (SELECT DISTINCT rwaSystemId FROM inspection_rwa WHERE rwaSystemId IS NOT NULL)
      ''');
    });
  }

  /// Clears all inspection records, junctions, checklist settings, and defect entries
  /// across Doors, Windows, and RWA systems while preserving master assets
  /// (`doors`, `windows`, `rwa_systems`) and the `error_catalog` (matching the UI confirmation).
  /// Pass [deleteMasterAssets] = true only when an explicit full-wipe of master assets is desired.
  static Future<void> purgeAllInspections(
      {bool deleteMasterAssets = false}) async {
    final db = await getDb();
    await db.transaction((txn) async {
      await txn.delete('inspection_door_errors');
      await txn.delete('inspection_doors');
      await txn.delete('inspection_window_errors');
      await txn.delete('inspection_windows');
      await txn.delete('inspection_rwa_errors');
      await txn.delete('inspection_rwa_settings');
      await txn.delete('inspection_rwa');
      await txn.delete('inspections');
      if (deleteMasterAssets) {
        await txn.delete('doors');
        await txn.delete('windows');
        await txn.delete('rwa_systems');
      }
    });
  }

  static Future<List<ErrorCatalog>> getAllErrorCatalog(
      {String? status, String? assetType}) async {
    final db = await getDb();
    final List<String> whereClauses = [];
    final List<dynamic> whereArgs = [];

    if (status != null && status.isNotEmpty) {
      whereClauses.add('status = ?');
      whereArgs.add(status);
    }
    if (assetType != null &&
        assetType.isNotEmpty &&
        assetType.toLowerCase() != 'all') {
      whereClauses.add("LOWER(COALESCE(assetType, 'door')) = ?");
      whereArgs.add(assetType.toLowerCase());
    }

    final maps = await db.query(
      'error_catalog',
      where: whereClauses.isNotEmpty ? whereClauses.join(' AND ') : null,
      whereArgs: whereArgs.isNotEmpty ? whereArgs : null,
      orderBy: 'category, code',
    );
    return maps.map((m) => ErrorCatalog.fromMap(m)).toList();
  }

  /// Fetches unique categories currently present in the error catalog.
  static Future<List<String>> getErrorCatalogCategories(
      {String? assetType}) async {
    final db = await getDb();
    String query = 'SELECT DISTINCT category FROM error_catalog';
    List<dynamic> args = [];
    if (assetType != null &&
        assetType.isNotEmpty &&
        assetType.toLowerCase() != 'all') {
      query += " WHERE LOWER(COALESCE(assetType, 'door')) = ?";
      args.add(assetType.toLowerCase());
    }
    query += ' ORDER BY category ASC';
    final maps = await db.rawQuery(query, args);
    return maps.map((m) => m['category'] as String).toList();
  }

  /// Checks whether [errorId] is currently referenced by any Door, Window, or RWA inspection defect.
  static Future<bool> isErrorCatalogReferenced(
      DatabaseExecutor dbExec, int errorId) async {
    for (final table in const [
      'inspection_door_errors',
      'inspection_window_errors',
      'inspection_rwa_errors',
    ]) {
      final count = Sqflite.firstIntValue(await dbExec.rawQuery(
            'SELECT COUNT(*) FROM $table WHERE errorId = ?',
            [errorId],
          )) ??
          0;
      if (count > 0) return true;
    }
    return false;
  }

  static Future<void> deleteErrorCatalog(int errorId) async {
    final db = await getDb();
    if (await isErrorCatalogReferenced(db, errorId)) {
      throw StateError(
          'Dieser Katalogeintrag (ID $errorId) wird noch in bestehenden Prüfungen verwendet und kann nicht gelöscht werden.');
    }
    await db.delete(
      'error_catalog',
      where: 'errorId = ?',
      whereArgs: [errorId],
    );
  }

  /// Approves a pending error proposal and updates any linked defect rows for its asset type if code/id changed.
  static Future<void> approveAndRemapPendingError(
    ErrorCatalog approvedError, {
    String? oldCode,
    int? oldErrorId,
  }) async {
    final db = await getDb();
    final assetType = _normalizeCatalogAssetType(approvedError.assetType);
    await db.transaction((txn) async {
      // 1. Upsert/Update the error in error_catalog with Approved status scoped to assetType
      var finalized = approvedError.copyWith(
        status: 'Approved',
        assetType: assetType,
      );
      int? targetId = finalized.errorId;
      final updateData = finalized.toMap()..remove('errorId');

      if (targetId != null) {
        final existingById = await txn.query(
          'error_catalog',
          columns: ['errorId'],
          where: 'errorId = ?',
          whereArgs: [targetId],
          limit: 1,
        );
        if (existingById.isNotEmpty) {
          await txn.update(
            'error_catalog',
            updateData,
            where: 'errorId = ?',
            whereArgs: [targetId],
          );
        } else {
          targetId = await txn.insert(
            'error_catalog',
            finalized.toMap(),
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }
      } else {
        final existingByCode = await txn.query(
          'error_catalog',
          columns: ['errorId'],
          where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
          whereArgs: [finalized.code, assetType],
          limit: 1,
        );
        if (existingByCode.isNotEmpty) {
          targetId = existingByCode.first['errorId'] as int;
          await txn.update(
            'error_catalog',
            updateData,
            where: 'errorId = ?',
            whereArgs: [targetId],
          );
        } else {
          targetId = await txn.insert(
            'error_catalog',
            updateData,
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }
        finalized = finalized.copyWith(errorId: targetId);
      }

      // 2. Remap any existing error rows in the matching asset table if the code or id changed
      final targetCode = finalized.code;
      final String targetErrorTable = assetType == 'window'
          ? 'inspection_window_errors'
          : (assetType == 'rwa'
              ? 'inspection_rwa_errors'
              : 'inspection_door_errors');

      if (oldCode != null && oldCode.isNotEmpty && oldCode != targetCode) {
        // Strictly scope remap to rows owned by this pending proposal (oldErrorId) OR
        // unlinked rows (errorId IS NULL) matching oldCode — never overwrite historical
        // defects linked to a DIFFERENT official catalog entry that shared oldCode!
        await txn.update(
          targetErrorTable,
          {
            'errorCode': targetCode,
            'errorId': targetId,
          },
          where: 'errorId = ? OR (errorId IS NULL AND errorCode = ?)',
          whereArgs: [oldErrorId ?? -1, oldCode],
        );
      } else if (oldErrorId != null && oldErrorId != targetId) {
        await txn.update(
          targetErrorTable,
          {'errorId': targetId},
          where: 'errorId = ? OR (errorId IS NULL AND errorCode = ?)',
          whereArgs: [oldErrorId, targetCode],
        );
      } else if (targetId != null && targetCode.isNotEmpty) {
        // Backfill errorId on any unlinked rows matching targetCode
        await txn.update(
          targetErrorTable,
          {'errorId': targetId},
          where: 'errorId IS NULL AND errorCode = ?',
          whereArgs: [targetCode],
        );
      }
    });
  }

  /// Merges all defect instances of a pending proposal into an existing official catalog error
  /// of the same asset type, then deletes the pending proposal.
  static Future<void> mergePendingErrorIntoExisting({
    required ErrorCatalog pendingError,
    required ErrorCatalog targetError,
  }) async {
    final db = await getDb();
    final assetType = _normalizeCatalogAssetType(pendingError.assetType);
    final String targetErrorTable = assetType == 'window'
        ? 'inspection_window_errors'
        : (assetType == 'rwa'
            ? 'inspection_rwa_errors'
            : 'inspection_door_errors');

    await db.transaction((txn) async {
      int? targetId = targetError.errorId;
      final targetCode = targetError.code.trim();
      if (targetId == null || targetId <= 0) {
        final lookup = await txn.query(
          'error_catalog',
          columns: ['errorId'],
          where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
          whereArgs: [targetCode, assetType],
          limit: 1,
        );
        if (lookup.isEmpty) {
          throw StateError(
              'Ziel-Katalogeintrag "$targetCode" ($assetType) nicht gefunden.');
        }
        targetId = lookup.first['errorId'] as int;
      }

      // 1. Remap ONLY rows belonging to this pending proposal (errorId = pendingError.errorId)
      //    or unlinked rows (errorId IS NULL AND errorCode = pendingError.code) so we never
      //    corrupt historical official defects on a code collision.
      await txn.update(
        targetErrorTable,
        {
          'errorId': targetId,
          'errorCode': targetCode,
        },
        where:
            "errorId = ? OR (errorId IS NULL AND errorCode = ? AND errorCode != '')",
        whereArgs: [pendingError.errorId ?? -1, pendingError.code],
      );

      // 2. Remove pending proposal from catalog (strictly scoped to its assetType)
      if (pendingError.errorId != null) {
        await txn.delete(
          'error_catalog',
          where: 'errorId = ?',
          whereArgs: [pendingError.errorId],
        );
      } else {
        await txn.delete(
          'error_catalog',
          where:
              "code = ? AND status = 'Pending' AND LOWER(COALESCE(assetType, 'door')) = ?",
          whereArgs: [pendingError.code, assetType],
        );
      }
    });
  }
  // ─────────────────────────────────────────────────────────────
  // SEED DATA
  // ─────────────────────────────────────────────────────────────

  /// Startup module to check and initialize the Error Catalog.
  /// When [force] is true, ignores pre-existing DB counts and reloads/upserts entries from the JSON catalog.
  static Future<void> checkAndInitializeCatalog({bool force = false}) async {
    final db = await getDb();

    final existingCount = await db.rawQuery(
        "SELECT COUNT(*) as count FROM error_catalog WHERE LOWER(COALESCE(assetType, 'door')) = 'door'");
    final count = Sqflite.firstIntValue(existingCount) ?? 0;

    // Check if the database has any seeded/non-placeholder entries for doors.
    // Placeholders have description starting with 'Excel-Fehler' or are empty.
    final nonPlaceholderCountRows = await db.rawQuery(
        "SELECT COUNT(*) as count FROM error_catalog WHERE LOWER(COALESCE(assetType, 'door')) = 'door' AND description NOT LIKE 'Excel-Fehler %' AND description != ''");
    final nonPlaceholderCount =
        Sqflite.firstIntValue(nonPlaceholderCountRows) ?? 0;

    if (!force && count > 0 && nonPlaceholderCount > 0) {
      print(
          '[Catalog] Database has $count door entries including seeded ones. Door initialization skipped.');
      await checkAndInitializeWindowCatalog(force: force);
      await checkAndInitializeRwaCatalog(force: force);
      return;
    }

    final dbPath = await getDatabasesPath();
    final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));
    List<ErrorCatalog> errors = [];

    // 1. External error_catalog.json (production / external config directory)
    final jsonFile = File(join(externalDir.path, 'error_catalog.json'));
    if (await jsonFile.exists()) {
      print('[Catalog] Found external JSON at ${jsonFile.path}. Importing...');
      try {
        final content = await jsonFile.readAsString();
        errors = _parseJsonCatalog(content);
      } catch (e) {
        print('[Catalog] JSON Read/Parse Error: $e');
      }
    }

    // 2. Project root error_catalog.json (root directory where user edits it)
    if (errors.isEmpty) {
      final projectFile =
          File(join(Directory.current.path, 'error_catalog.json'));
      if (await projectFile.exists()) {
        print(
            '[Catalog] Found project root JSON at ${projectFile.path}. Importing...');
        try {
          final content = await projectFile.readAsString();
          errors = _parseJsonCatalog(content);
        } catch (e) {
          print('[Catalog] Project Root JSON Read/Parse Error: $e');
        }
      }
    }

    // 3. In debug mode, check for dynamic temp error catalog only if no authoritative file exists
    if (errors.isEmpty &&
        !force &&
        kDebugMode &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      final tempFile = File(join(externalDir.path, 'temp_error_catalog.json'));
      if (await tempFile.exists()) {
        print(
            '[Catalog] (Debug) Found dynamic temp JSON at ${tempFile.path}. Importing...');
        try {
          final content = await tempFile.readAsString();
          errors = _parseJsonCatalog(content);
        } catch (e) {
          print('[Catalog] Dynamic Temp Catalog JSON Read/Parse Error: $e');
        }
      }
    }

    // 4. Fallback to bundled asset
    if (errors.isEmpty) {
      print(
          '[Catalog] No external or project file found. Loading from internal asset (error_catalog.json)...');
      try {
        final content = await rootBundle.loadString('error_catalog.json');
        errors = _parseJsonCatalog(content);
      } catch (e) {
        print('[Catalog] Asset Load Error: $e');
        return;
      }
    }

    try {
      await db.transaction((txn) async {
        for (final error in errors) {
          final assetType = _normalizeCatalogAssetType(error.assetType);
          final trimmedCode = error.code.trim();
          // Keep Window (9.*, 14.* Raffstore, 20.*) and RWA (17.*) entries strictly managed by
          // window_error_catalog.json and rwa_error_catalog.json so error_catalog.json
          // never shadows window/RWA recommendations or pollutes the Door catalog.
          if (assetType != 'door' ||
              trimmedCode.startsWith('9.') ||
              trimmedCode.startsWith('14.') ||
              trimmedCode.startsWith('20.') ||
              trimmedCode.startsWith('17.')) {
            continue;
          }
          final existing = await txn.query(
            'error_catalog',
            columns: ['errorId', 'description', 'severity', 'assetType'],
            where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = ?",
            whereArgs: [error.code, assetType],
            limit: 1,
          );

          if (existing.isNotEmpty) {
            final existingId = existing.first['errorId'] as int;
            final existingDesc = existing.first['description'] as String? ?? '';
            final existingSeverity =
                existing.first['severity'] as String? ?? '';
            // Update in-place if forced, or if it is a placeholder or has invalid severity
            if (force ||
                existingDesc.startsWith('Excel-Fehler') ||
                existingDesc.isEmpty ||
                !['low', 'medium', 'high', 'critical']
                    .contains(existingSeverity.toLowerCase())) {
              await txn.update(
                'error_catalog',
                error.copyWith(assetType: assetType).toMap()..remove('errorId'),
                where: 'errorId = ?',
                whereArgs: [existingId],
              );
            }
          } else {
            await txn.insert(
              'error_catalog',
              error.copyWith(assetType: assetType).toMap()..remove('errorId'),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      });
      print(
          '[Catalog] Catalog check and initialize/update completed. ${errors.length} items parsed.');
    } catch (e) {
      print('[Catalog] Error during catalog initialization: $e');
    }

    // Also initialize/seed window error catalog
    await checkAndInitializeWindowCatalog(force: force);
    // Also initialize/seed RWA error catalog
    await checkAndInitializeRwaCatalog(force: force);
  }

  /// Startup module to check and initialize the Window Error Catalog.
  /// Strictly scoped to `assetType = 'window'` so Door/RWA catalogs are never mutated.
  static Future<void> checkAndInitializeWindowCatalog(
      {bool force = false}) async {
    final db = await getDb();

    final dbPath = await getDatabasesPath();
    final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));
    List<ErrorCatalog> errors = [];

    // 1. External window_error_catalog.json
    final jsonFile = File(join(externalDir.path, 'window_error_catalog.json'));
    if (await jsonFile.exists()) {
      try {
        final content = await jsonFile.readAsString();
        errors = _parseJsonCatalog(content, defaultAssetType: 'window');
      } catch (e) {
        print('[Catalog] Window JSON Read/Parse Error: $e');
      }
    }

    // 2. Project root window_error_catalog.json
    if (errors.isEmpty) {
      final projectFile =
          File(join(Directory.current.path, 'window_error_catalog.json'));
      if (await projectFile.exists()) {
        try {
          final content = await projectFile.readAsString();
          errors = _parseJsonCatalog(content, defaultAssetType: 'window');
        } catch (e) {
          print('[Catalog] Project Root Window JSON Read/Parse Error: $e');
        }
      }
    }

    // 3. Fallback to bundled asset
    if (errors.isEmpty) {
      try {
        final content =
            await rootBundle.loadString('window_error_catalog.json');
        errors = _parseJsonCatalog(content, defaultAssetType: 'window');
      } catch (_) {}
    }

    if (errors.isEmpty) return;

    try {
      await db.transaction((txn) async {
        for (final error in errors) {
          final windowError = error.copyWith(assetType: 'window');
          final existing = await txn.query(
            'error_catalog',
            columns: ['errorId', 'description', 'recommendation'],
            where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'window'",
            whereArgs: [windowError.code],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            final existingId = existing.first['errorId'] as int;
            final existingDesc = existing.first['description'] as String? ?? '';
            final existingRec =
                (existing.first['recommendation'] as String? ?? '').trim();
            if (force ||
                existingDesc.startsWith('Excel-Fehler') ||
                existingDesc.isEmpty ||
                (existingRec.isEmpty &&
                    windowError.recommendation.trim().isNotEmpty)) {
              await txn.update(
                'error_catalog',
                windowError.toMap()..remove('errorId'),
                where: 'errorId = ?',
                whereArgs: [existingId],
              );
            }
          } else {
            await txn.insert(
              'error_catalog',
              windowError.toMap()..remove('errorId'),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      });
      print(
          '[Catalog] Window Error Catalog initialized with ${errors.length} items.');
    } catch (e) {
      print('[Catalog] Error during window catalog initialization: $e');
    }
  }

  /// Loads the canonical default error codes for a given [assetType] (`door`, `window`, or `rwa`)
  /// from its bundled/project JSON template (ignoring dynamic `temp_error_catalog.json`).
  static Future<Set<String>> _loadDefaultCatalogCodes(String assetType) async {
    final normalized = _normalizeCatalogAssetType(assetType);
    final String fileName = normalized == 'window'
        ? 'window_error_catalog.json'
        : (normalized == 'rwa'
            ? 'rwa_error_catalog.json'
            : 'error_catalog.json');

    List<ErrorCatalog> defaults = [];
    final projectFile = File(join(Directory.current.path, fileName));
    if (await projectFile.exists()) {
      try {
        defaults = _parseJsonCatalog(await projectFile.readAsString(),
            defaultAssetType: normalized);
      } catch (_) {}
    }
    if (defaults.isEmpty) {
      try {
        final content = await rootBundle.loadString(fileName);
        defaults = _parseJsonCatalog(content, defaultAssetType: normalized);
      } catch (_) {}
    }
    return defaults.map((e) => e.code.trim().toLowerCase()).toSet();
  }

  /// Removes dynamic debug catalog overrides (`temp_error_catalog.json`) so pruned/reset
  /// door test errors are not re-imported on the next startup.
  static Future<void> _deleteDynamicDoorCatalogOverride() async {
    try {
      final dbPath = await getDatabasesPath();
      final tempFile = File(
          join(dirname(dbPath), 'WartungsTool', 'temp_error_catalog.json'));
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {}
  }

  /// Non-destructively removes only non-default (user/test-created or Pending/Rejected)
  /// catalog errors for [assetType] (`'door'`, `'window'`, `'rwa'`, or `null`/`'all'` for all 3),
  /// while preserving all canonical standard catalog rows and their `errorId`s.
  /// Returns the number of removed entries.
  static Future<int> pruneNonDefaultCatalogErrors({String? assetType}) async {
    final targetAssets = (assetType == null ||
            assetType.trim().isEmpty ||
            assetType.trim().toLowerCase() == 'all')
        ? const ['door', 'window', 'rwa']
        : [_normalizeCatalogAssetType(assetType)];

    final db = await getDb();
    int totalRemoved = 0;

    for (final target in targetAssets) {
      final defaultCodes = await _loadDefaultCatalogCodes(target);
      if (defaultCodes.isEmpty) continue;

      final rows = await db.query(
        'error_catalog',
        columns: ['errorId', 'code', 'status'],
        where: "LOWER(COALESCE(assetType, 'door')) = ?",
        whereArgs: [target],
      );

      await db.transaction((txn) async {
        for (final row in rows) {
          final code = (row['code']?.toString() ?? '').trim().toLowerCase();
          final status = (row['status']?.toString() ?? 'Approved').trim();
          final isNonDefault =
              !defaultCodes.contains(code) || status != 'Approved';
          if (isNonDefault) {
            final rowErrorId = row['errorId'] as int?;
            if (rowErrorId != null &&
                await isErrorCatalogReferenced(txn, rowErrorId)) {
              // Preserve catalog entries still referenced by existing inspections
              continue;
            }
            await txn.delete(
              'error_catalog',
              where: 'errorId = ?',
              whereArgs: [row['errorId']],
            );
            totalRemoved++;
          }
        }
      });

      if (target == 'door') {
        await _deleteDynamicDoorCatalogOverride();
      }
    }

    return totalRemoved;
  }

  /// Non-destructively removes only non-default Window catalog errors while preserving
  /// existing standard catalog rows & errorIds.
  static Future<int> pruneNonDefaultWindowCatalogErrors() async {
    return pruneNonDefaultCatalogErrors(assetType: 'window');
  }

  /// Resets the specified catalog(s) (`'door'`, `'window'`, `'rwa'`, or `null`/`'all'`)
  /// completely back to the canonical JSON templates:
  /// 1. Removes all non-default / user-created / Pending / Rejected test entries.
  /// 2. Restores all canonical standard descriptions, categories, severities, and norm references
  ///    in-place (preserving canonical `errorId`s so existing inspections keep valid links).
  /// Returns the number of non-default entries removed.
  static Future<int> resetCatalogToDefault({String? assetType}) async {
    final targetAssets = (assetType == null ||
            assetType.trim().isEmpty ||
            assetType.trim().toLowerCase() == 'all')
        ? const ['door', 'window', 'rwa']
        : [_normalizeCatalogAssetType(assetType)];

    final removed = await pruneNonDefaultCatalogErrors(assetType: assetType);

    for (final target in targetAssets) {
      if (target == 'door') {
        await _deleteDynamicDoorCatalogOverride();
        // Reload Door baseline entries in-place
        final db = await getDb();
        List<ErrorCatalog> doorDefaults = [];
        final projectFile =
            File(join(Directory.current.path, 'error_catalog.json'));
        if (await projectFile.exists()) {
          try {
            doorDefaults = _parseJsonCatalog(await projectFile.readAsString(),
                defaultAssetType: 'door');
          } catch (_) {}
        }
        if (doorDefaults.isEmpty) {
          try {
            doorDefaults = _parseJsonCatalog(
                await rootBundle.loadString('error_catalog.json'),
                defaultAssetType: 'door');
          } catch (_) {}
        }
        await db.transaction((txn) async {
          for (final error in doorDefaults) {
            final trimmedCode = error.code.trim();
            if (_normalizeCatalogAssetType(error.assetType) != 'door' ||
                trimmedCode.startsWith('9.') ||
                trimmedCode.startsWith('20.') ||
                trimmedCode.startsWith('17.')) {
              continue;
            }
            final doorError = error.copyWith(assetType: 'door');
            final existing = await txn.query(
              'error_catalog',
              columns: ['errorId'],
              where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'door'",
              whereArgs: [doorError.code],
              limit: 1,
            );
            if (existing.isNotEmpty) {
              await txn.update(
                'error_catalog',
                doorError.toMap()..remove('errorId'),
                where: 'errorId = ?',
                whereArgs: [existing.first['errorId']],
              );
            } else {
              await txn.insert(
                'error_catalog',
                doorError.toMap()..remove('errorId'),
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
            }
          }
        });
      } else if (target == 'window') {
        await checkAndInitializeWindowCatalog(force: true);
      } else if (target == 'rwa') {
        await checkAndInitializeRwaCatalog(force: true);
      }
    }

    return removed;
  }

  /// Resets the Window Error Catalog back to the baseline template (window_error_catalog.json)
  /// non-destructively in-place so existing `inspection_window_errors.errorId` foreign keys remain valid.
  /// Door and RWA catalog rows remain untouched.
  static Future<void> resetWindowCatalog() async {
    print('[Catalog] Resetting Window Error Catalog to standard template...');
    await pruneNonDefaultCatalogErrors(assetType: 'window');
    await checkAndInitializeWindowCatalog(force: true);
  }

  /// Startup module to check and initialize the RWA Error Catalog.
  static Future<void> checkAndInitializeRwaCatalog({bool force = false}) async {
    final db = await getDb();
    final countRows = await db.rawQuery(
        "SELECT COUNT(*) as count FROM error_catalog WHERE LOWER(COALESCE(assetType, 'door')) = 'rwa'");
    final count = Sqflite.firstIntValue(countRows) ?? 0;

    if (!force && count > 0) {
      print('[Catalog] RWA catalog already initialized ($count entries).');
      return;
    }

    final dbPath = await getDatabasesPath();
    final externalDir = Directory(join(dirname(dbPath), 'WartungsTool'));
    List<ErrorCatalog> errors = [];

    // 1. External rwa_error_catalog.json
    final jsonFile = File(join(externalDir.path, 'rwa_error_catalog.json'));
    if (await jsonFile.exists()) {
      try {
        final content = await jsonFile.readAsString();
        errors = _parseJsonCatalog(content, defaultAssetType: 'rwa');
      } catch (e) {
        print('[Catalog] RWA JSON Read/Parse Error: $e');
      }
    }

    // 2. Project root rwa_error_catalog.json
    if (errors.isEmpty) {
      final projectFile =
          File(join(Directory.current.path, 'rwa_error_catalog.json'));
      if (await projectFile.exists()) {
        try {
          final content = await projectFile.readAsString();
          errors = _parseJsonCatalog(content, defaultAssetType: 'rwa');
        } catch (e) {
          print('[Catalog] Project Root RWA JSON Read/Parse Error: $e');
        }
      }
    }

    // 3. Fallback to bundled asset
    if (errors.isEmpty) {
      try {
        final content = await rootBundle.loadString('rwa_error_catalog.json');
        errors = _parseJsonCatalog(content, defaultAssetType: 'rwa');
      } catch (_) {}
    }

    if (errors.isEmpty) return;

    try {
      await db.transaction((txn) async {
        for (final error in errors) {
          final rwaError = error.copyWith(assetType: 'rwa');
          final existing = await txn.query(
            'error_catalog',
            columns: ['errorId'],
            where: "code = ? AND LOWER(COALESCE(assetType, 'door')) = 'rwa'",
            whereArgs: [rwaError.code],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            if (force) {
              await txn.update(
                'error_catalog',
                rwaError.toMap()..remove('errorId'),
                where: 'errorId = ?',
                whereArgs: [existing.first['errorId']],
              );
            }
          } else {
            await txn.insert(
              'error_catalog',
              rwaError.toMap()..remove('errorId'),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      });
      print(
          '[Catalog] RWA Error Catalog initialized with ${errors.length} items.');
    } catch (e) {
      print('[Catalog] Error during RWA catalog initialization: $e');
    }
  }

  /// Parses JSON catalog formatted data
  static List<ErrorCatalog> _parseJsonCatalog(String jsonStr,
      {String defaultAssetType = 'door'}) {
    final List<ErrorCatalog> results = [];
    try {
      final Map<String, dynamic> data = jsonDecode(jsonStr);
      data.forEach((code, value) {
        if (value is Map<String, dynamic>) {
          final desc = value['description'] as String? ?? '';
          final cat = value['category'] as String? ?? 'Allgemein';
          String assetType = value['assetType'] as String? ?? defaultAssetType;

          if (assetType == 'door' && defaultAssetType == 'door') {
            final lowerCat = cat.toLowerCase();
            final lowerDesc = desc.toLowerCase();
            if (lowerCat.contains('fenster') ||
                lowerCat == 'holzfenster' ||
                lowerDesc.contains('fenster') ||
                RegExp(r'^(9|20)\.\d+').hasMatch(code)) {
              assetType = 'window';
            }
          }

          results.add(ErrorCatalog(
            code: code,
            description: desc,
            category: cat,
            severity: value['severity'] as String? ?? 'medium',
            recommendation: value['recommendation'] as String? ?? '',
            normReference: value['normReference'] as String? ?? '',
            assetType: assetType,
          ));
        }
      });
    } catch (e) {
      print('[Catalog] JSON Parse Error: $e');
    }
    return results;
  }

  /// Normalizes severity strings to one of: 'low', 'medium', 'high', 'critical'
  static String normalizeSeverity(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'medium';
    final lower = raw.trim().toLowerCase().replaceAll('"', '');
    switch (lower) {
      case 'low':
      case 'niedrig':
      case 'hinweis':
        return 'low';
      case 'high':
      case 'hoch':
      case 'mangel':
        return 'high';
      case 'critical':
      case 'kritisch':
      case 'gefahr':
        return 'critical';
      case 'medium':
      case 'mittel':
      default:
        return 'medium';
    }
  }

  // ─────────────────────────────────────────────────────────────
  // DOOR MERGE & CONFLICT RESOLUTION
  // Mirrors mergeErrorCatalog / applyConflictResolutions pattern.
  // ─────────────────────────────────────────────────────────────

  /// Analyses [incomingDoors] against the Master DB.
  /// Doors that are genuinely new or identical to existing records are
  /// written directly and included in [DoorMergeResult.cleanDoors].
  /// Doors that differ from existing records produce [DoorConflict] entries
  /// and are NOT written — the Manager resolves them via [DoorConflictReviewPage].
  static Future<List<Map<String, dynamic>>> _getPreviousInspectionsForDoor(
      int doorId) async {
    final db = await getDb();
    return await db.rawQuery('''
      SELECT i.jobNumber, i.date, i.clientName, i.objectAddress, id.status, id.notes
      FROM inspection_doors id
      JOIN inspections i ON id.inspectionId = i.inspectionId
      WHERE id.doorId = ?
      ORDER BY i.date DESC
    ''', [doorId]);
  }

  static Future<DateTime?> getMostRecentInspectionDateForDoor(
      int doorId) async {
    final db = await getDb();
    final result = await db.rawQuery('''
      SELECT MAX(i.date) as maxDate
      FROM inspection_doors id
      JOIN inspections i ON id.inspectionId = i.inspectionId
      WHERE id.doorId = ?
    ''', [doorId]);
    if (result.isNotEmpty && result.first['maxDate'] != null) {
      final dateStr = result.first['maxDate'] as String;
      return DateTime.tryParse(dateStr);
    }
    return null;
  }

  /// Analyses [incomingDoors] against the Master DB.
  /// Doors that are genuinely new or identical to existing records are
  /// written directly and included in [DoorMergeResult.cleanDoors].
  /// Doors that differ from existing records produce [DoorConflict] entries
  /// and are NOT written — the Manager resolves them via [DoorConflictReviewPage].
  static Future<DoorMergeResult> mergeDoors(
    List<Door> incomingDoors, {
    String jobNumber = '',
    String clientName = '',
    String objectAddress = '',
    String buildingSection = '',
    bool validateLogic = true,
    String sourceContext = '',
    String currentInspectionDate = '',
  }) async {
    final db = await getDb();
    final cleanDoors = <Door>[];
    final conflicts = <DoorConflict>[];
    final List<String> logs = [];
    int propertyConflictCounter = 0;

    final cleanClient = clientName.trim();
    final cleanAddress = objectAddress.trim();
    final cleanSection = BuildingSectionHelper.normalize(buildingSection);

    for (final incoming in incomingDoors) {
      final alias = incoming.doorAlias?.trim();
      final provAlias = incoming.provisionalAlias?.trim();
      Door? existingDoor;
      if (alias != null && alias.isNotEmpty) {
        final existingRows = await db.query(
          'doors',
          where: 'doorAlias = ? OR provisionalAlias = ?',
          whereArgs: [alias, alias],
          limit: 1,
        );
        if (existingRows.isNotEmpty) {
          existingDoor = Door.fromMap(existingRows.first);
        }
      }
      if (existingDoor == null && provAlias != null && provAlias.isNotEmpty) {
        final existingRows = await db.query(
          'doors',
          where: 'doorAlias = ? OR provisionalAlias = ?',
          whereArgs: [provAlias, provAlias],
          limit: 1,
        );
        if (existingRows.isNotEmpty) {
          existingDoor = Door.fromMap(existingRows.first);
        }
      }

      bool hasBlockingConflict = false;

      // Check for new dropdown options introduced in incoming data (do NOT skip logic/safety checks!)
      final dropdownOptionConflicts =
          DoorValidator.detectDropdownOptionConflicts(
        incoming,
        existing: existingDoor,
        sourceContext: sourceContext,
      );
      if (dropdownOptionConflicts.isNotEmpty) {
        conflicts.addAll(dropdownOptionConflicts);
        hasBlockingConflict = true;
      }

      // Step 1 — Internal logical validation (V01–V13), zero DB calls.
      // Only gate new (unapproved) doors; doors already saved/approved in Master DB
      // are checked against existingDoor via detectConflicts so re-importing after
      // Manager approval cannot trigger an infinite review loop.
      if (validateLogic && existingDoor == null) {
        final issues = DoorValidator.validateDoor(incoming);
        final criticalOrError = issues
            .where((i) =>
                i.severity == ValidationSeverity.critical ||
                i.severity == ValidationSeverity.error)
            .toList();
        if (criticalOrError.isNotEmpty) {
          conflicts.addAll(
              DoorValidator.issuesAsConflicts(incoming, criticalOrError));
          hasBlockingConflict = true;
        }
      }

      // Also surface safety-flag conflicts against existingDoor even when dropdown/logic conflicts exist
      if (hasBlockingConflict) {
        if (existingDoor != null) {
          final safetyConflicts = DoorValidator.detectConflicts(
                  incoming, existingDoor)
              .where((c) =>
                  c.type == DoorConflictType.safetyFlagChange ||
                  c.type == DoorConflictType.identityCollision)
              .toList();
          conflicts.addAll(safetyConflicts);
        }
        continue;
      }

      // Step 2 — Check for existing record by doorAlias (the "Patient ID")
      if (alias == null || alias.isEmpty) {
        // No alias → treat as new door, write directly with NULL alias (not '')
        final doorMap = incoming.toMap()..remove('id');
        doorMap['doorAlias'] = null;
        final id = await db.insert('doors', doorMap);
        if (id > 0) {
          cleanDoors.add(incoming.copyWith(id: id));
        }
        continue;
      }

      if (existingDoor == null) {
        // Check if a door already exists for the SAME customer & building/object address
        // matching doorNumber and floor (to prevent creating a duplicate door for the same building/customer).
        List<Map<String, dynamic>> sameBuildingCollision = [];
        if (cleanClient.isNotEmpty && cleanAddress.isNotEmpty) {
          sameBuildingCollision = await db.rawQuery('''
            SELECT d.* 
            FROM doors d
            INNER JOIN inspection_doors id ON d.id = id.doorId
            INNER JOIN inspections i ON id.inspectionId = i.inspectionId
            WHERE d.doorNumber = ? 
              AND d.floor = ? 
              AND LOWER(i.clientName) = LOWER(?)
              AND LOWER(i.objectAddress) = LOWER(?)
              AND LOWER(COALESCE(i.buildingSection, '')) = LOWER(?)
              AND d.doorAlias != ?
            LIMIT 1
          ''', [
            incoming.doorNumber,
            incoming.floor,
            cleanClient,
            cleanAddress,
            cleanSection,
            alias,
          ]);
        }

        if (sameBuildingCollision.isNotEmpty) {
          final collidingExisting = Door.fromMap(sameBuildingCollision.first);
          conflicts.add(DoorConflict(
            existingDoor: collidingExisting,
            incomingDoor: incoming,
            type: DoorConflictType.identityCollision,
            fieldName: 'doorAlias',
            fieldLabel: 'Tür-Alias / Türnummer',
            existingValue:
                collidingExisting.doorAlias ?? collidingExisting.doorNumber,
            incomingValue: alias,
            ruleCode: 'IDENTITY',
            message:
                'Für den Kunden "$cleanClient" (Objekt: "$cleanAddress") existiert auf Geschoss "${incoming.floor}" '
                'bereits Türnummer "${incoming.doorNumber}" (Alias: ${collidingExisting.doorAlias}). '
                'Bitte prüfen, ob dies dieselbe physische Tür ist.',
            resolution: DoorResolutionAction.keepExisting,
            sourceContext: sourceContext,
          ));
          cleanDoors.add(incoming.copyWith(id: collidingExisting.id));
          continue;
        }

        // Genuinely new door (different customer/building or new door location)
        int id = await db.insert(
          'doors',
          incoming.toMap()..remove('id'),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (id <= 0) {
          final recovered = await db.query('doors',
              columns: ['id'],
              where: 'doorAlias = ?',
              whereArgs: [alias],
              limit: 1);
          if (recovered.isNotEmpty) id = recovered.first['id'] as int;
        }
        if (id > 0) {
          cleanDoors.add(incoming.copyWith(id: id));
        }
        logs.add(
            '[ERSTMALIGER IMPORT] Tür "$alias" aus $sourceContext erfolgreich im Stammdatenbestand angelegt.');
        continue;
      }

      // Step 3 — Record exists: compare field by field
      final fieldConflicts =
          DoorValidator.detectConflicts(incoming, existingDoor);
      final DateTime? dbInspectionDate =
          await getMostRecentInspectionDateForDoor(existingDoor.id!);
      final DateTime incomingDate =
          DateTime.tryParse(currentInspectionDate) ?? DateTime.now();

      if (fieldConflicts.isEmpty) {
        // Only update master door record if incoming inspection is SAME OR NEWER than DB record
        if (dbInspectionDate == null ||
            !incomingDate.isBefore(dbInspectionDate)) {
          await db.update(
            'doors',
            incoming.toMap()..remove('id'),
            where: 'doorAlias = ?',
            whereArgs: [alias],
          );
        }
        cleanDoors.add(existingDoor);
      } else {
        if (dbInspectionDate == null) {
          // No previous inspection date in DB. Treat incoming as newest. Auto-update without conflicts.
          await db.update(
            'doors',
            incoming.toMap()..remove('id'),
            where: 'doorAlias = ?',
            whereArgs: [alias],
          );
          cleanDoors.add(incoming.copyWith(id: existingDoor.id));

          for (final conflict in fieldConflicts) {
            logs.add(
                '[AUTO-UPDATE] Door Alias "$alias" ($sourceContext): Property "${conflict.fieldLabel}" auto-updated from "${conflict.existingValue}" to "${conflict.incomingValue}" (Initial inspection date set).');
          }
        } else {
          final DateTime existingDate = dbInspectionDate;
          final DateTime recentDate =
              incomingDate.isAfter(existingDate) ? incomingDate : existingDate;
          final DateTime olderDate =
              incomingDate.isBefore(existingDate) ? incomingDate : existingDate;
          final double diffYears =
              recentDate.difference(olderDate).inDays / 365.25;

          if (incomingDate.isBefore(existingDate)) {
            // Existing DB inspection is newer than incoming sheet (historical import):
            // Keep existing newer DB properties, do not raise conflicts for historical data
            cleanDoors.add(existingDoor);

            for (final conflict in fieldConflicts) {
              if (conflict.type == DoorConflictType.technicalMismatch ||
                  conflict.type == DoorConflictType.safetyFlagChange) {
                logs.add(
                    '[SKIPPED STALE] Door Alias "$alias" ($sourceContext): Discrepancy in "${conflict.fieldLabel}" ignored (Incoming: "${conflict.incomingValue}", DB: "${conflict.existingValue}"). DB inspection is newer by ${diffYears.toStringAsFixed(1)} years. Kept newer DB properties.');
              }
            }
          } else if (diffYears > 3.0) {
            // Incoming is newer by > 3 years (4th year or older in the past) -> Auto-resolve without UI conflict
            await db.update(
              'doors',
              incoming.toMap()..remove('id'),
              where: 'doorAlias = ?',
              whereArgs: [alias],
            );
            cleanDoors.add(incoming.copyWith(id: existingDoor.id));

            for (final conflict in fieldConflicts) {
              if (conflict.type == DoorConflictType.technicalMismatch ||
                  conflict.type == DoorConflictType.safetyFlagChange) {
                logs.add(
                    '[AUTO-UPDATE] Door Alias "$alias" ($sourceContext): Property "${conflict.fieldLabel}" auto-updated from "${conflict.existingValue}" to "${conflict.incomingValue}" (Incoming inspection is newer by ${diffYears.toStringAsFixed(1)} years).');
              }
            }
          } else {
            // Within 3 years -> Generate conflicts for manager review
            final List<DoorConflict> processedConflicts = [];
            for (final conflict in fieldConflicts) {
              if (conflict.type == DoorConflictType.technicalMismatch ||
                  conflict.type == DoorConflictType.safetyFlagChange) {
                propertyConflictCounter++;
                final String ageDiffStr = diffYears.toStringAsFixed(1);

                logs.add(
                    '[CONFLICT QUEUED] Door Alias "$alias" ($sourceContext): Discrepancy in "${conflict.fieldLabel}" (Incoming: "${conflict.incomingValue}", DB: "${conflict.existingValue}") is within 3-year window (age diff: $ageDiffStr years). Queued for Manager.');

                if (propertyConflictCounter >= 20) {
                  final prevInspections =
                      await _getPreviousInspectionsForDoor(existingDoor.id!);
                  final String dbSources = prevInspections
                      .map((i) =>
                          'Job: ${i['jobNumber']} (Datum: ${i['date']}, Status: ${i['status']})')
                      .join(', ');

                  final String details =
                      '\n[DIAGNOSE] Mismatch in Feld "${conflict.fieldLabel}" für Alias "${conflict.incomingDoor.doorAlias}":'
                      '\n  - Originaler DB-Wert: "${conflict.existingValue}" stammt aus früheren Inspektionen: [$dbSources].'
                      '\n  - Importierter Wert: "${conflict.incomingValue}" kommt aus aktuellem Import ($sourceContext, Job: $jobNumber).'
                      '\n  - Gleicher Alias? Ja, beide verwenden den eindeutigen Alias "${conflict.incomingDoor.doorAlias}".'
                      '\n  - HINWEIS: Dies deutet darauf hin, dass die Eigenschaften der Tür zwischen den Excel-Listen verschiedener Jahre/Inspektionen geändert wurden (schlechte Excel-Datenqualität!).';

                  print(details);

                  processedConflicts.add(DoorConflict(
                    existingDoor: conflict.existingDoor,
                    incomingDoor: conflict.incomingDoor,
                    type: conflict.type,
                    fieldName: conflict.fieldName,
                    fieldLabel: conflict.fieldLabel,
                    existingValue: conflict.existingValue,
                    incomingValue: conflict.incomingValue,
                    ruleCode: conflict.ruleCode,
                    message: '${conflict.message}$details',
                    sourceContext: sourceContext,
                    compliance: conflict.compliance,
                    resolution: conflict.resolution,
                  ));
                } else {
                  processedConflicts.add(DoorConflict(
                    existingDoor: conflict.existingDoor,
                    incomingDoor: conflict.incomingDoor,
                    type: conflict.type,
                    fieldName: conflict.fieldName,
                    fieldLabel: conflict.fieldLabel,
                    existingValue: conflict.existingValue,
                    incomingValue: conflict.incomingValue,
                    ruleCode: conflict.ruleCode,
                    message: conflict.message,
                    sourceContext: sourceContext,
                    compliance: conflict.compliance,
                    resolution: conflict.resolution,
                  ));
                }
              }
            }
            conflicts.addAll(processedConflicts);
            cleanDoors.add(incoming.copyWith(id: existingDoor.id));
          }
        }
      }
    }

    return DoorMergeResult(
      cleanDoors: cleanDoors,
      conflicts: conflicts,
      protocolLogs: logs,
    );
  }

  /// Applies the Manager's conflict resolutions from [DoorConflictReviewPage]
  /// Applies a list of manager-resolved [DoorConflict]s to the Master DB
  /// in a single atomic DB transaction. Supports granular per-property resolutions.
  static Future<void> applyDoorConflictResolutions(
      List<DoorConflict> conflicts) async {
    final db = await getDb();
    final List<({String field, String value})> pendingOptionAdditions = [];
    const Set<String> intDoorFields = {'pos', 'wingCount'};
    const Set<String> boolDoorFields = {
      'closerOnHingeSide',
      'closerOnOppositeSide',
      'lintelHeightInsideOver1m',
      'lintelHeightOutsideOver1m',
      'escapeRouteSituation',
      'escapeRouteSignage',
      'blindCylinder',
      'pzCylinder',
      'escapeDirectionRespected',
      'fullPanicStandWing',
      'doorFunctionOK',
    };

    dynamic coerceFieldValue(String fieldName, String raw) {
      if (intDoorFields.contains(fieldName)) {
        return int.tryParse(raw.trim()) ?? 0;
      }
      if (boolDoorFields.contains(fieldName)) {
        final l = raw.trim().toLowerCase();
        return (l == '1' || l == 'true' || l == 'ja' || l == 'j' || l == 'yes')
            ? 1
            : 0;
      }
      return raw;
    }

    await db.transaction((txn) async {
      // Group conflicts by door (doorAlias)
      final Map<String, List<DoorConflict>> grouped = {};
      for (final conflict in conflicts) {
        final alias = conflict.incomingDoor.doorAlias?.trim() ?? '';
        final key = alias.isNotEmpty
            ? alias
            : 'NO-ALIAS-${conflict.incomingDoor.doorNumber}-${conflict.incomingDoor.floor}';
        grouped.putIfAbsent(key, () => []).add(conflict);
      }

      for (final entry in grouped.entries) {
        final doorConflicts = entry.value;

        // Skip if entire door was marked as skipped
        if (doorConflicts
            .any((c) => c.resolution == DoorResolutionAction.skip)) {
          continue;
        }

        final incomingDoor = doorConflicts.first.incomingDoor;
        final existingRef = doorConflicts
            .map((c) => c.existingDoor)
            .whereType<Door>()
            .firstOrNull;
        final alias = incomingDoor.doorAlias?.trim();
        final provAlias = incomingDoor.provisionalAlias?.trim();

        // Handle keepBoth action for identity collisions
        final keepBothConflict = doorConflicts
            .where((c) => c.resolution == DoorResolutionAction.keepBoth)
            .firstOrNull;
        if (keepBothConflict != null) {
          final newAlias = keepBothConflict.newAlias?.trim();
          if (newAlias == null || newAlias.isEmpty) {
            throw StateError(
                'Für "Beide behalten" muss ein neuer, eindeutiger Tür-Alias angegeben werden.');
          }
          final collision = await txn.query(
            'doors',
            columns: ['id'],
            where: 'doorAlias = ? OR provisionalAlias = ?',
            whereArgs: [newAlias, newAlias],
            limit: 1,
          );
          if (collision.isNotEmpty) {
            throw StateError(
                'Der neue Alias "$newAlias" ist bereits vergeben. Bitte einen eindeutigen Alias wählen.');
          }
          final newDoorMap = keepBothConflict.incomingDoor.toMap()
            ..remove('id')
            ..['doorAlias'] = newAlias
            ..['provisionalAlias'] = newAlias;
          await txn.insert('doors', newDoorMap);
          continue;
        }

        // Granular field-level updates map
        final Map<String, dynamic> propertyUpdates = {};

        for (final conflict in doorConflicts) {
          final fieldName = conflict.fieldName;

          switch (conflict.resolution) {
            case DoorResolutionAction.acceptIncoming:
              if (conflict.type == DoorConflictType.logicalViolation) break;
              if (fieldName.isNotEmpty) {
                final val = conflict.incomingDoor.toMap()[fieldName];
                propertyUpdates[fieldName] = val;
              }
              // acceptIncoming applies the value to this door ONLY — never pollutes Master dropdown options
              break;

            case DoorResolutionAction.customInput:
              if (conflict.type == DoorConflictType.logicalViolation) break;
              final customVal = conflict.customValue?.trim();
              if (fieldName.isNotEmpty &&
                  customVal != null &&
                  customVal.isNotEmpty) {
                propertyUpdates[fieldName] =
                    coerceFieldValue(fieldName, customVal);
                if (!intDoorFields.contains(fieldName) &&
                    !boolDoorFields.contains(fieldName)) {
                  pendingOptionAdditions
                      .add((field: fieldName, value: customVal));
                }
              }
              break;

            case DoorResolutionAction.addToMasterOptions:
              if (fieldName.isNotEmpty) {
                if (conflict.incomingValue.trim().isNotEmpty) {
                  pendingOptionAdditions.add(
                      (field: fieldName, value: conflict.incomingValue.trim()));
                }
                final val = conflict.incomingDoor.toMap()[fieldName];
                propertyUpdates[fieldName] = val;
              }
              break;

            case DoorResolutionAction.keepExisting:
              // Preserve existing Master value without touching Master DB or notes
              break;

            case DoorResolutionAction.skip:
            case DoorResolutionAction.keepBoth:
              break;
          }
        }

        // Resolve target Master door ID (by existingDoor.id -> doorAlias -> provisionalAlias -> doorNumber+floor)
        int? targetDoorId = existingRef?.id;
        if (targetDoorId == null && alias != null && alias.isNotEmpty) {
          final rows = await txn.query(
            'doors',
            columns: ['id'],
            where: 'doorAlias = ? OR provisionalAlias = ?',
            whereArgs: [alias, alias],
            limit: 1,
          );
          if (rows.isNotEmpty) targetDoorId = rows.first['id'] as int;
        }
        if (targetDoorId == null && provAlias != null && provAlias.isNotEmpty) {
          final rows = await txn.query(
            'doors',
            columns: ['id'],
            where: 'doorAlias = ? OR provisionalAlias = ?',
            whereArgs: [provAlias, provAlias],
            limit: 1,
          );
          if (rows.isNotEmpty) targetDoorId = rows.first['id'] as int;
        }
        if (targetDoorId == null &&
            (alias == null || alias.isEmpty) &&
            incomingDoor.doorNumber.trim().isNotEmpty) {
          final rows = await txn.query(
            'doors',
            columns: ['id'],
            where:
                "doorNumber = ? AND floor = ? AND (doorAlias IS NULL OR TRIM(doorAlias) = '')",
            whereArgs: [incomingDoor.doorNumber.trim(), incomingDoor.floor],
            limit: 1,
          );
          if (rows.isNotEmpty) targetDoorId = rows.first['id'] as int;
        }

        if (targetDoorId == null) {
          final doorMap = incomingDoor.toMap()..remove('id');
          if ((doorMap['doorAlias']?.toString().trim() ?? '').isEmpty) {
            doorMap['doorAlias'] = null;
          }
          doorMap.addAll(propertyUpdates);
          await txn.insert('doors', doorMap);
        } else if (propertyUpdates.isNotEmpty) {
          await txn.update(
            'doors',
            propertyUpdates,
            where: 'id = ?',
            whereArgs: [targetDoorId],
          );
        }
      }
    });

    // Apply Master dropdown additions ONLY after DB transaction succeeded
    for (final add in pendingOptionAdditions) {
      DoorOptionsService.addOption(add.field, add.value);
    }
    if (pendingOptionAdditions.isNotEmpty) {
      await DoorOptionsService.saveOptions();
    }
  }

  /// Returns all inspections in the master database
  static Future<List<Map<String, dynamic>>> getAllInspections() async {
    final db = await getDb();
    return await db.query('inspections', orderBy: 'date DESC');
  }

  /// Returns all distinct door aliases stored in the master database
  static Future<List<String>> getAllDoorAliases() async {
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT DISTINCT doorAlias 
      FROM doors 
      WHERE doorAlias IS NOT NULL AND TRIM(doorAlias) != ''
      ORDER BY doorAlias ASC
    ''');
    return rows.map((r) => r['doorAlias'] as String).toList();
  }

  /// Returns all distinct client names available in the master database
  static Future<List<String>> getAllClientsForExport() async {
    final db = await getDb();
    final rows = await db.rawQuery('''
      SELECT DISTINCT clientName 
      FROM inspections 
      WHERE clientName IS NOT NULL AND TRIM(clientName) != ''
      ORDER BY clientName ASC
    ''');
    return rows.map((r) => r['clientName'] as String).toList();
  }

  /// Returns full export payload for a single inspection job
  static Future<Map<String, dynamic>> getSingleInspectionExportData(
      int inspectionId) async {
    final db = await getDb();

    final inspRows = await db.query(
      'inspections',
      where: 'inspectionId = ?',
      whereArgs: [inspectionId],
      limit: 1,
    );
    if (inspRows.isEmpty) return {};

    final insp = inspRows.first;
    final isWindow = (insp['assetType']?.toString().toLowerCase() == 'window');
    final isRwa = (insp['assetType']?.toString().toLowerCase() == 'rwa');

    if (isRwa) {
      final List<Map<String, dynamic>> rwaRows = await db.rawQuery('''
        SELECT r.*, ir.id as junctionId, ir.status as junctionStatus, ir.notes as junctionNotes
        FROM rwa_systems r
        INNER JOIN inspection_rwa ir ON r.id = ir.rwaSystemId
        WHERE ir.inspectionId = ?
        ORDER BY r.id ASC
      ''', [inspectionId]);

      final List<Map<String, dynamic>> processedRwas = [];
      for (final r in rwaRows) {
        final junctionId = r['junctionId'] as int;
        final settings = await db.query(
          'inspection_rwa_settings',
          where: 'inspectionRwaId = ?',
          whereArgs: [junctionId],
          orderBy: 'id ASC',
        );
        final errors = await db.rawQuery('''
          SELECT ire.*,
                 COALESCE(NULLIF(ire.errorCode, ''), ec.code, '') as errorCode,
                 ec.description as errorDesc,
                 ec.category as errorCat
          FROM inspection_rwa_errors ire
          LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
            (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ire.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'rwa' LIMIT 1),
            (SELECT c.errorId FROM error_catalog c WHERE ire.errorCode IS NOT NULL AND ire.errorCode != '' AND c.code = ire.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'rwa' LIMIT 1)
          )
          WHERE ire.inspectionRwaId = ?
        ''', [junctionId]);

        final rwaData = Map<String, dynamic>.from(r);
        rwaData['settings'] = settings;
        rwaData['errors'] = errors;
        processedRwas.add(rwaData);
      }

      return {
        'inspection': insp,
        'rwaSystems': processedRwas,
        'windows': const <Map<String, dynamic>>[],
        'doors': const <Map<String, dynamic>>[],
      };
    }

    if (isWindow) {
      final List<Map<String, dynamic>> windowRows = await db.rawQuery('''
        SELECT w.*, iw.id as junctionId, iw.status as junctionStatus, iw.notes as junctionNotes
        FROM windows w
        INNER JOIN inspection_windows iw ON w.id = iw.windowId
        WHERE iw.inspectionId = ?
        ORDER BY w.windowNumber ASC
      ''', [inspectionId]);

      final List<Map<String, dynamic>> processedWindows = [];
      for (final w in windowRows) {
        final junctionId = w['junctionId'] as int;
        final errors = await db.rawQuery('''
          SELECT iwe.*,
                 COALESCE(NULLIF(iwe.errorCode, ''), ec.code, '') as errorCode,
                 ec.description as errorDesc,
                 ec.category as errorCat
          FROM inspection_window_errors iwe
          LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
            (SELECT c.errorId FROM error_catalog c WHERE c.errorId = iwe.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1),
            (SELECT c.errorId FROM error_catalog c WHERE iwe.errorCode IS NOT NULL AND iwe.errorCode != '' AND c.code = iwe.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'window' LIMIT 1)
          )
          WHERE iwe.inspectionWindowId = ?
        ''', [junctionId]);

        final windowData = Map<String, dynamic>.from(w);
        windowData['errors'] = errors;
        processedWindows.add(windowData);
      }

      return {
        'inspection': insp,
        'windows': processedWindows,
        'doors': const <Map<String, dynamic>>[],
      };
    }

    final List<Map<String, dynamic>> doorRows = await db.rawQuery('''
      SELECT d.*, id.id as junctionId, id.status as junctionStatus, id.notes as junctionNotes
      FROM doors d
      INNER JOIN inspection_doors id ON d.id = id.doorId
      WHERE id.inspectionId = ?
      ORDER BY d.pos ASC, d.doorNumber ASC
    ''', [inspectionId]);

    final List<Map<String, dynamic>> processedDoors = [];
    for (final d in doorRows) {
      final junctionId = d['junctionId'] as int;
      final errors = await db.rawQuery('''
        SELECT ide.id,
               ide.inspectionDoorId,
               ide.errorId,
               ide.quantity,
               ide.severity,
               ide.notes,
               ide.resolutionStatus,
               COALESCE(NULLIF(ide.errorCode, ''), ec.code, '') as errorCode,
               ec.description as errorDesc,
               ec.category as errorCat
        FROM inspection_door_errors ide
        LEFT JOIN error_catalog ec ON ec.errorId = COALESCE(
          (SELECT c.errorId FROM error_catalog c WHERE c.errorId = ide.errorId AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1),
          (SELECT c.errorId FROM error_catalog c WHERE ide.errorCode IS NOT NULL AND ide.errorCode != '' AND c.code = ide.errorCode AND LOWER(COALESCE(c.assetType, 'door')) = 'door' LIMIT 1)
        )
        WHERE ide.inspectionDoorId = ?
      ''', [junctionId]);

      final doorData = Map<String, dynamic>.from(d);
      doorData['errors'] = errors;
      processedDoors.add(doorData);
    }

    return {
      'inspection': insp,
      'doors': processedDoors,
      'windows': const <Map<String, dynamic>>[],
    };
  }

  /// Returns complete historical audit data for a single customer across all inspections
  /// (supports canonical normalized client names returned by [getAllMasterClients]).
  static Future<Map<String, dynamic>> getClientAuditExportData(
      String clientName) async {
    final db = await getDb();

    final matchingNames = await _resolveMatchingClientNames(db, clientName);
    final List<Map<String, dynamic>> inspRows;
    if (matchingNames.isNotEmpty) {
      final placeholders = List.filled(matchingNames.length, '?').join(',');
      inspRows = await db.query(
        'inspections',
        where: 'clientName IN ($placeholders)',
        whereArgs: matchingNames,
        orderBy: 'date DESC',
      );
    } else {
      inspRows = await db.query(
        'inspections',
        where: 'clientName = ?',
        whereArgs: [clientName],
        orderBy: 'date DESC',
      );
    }

    final List<Map<String, dynamic>> inspectionsWithDoors = [];

    for (final insp in inspRows) {
      final inspId = insp['inspectionId'] as int;
      final data = await getSingleInspectionExportData(inspId);
      if (data.isNotEmpty) {
        inspectionsWithDoors.add(data);
      }
    }

    return {
      'clientName': clientName,
      'inspections': inspectionsWithDoors,
    };
  }

  /// Returns full multi-client audit export data
  static Future<List<Map<String, dynamic>>> getMultiClientAuditExportData(
      List<String> clientNames) async {
    final List<Map<String, dynamic>> result = [];
    for (final client in clientNames) {
      final data = await getClientAuditExportData(client);
      if (data.isNotEmpty && (data['inspections'] as List).isNotEmpty) {
        result.add(data);
      }
    }
    return result;
  }
}
