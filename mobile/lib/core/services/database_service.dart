import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';

/// Manages the local SQLite database for history and preferences.
class DatabaseService {
  final String? _dbPathOverride;

  DatabaseService({String? dbPath}) : _dbPathOverride = dbPath;

  static final DatabaseService instance = DatabaseService();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    final String dbPath =
        _dbPathOverride ??
        p.join(await getDatabasesPath(), AppConstants.dbName);
    return openDatabase(
      dbPath,
      version: AppConstants.dbVersion,
      onCreate: _onCreate,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE ${AppConstants.tableHistory} (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        type       TEXT    NOT NULL,
        input      TEXT,
        result     TEXT    NOT NULL,
        image_path TEXT,
        created_at TEXT    NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE ${AppConstants.tablePreferences} (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.insert(AppConstants.tablePreferences, {
      'key': AppConstants.prefTtsSpeed,
      'value': '0.5',
    });
    await db.insert(AppConstants.tablePreferences, {
      'key': AppConstants.prefTtsPitch,
      'value': '1.0',
    });
    await db.insert(AppConstants.tablePreferences, {
      'key': AppConstants.prefHighContrast,
      'value': 'false',
    });
    await db.insert(AppConstants.tablePreferences, {
      'key': AppConstants.prefSaveHistory,
      'value': 'true',
    });
  }

  // ── History ───────────────────────────────────────────────────────────────

  Future<bool> isHistoryEnabled() async {
    final val = await getPreference(AppConstants.prefSaveHistory);
    return (val ?? 'true') == 'true';
  }

  /// Inserts history only when the save_history preference is enabled.
  /// Avoids persisting temporary image paths unnecessarily.
  Future<int?> insertHistoryIfEnabled({
    required String type,
    required String result,
    String? input,
  }) async {
    if (!await isHistoryEnabled()) {
      return null;
    }
    return insertHistory(
      type: type,
      input: input,
      result: result,
      imagePath: null,
    );
  }

  Future<int> insertHistory({
    required String type,
    required String result,
    String? input,
    String? imagePath,
  }) async {
    final db = await database;
    return db.insert(AppConstants.tableHistory, {
      'type': type,
      'input': input,
      'result': result,
      'image_path': imagePath,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getHistory({int limit = 50}) async {
    final db = await database;
    return db.query(
      AppConstants.tableHistory,
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  Future<void> deleteHistory(int id) async {
    final db = await database;
    await db.delete(
      AppConstants.tableHistory,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> clearHistory() async {
    final db = await database;
    await db.delete(AppConstants.tableHistory);
  }

  // ── Preferences ───────────────────────────────────────────────────────────

  Future<bool> isHighContrastEnabled() async {
    final val = await getPreference(AppConstants.prefHighContrast);
    return (val ?? 'false') == 'true';
  }

  Future<String?> getPreference(String key) async {
    final db = await database;
    final rows = await db.query(
      AppConstants.tablePreferences,
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setPreference(String key, String value) async {
    final db = await database;
    await db.insert(AppConstants.tablePreferences, {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
      debugPrint('DatabaseService: closed.');
    }
  }
}
