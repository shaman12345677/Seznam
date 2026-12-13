import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'vault_crypto.dart';

const vaultPathKey = 'vault_path';
const vaultFileName = 'seznam.vault';

class VaultStore {
  VaultStore();

  Database? _db;
  String? _password;
  String? _vaultPath;
  String? _tempDbPath;
  DateTime? lastSavedAt;
  DateTime? _vaultFileMtime;
  bool hasUnresolvedConflict = false;
  void Function()? onConflict;

  Database get db {
    final database = _db;
    if (database == null) {
      throw StateError('Vault není odemčený.');
    }
    return database;
  }

  bool get isUnlocked => _db != null;
  String? get vaultPath => _vaultPath;

  /// Mtime of the vault file as last read/written by this session.
  DateTime? get knownVaultFileMtime => _vaultFileMtime;

  /// Current mtime of the vault file on disk (null if missing).
  Future<DateTime?> vaultFileMtime() async {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return null;
    final file = File(vaultPath);
    if (!await file.exists()) return null;
    return file.lastModified();
  }

  static Future<String?> loadSavedVaultPath() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(vaultPathKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveVaultPath(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(vaultPathKey, path);
    } catch (_) {
      // Ignored in unit tests without plugin bindings.
    }
  }

  Future<void> createVault({
    required String directory,
    required String password,
  }) async {
    final vaultPath = p.join(directory, vaultFileName);
    if (await File(vaultPath).exists()) {
      throw const VaultException('Vault soubor v této složce už existuje.');
    }

    final tempPath = await _prepareTempDb();
    final database = await openDatabase(
      tempPath,
      version: 1,
      onCreate: (db, version) async {
        await _createSchema(db);
      },
    );

    _db = database;
    _password = password;
    _vaultPath = vaultPath;
    _tempDbPath = tempPath;
    hasUnresolvedConflict = false;
    await saveVaultPath(vaultPath);
    await persist(force: true);
  }

  Future<void> unlock({
    required String vaultPath,
    required String password,
  }) async {
    final file = File(vaultPath);
    if (!await file.exists()) {
      throw const VaultException('Vault soubor nebyl nalezen.');
    }

    // OneDrive/Files On-Demand může při hydrataci hodit errno 60 (ETIMEDOUT).
    final encrypted = await _readVaultBytes(file);
    final plaintext = await VaultCrypto.decrypt(encrypted, password);
    final tempPath = await _prepareTempDb();
    await _writePrivateFile(tempPath, plaintext);

    final database = await openDatabase(tempPath);
    await _ensureSchema(database);

    _db = database;
    _password = password;
    _vaultPath = vaultPath;
    _tempDbPath = tempPath;
    hasUnresolvedConflict = false;
    await saveVaultPath(vaultPath);
    try {
      _vaultFileMtime = await file.lastModified();
    } on FileSystemException catch (e) {
      // mtime z cloudu není kritické pro odemčení
      if (!_isCloudIoTimeout(e)) rethrow;
      _vaultFileMtime = DateTime.now();
    }
    lastSavedAt = _vaultFileMtime;
  }

  /// Čtení vaultu s retry — cloud placeholder (OneDrive) často timeoutne napoprvé.
  Future<Uint8List> _readVaultBytes(File file) async {
    const attempts = 4;
    Object? lastError;
    for (var i = 0; i < attempts; i++) {
      try {
        if (i > 0) {
          // Lehké „pošťouchnutí“ hydratace (stat / open).
          try {
            await file.length();
          } catch (_) {}
          await Future<void>.delayed(Duration(seconds: 1 + i));
        }
        final bytes = await file
            .readAsBytes()
            .timeout(const Duration(seconds: 60));
        return Uint8List.fromList(bytes);
      } on TimeoutException catch (e) {
        lastError = e;
      } on FileSystemException catch (e) {
        lastError = e;
        if (!_isCloudIoTimeout(e) || i == attempts - 1) {
          throw _mapVaultIoException(e, file.path);
        }
      } catch (e) {
        lastError = e;
        if (i == attempts - 1) rethrow;
      }
    }
    throw VaultException(
      _cloudTimeoutMessage(file.path, detail: '$lastError'),
    );
  }

  static bool _isCloudIoTimeout(FileSystemException e) {
    final code = e.osError?.errorCode;
    // macOS/iOS ETIMEDOUT=60, Windows ERROR_TIMEOUT / WSAETIMEDOUT často 1460/10060
    if (code == 60 || code == 10060 || code == 1460) return true;
    final hay = '${e.message} ${e.osError ?? ''}'.toLowerCase();
    return hay.contains('timed out') ||
        hay.contains('timeout') ||
        hay.contains('operation timed out');
  }

  static bool _looksLikeCloudPath(String path) {
    final lower = path.toLowerCase();
    return lower.contains('onedrive') ||
        lower.contains('cloudstorage') ||
        lower.contains('google drive') ||
        lower.contains('googledrive') ||
        lower.contains('dropbox') ||
        lower.contains('icloud');
  }

  static String _cloudTimeoutMessage(String path, {String? detail}) {
    final cloud = _looksLikeCloudPath(path);
    final buf = StringBuffer();
    if (cloud) {
      buf.writeln(
        'Čtení vaultu z cloudu vypršelo (soubor možná není stažený lokálně).',
      );
      buf.writeln(
        'Ve Finderu u seznam.vault zvolte „Vždy uchovávat na tomto zařízení“ '
        '(OneDrive / Files On-Demand), počkejte na stažení a zkuste znovu.',
      );
    } else {
      buf.writeln('Čtení vault souboru vypršelo.');
    }
    if (detail != null && detail.isNotEmpty) {
      buf.writeln();
      buf.write('Detail: $detail');
    }
    return buf.toString().trim();
  }

  static VaultException _mapVaultIoException(
    FileSystemException e,
    String path,
  ) {
    if (_isCloudIoTimeout(e)) {
      return VaultException(_cloudTimeoutMessage(path, detail: '$e'));
    }
    return VaultException('Nelze načíst vault: $e');
  }

  /// True when the vault file on disk differs from what we last read/wrote.
  Future<bool> hasExternalChange() async {
    final vaultPath = _vaultPath;
    final known = _vaultFileMtime;
    if (vaultPath == null || known == null) return false;
    final file = File(vaultPath);
    if (!await file.exists()) return false;
    final current = await file.lastModified();
    return current.millisecondsSinceEpoch != known.millisecondsSinceEpoch;
  }

  Future<void> persist({bool force = false}) async {
    final database = _db;
    final password = _password;
    final vaultPath = _vaultPath;
    final tempPath = _tempDbPath;
    if (database == null ||
        password == null ||
        vaultPath == null ||
        tempPath == null) {
      return;
    }

    if (!force && await hasExternalChange()) {
      hasUnresolvedConflict = true;
      onConflict?.call();
      throw const VaultConflictException();
    }

    // Close so WAL is flushed into the main DB file, then reopen.
    await database.close();
    final bytes = await File(tempPath).readAsBytes();
    final encrypted =
        await VaultCrypto.encrypt(Uint8List.fromList(bytes), password);

    final target = File(vaultPath);
    if (await target.exists()) {
      // Keep previous cloud/local copy before overwrite (esp. conflict force).
      try {
        final bak = File('$vaultPath.bak');
        await target.copy(bak.path);
      } catch (_) {}
    }
    final tmp = File('$vaultPath.tmp');
    await tmp.writeAsBytes(encrypted, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(vaultPath);

    _db = await openDatabase(tempPath);
    _vaultFileMtime = await File(vaultPath).lastModified();
    lastSavedAt = _vaultFileMtime;
    hasUnresolvedConflict = false;
  }

  /// Discard in-memory DB and reload encrypted vault from disk.
  Future<void> reloadFromDisk() async {
    final vaultPath = _vaultPath;
    final password = _password;
    if (vaultPath == null || password == null) {
      throw const VaultException('Vault není odemčený.');
    }
    final oldTemp = _tempDbPath;
    if (_db != null) {
      await _db!.close();
      _db = null;
    }
    if (oldTemp != null) {
      final f = File(oldTemp);
      if (await f.exists()) await f.delete();
    }
    await unlock(vaultPath: vaultPath, password: password);
  }

  Future<void> changePassword(String newPassword) async {
    if (_db == null) throw StateError('Vault není odemčený.');
    _password = newPassword;
    await persist(force: true);
  }

  /// Current vault password while unlocked (for enabling biometric unlock).
  String? get unlockedPassword => _password;

  Future<void> lock() async {
    if (_db != null) {
      try {
        // persist() closes and reopens _db — must close again afterwards.
        await persist();
      } on VaultConflictException {
        // Prefer locking even if cloud conflict; local edits may be lost.
      } catch (_) {
        // still lock
      }
    }
    final open = _db;
    _db = null;
    if (open != null) {
      try {
        await open.close();
      } catch (_) {}
    }

    final tempPath = _tempDbPath;
    _password = null;
    _tempDbPath = null;
    _vaultFileMtime = null;
    hasUnresolvedConflict = false;

    if (tempPath != null) {
      // Wipe + delete main file + SQLite sidecars only after connection is closed.
      for (final path in [tempPath, '$tempPath-wal', '$tempPath-shm']) {
        await _secureDelete(path);
      }
    }
  }

  /// Override for tests without path_provider plugins.
  static Directory Function()? tempDirectoryOverride;

  Future<String> _prepareTempDb() async {
    final base = tempDirectoryOverride != null
        ? tempDirectoryOverride!()
        : await getTemporaryDirectory();
    // Bundle ID change / cleared caches: path_provider may return a path
    // that does not exist yet (PathNotFoundException on write).
    final dir = Directory(p.join(base.path, 'seznam_vault_tmp'));
    await dir.create(recursive: true);
    await _restrictDirPermissions(dir);
    final path = p.join(
      dir.path,
      'seznam_unlocked_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    final existing = File(path);
    if (await existing.exists()) {
      await _secureDelete(path);
    }
    return path;
  }

  Future<void> _writePrivateFile(String path, List<int> bytes) async {
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    await _restrictFilePermissions(file);
  }

  Future<void> _restrictDirPermissions(Directory dir) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['700', dir.path]);
    } catch (_) {}
  }

  Future<void> _restrictFilePermissions(File file) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }

  /// Best-effort overwrite before delete (omezí recovery plaintext DB).
  Future<void> _secureDelete(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return;
      final length = await f.length();
      if (length > 0 && length < 256 * 1024 * 1024) {
        await f.writeAsBytes(List<int>.filled(length, 0), flush: true);
      }
      await f.delete();
    } catch (_) {}
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
CREATE TABLE persons (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  phone TEXT,
  email TEXT,
  login TEXT,
  department TEXT,
  workplace TEXT,
  role TEXT,
  note TEXT,
  active INTEGER NOT NULL DEFAULT 1
)''');
    await db.execute('''
CREATE TABLE access_codes (
  id TEXT PRIMARY KEY,
  person_id TEXT NOT NULL,
  type TEXT NOT NULL,
  value TEXT NOT NULL,
  FOREIGN KEY(person_id) REFERENCES persons(id) ON DELETE CASCADE
)''');
    await db.execute('''
CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  type TEXT NOT NULL,
  ip TEXT,
  mac TEXT,
  building TEXT,
  door TEXT,
  floor TEXT,
  site TEXT,
  note TEXT
)''');
    await db.execute('''
CREATE TABLE credentials (
  id TEXT PRIMARY KEY,
  person_id TEXT,
  device_id TEXT,
  label TEXT NOT NULL,
  username TEXT,
  secret TEXT NOT NULL,
  FOREIGN KEY(person_id) REFERENCES persons(id) ON DELETE CASCADE,
  FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE CASCADE
)''');
    await db.execute('''
CREATE TABLE licenses (
  id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL,
  type TEXT NOT NULL,
  key TEXT NOT NULL,
  FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE CASCADE
)''');
    await db.execute('''
CREATE TABLE locations (
  id TEXT PRIMARY KEY,
  door TEXT NOT NULL,
  room TEXT,
  building TEXT,
  inventory_note TEXT,
  site TEXT
)''');
    await db.execute('''
CREATE TABLE person_devices (
  person_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  PRIMARY KEY(person_id, device_id),
  FOREIGN KEY(person_id) REFERENCES persons(id) ON DELETE CASCADE,
  FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE CASCADE
)''');
    await _createCustomTables(db);
    await db.execute('''
CREATE TABLE meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
)''');
    await db.insert('meta', {
      'key': 'created_at',
      'value': DateTime.now().toIso8601String(),
    });
  }

  Future<void> _createCustomTables(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS custom_sections (
  id TEXT PRIMARY KEY,
  person_id TEXT,
  device_id TEXT,
  title TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  FOREIGN KEY(person_id) REFERENCES persons(id) ON DELETE CASCADE,
  FOREIGN KEY(device_id) REFERENCES devices(id) ON DELETE CASCADE
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS custom_fields (
  id TEXT PRIMARY KEY,
  section_id TEXT NOT NULL,
  label TEXT NOT NULL,
  value TEXT NOT NULL,
  is_secret INTEGER NOT NULL DEFAULT 0,
  FOREIGN KEY(section_id) REFERENCES custom_sections(id) ON DELETE CASCADE
)''');
  }

  Future<void> _ensureSchema(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='persons'",
    );
    if (tables.isEmpty) {
      await _createSchema(db);
      return;
    }
    await _migratePersonsColumns(db);
    await _createCustomTables(db);
    await _migrateCustomSectionOrder(db);
  }

  Future<void> _migratePersonsColumns(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(persons)');
    final cols = info.map((r) => r['name'] as String).toSet();
    for (final col in ['email', 'login', 'department', 'workplace']) {
      if (!cols.contains(col)) {
        await db.execute('ALTER TABLE persons ADD COLUMN $col TEXT');
      }
    }
  }

  Future<void> _migrateCustomSectionOrder(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(custom_sections)');
    if (info.isEmpty) return;
    final cols = info.map((r) => r['name'] as String).toSet();
    if (!cols.contains('sort_order')) {
      await db.execute(
        'ALTER TABLE custom_sections ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0',
      );
      final rows = await db.query('custom_sections', orderBy: 'title COLLATE NOCASE');
      for (var i = 0; i < rows.length; i++) {
        await db.update(
          'custom_sections',
          {'sort_order': i},
          where: 'id = ?',
          whereArgs: [rows[i]['id']],
        );
      }
    }
  }
}
