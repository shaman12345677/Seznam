import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/repository.dart';
import '../import/importers.dart';
import '../theme/color_palette.dart';
import '../update/update_checker.dart';
import '../vault/biometric_unlock.dart';
import '../vault/scoped_access.dart';
import '../vault/vault_crypto.dart';
import '../vault/vault_store.dart';

const _themeModeKey = 'theme_mode';
const _colorPaletteKey = 'color_palette';
const _hideInactiveKey = 'hide_inactive_people';
const _searchSecretsKey = 'search_secrets';
const _onlyWithAccessCodeKey = 'only_with_access_code';
const _deviceSiteFilterKey = 'device_site_filter';
const _idleLockMinutesKey = 'idle_lock_minutes';
const _lastUpdateCheckKey = 'last_update_check_ms';
/// Sentinel stored in prefs when filtering devices without a site.
const _deviceSiteEmptySentinel = '__empty__';

class AppState extends ChangeNotifier {
  AppState() {
    _init();
  }

  final VaultStore store = VaultStore();
  final BiometricUnlock biometric = BiometricUnlock();
  Repository? repository;

  /// True only while loading prefs at startup.
  bool booting = true;

  /// True while unlock / create / import-style work is in progress.
  bool loading = false;
  bool unlocked = false;
  bool biometricAutoTried = false;
  String? savedVaultPath;
  String? error;
  String searchQuery = '';
  SearchScope searchScope = SearchScope.all;
  List<SearchHit> results = [];
  DateTime? lastActivity;
  Timer? _lockTimer;
  Timer? _conflictTimer;
  ThemeMode themeMode = ThemeMode.system;
  ColorPalette colorPalette = ColorPalette.slate;
  bool hideInactivePeople = true;
  bool searchSecrets = false;
  bool onlyWithAccessCode = false;
  /// `null` = no site filter; `''` = devices without site; otherwise exact site.
  String? deviceSiteFilter;
  List<String> deviceSites = [];
  int idleLockMinutes = 15;
  UpdateCheckResult? pendingUpdate;
  bool offerBiometricSetup = false;

  Duration get inactivityLock => Duration(minutes: idleLockMinutes);
  static const updateCheckInterval = Duration(hours: 24);
  static const conflictPollInterval = Duration(seconds: 45);

  Future<void> _init() async {
    savedVaultPath = await VaultStore.loadSavedVaultPath();
    if (ScopedAccess.isNeeded) {
      final scoped = await ScopedAccess.resolveStoredPath();
      if (scoped != null && scoped.isNotEmpty) {
        savedVaultPath = scoped;
        await VaultStore.saveVaultPath(scoped);
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_themeModeKey);
      themeMode = switch (raw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      colorPalette = ColorPaletteX.fromId(prefs.getString(_colorPaletteKey));
      hideInactivePeople = prefs.getBool(_hideInactiveKey) ?? true;
      searchSecrets = prefs.getBool(_searchSecretsKey) ?? false;
      onlyWithAccessCode = prefs.getBool(_onlyWithAccessCodeKey) ?? false;
      final rawSite = prefs.getString(_deviceSiteFilterKey);
      if (rawSite == null) {
        deviceSiteFilter = null;
      } else if (rawSite == _deviceSiteEmptySentinel) {
        deviceSiteFilter = '';
      } else {
        deviceSiteFilter = rawSite;
      }
      idleLockMinutes = prefs.getInt(_idleLockMinutesKey) ?? 15;
      if (idleLockMinutes < 1) idleLockMinutes = 1;
      if (idleLockMinutes > 240) idleLockMinutes = 240;
    } catch (_) {}
    store.onConflict = () => notifyListeners();
    booting = false;
    notifyListeners();
  }

  Future<void> setHideInactivePeople(bool value) async {
    hideInactivePeople = value;
    notifyListeners();
    await refreshSearch();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_hideInactiveKey, value);
    } catch (_) {}
  }

  Future<void> setOnlyWithAccessCode(bool value) async {
    onlyWithAccessCode = value;
    notifyListeners();
    await refreshSearch();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onlyWithAccessCodeKey, value);
    } catch (_) {}
  }

  Future<void> setDeviceSiteFilter(String? site) async {
    deviceSiteFilter = site;
    notifyListeners();
    await refreshSearch();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (site == null) {
        await prefs.remove(_deviceSiteFilterKey);
      } else if (site.isEmpty) {
        await prefs.setString(_deviceSiteFilterKey, _deviceSiteEmptySentinel);
      } else {
        await prefs.setString(_deviceSiteFilterKey, site);
      }
    } catch (_) {}
  }

  Future<void> setSearchSecrets(bool value) async {
    searchSecrets = value;
    notifyListeners();
    await refreshSearch();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_searchSecretsKey, value);
    } catch (_) {}
  }

  Future<void> setIdleLockMinutes(int minutes) async {
    idleLockMinutes = minutes.clamp(1, 240);
    touch();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_idleLockMinutesKey, idleLockMinutes);
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };
      await prefs.setString(_themeModeKey, value);
    } catch (_) {}
  }

  Future<void> setColorPalette(ColorPalette palette) async {
    colorPalette = palette;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_colorPaletteKey, palette.id);
    } catch (_) {}
  }

  void touch() {
    lastActivity = DateTime.now();
    _lockTimer?.cancel();
    _lockTimer = Timer(inactivityLock, () {
      if (unlocked) {
        lock();
      }
    });
  }

  void _startConflictPolling() {
    _conflictTimer?.cancel();
    _conflictTimer = Timer.periodic(conflictPollInterval, (_) {
      unawaited(checkVaultConflict());
    });
  }

  void _stopConflictPolling() {
    _conflictTimer?.cancel();
    _conflictTimer = null;
  }

  Future<String> _resolveVaultPath(String? preferred) async {
    if (ScopedAccess.isNeeded) {
      if (preferred != null && preferred.isNotEmpty) {
        await ScopedAccess.rememberPath(preferred);
      }
      final scoped = await ScopedAccess.resolveStoredPath();
      if (scoped != null && scoped.isNotEmpty) {
        savedVaultPath = scoped;
        await VaultStore.saveVaultPath(scoped);
        return scoped;
      }
    }
    final path = preferred ?? savedVaultPath;
    if (path == null || path.isEmpty) {
      throw const VaultException('Nejdřív vyberte cestu k vault souboru.');
    }
    return path;
  }

  Future<void> createVault(String directory, String password) async {
    error = null;
    loading = true;
    notifyListeners();
    try {
      await ScopedAccess.rememberPath(directory);
      await store.createVault(directory: directory, password: password);
      repository = Repository(store);
      savedVaultPath = store.vaultPath;
      if (store.vaultPath != null) {
        await ScopedAccess.rememberPath(store.vaultPath!);
      }
      unlocked = true;
      offerBiometricSetup = false;
      touch();
      _startConflictPolling();
      await refreshSearch();
      unawaited(maybeCheckForUpdates());
      unawaited(_maybeOfferBiometric());
    } on VaultException catch (e) {
      error = e.message;
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> unlock(String password, {String? vaultPath}) async {
    error = null;
    loading = true;
    notifyListeners();
    try {
      final path = await _resolveVaultPath(vaultPath);
      await store.unlock(vaultPath: path, password: password);
      repository = Repository(store);
      savedVaultPath = store.vaultPath;
      if (store.vaultPath != null) {
        await ScopedAccess.rememberPath(store.vaultPath!);
      }
      unlocked = true;
      offerBiometricSetup = false;
      touch();
      _startConflictPolling();
      await refreshSearch();
      unawaited(maybeCheckForUpdates());
      unawaited(_maybeOfferBiometric());
    } on VaultException catch (e) {
      error = e.message;
    } on FileSystemException catch (e) {
      // Pojistka, kdyby IO uniklo mimo VaultStore mapování.
      error = 'Nelze načíst vault: $e';
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> unlockWithBiometrics() async {
    error = null;
    biometricAutoTried = true;
    loading = true;
    notifyListeners();
    try {
      final path = await _resolveVaultPath(savedVaultPath);
      // One prompt only — never call unlockPassword twice.
      final password = await biometric.unlockPassword(expectedVaultPath: path);
      if (password == null || password.isEmpty) {
        throw const VaultException(
          'Biometrie zrušena, nebo není uložené heslo. Přihlaste se hlavním heslem.',
        );
      }
      await store.unlock(vaultPath: path, password: password);
      repository = Repository(store);
      savedVaultPath = store.vaultPath;
      unlocked = true;
      offerBiometricSetup = false;
      touch();
      _startConflictPolling();
      await refreshSearch();
      unawaited(maybeCheckForUpdates());
    } on BiometricException catch (e) {
      error = e.message;
    } on VaultException catch (e) {
      error = e.message;
    } on FileSystemException catch (e) {
      error = 'Nelze načíst vault: $e';
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> _maybeOfferBiometric() async {
    if (!await biometric.isSupported) return;
    if (await biometric.isEnabled()) return;
    offerBiometricSetup = true;
    notifyListeners();
  }

  void dismissBiometricOffer() {
    offerBiometricSetup = false;
    notifyListeners();
  }

  Future<void> enableBiometricUnlock() async {
    final path = store.vaultPath;
    final password = store.unlockedPassword;
    if (path == null || password == null) {
      throw const VaultException('Vault není odemčený.');
    }
    await biometric.enable(vaultPath: path, password: password);
    offerBiometricSetup = false;
    notifyListeners();
  }

  Future<void> disableBiometricUnlock() async {
    await biometric.disable();
    notifyListeners();
  }

  /// Quiet background check at most once per [updateCheckInterval].
  Future<void> maybeCheckForUpdates({bool force = false}) async {
    try {
      if (!force && !await UpdateChecker.isAutoUpdateEnabled()) return;

      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastUpdateCheckKey) ?? 0;
      final due = DateTime.now().millisecondsSinceEpoch - last >
          updateCheckInterval.inMilliseconds;
      if (!force && !due) return;

      final result = await UpdateChecker.check();
      await prefs.setInt(
        _lastUpdateCheckKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      if (result.hasUpdate) {
        pendingUpdate = result;
        notifyListeners();
      }
    } catch (_) {
      // Ignore background failures.
    }
  }

  void clearPendingUpdate() {
    pendingUpdate = null;
    notifyListeners();
  }

  Future<void> lock() async {
    _lockTimer?.cancel();
    _stopConflictPolling();
    await store.lock();
    repository = null;
    unlocked = false;
    biometricAutoTried = false;
    results = [];
    notifyListeners();
  }

  Future<void> setVaultPath(String path) async {
    savedVaultPath = path;
    await VaultStore.saveVaultPath(path);
    await ScopedAccess.rememberPath(path);
    notifyListeners();
  }

  Future<void> changePassword(String newPassword) async {
    await store.changePassword(newPassword);
    await biometric.updateStoredPassword(newPassword);
    touch();
    notifyListeners();
  }

  Future<void> refreshSearch() async {
    final repo = repository;
    if (repo == null) return;
    deviceSites = await repo.listDeviceSites();
    results = await repo.search(
      searchQuery,
      searchScope,
      hideInactivePeople: hideInactivePeople,
      searchSecrets: searchSecrets,
      onlyWithAccessCode: onlyWithAccessCode,
      deviceSite: deviceSiteFilter,
    );
    notifyListeners();
  }

  Future<void> setSearch(String query) async {
    searchQuery = query;
    touch();
    await refreshSearch();
  }

  Future<void> setScope(SearchScope scope) async {
    searchScope = scope;
    touch();
    await refreshSearch();
  }

  Future<ImportResult> previewImport(List<String> paths) async {
    final repo = repository;
    if (repo == null) throw StateError('Vault není odemčený');
    touch();
    return repo.previewImport(paths);
  }

  Future<ImportResult> importFiles(List<String> paths) async {
    final repo = repository;
    if (repo == null) throw StateError('Vault není odemčený');
    touch();
    final importers = Importers(repo);
    var result = ImportResult();
    await repo.runBatch(() async {
      for (final path in paths) {
        final r = await importers.importFile(path);
        result = result.merge(r);
      }
      // Always scrub duplicates left from older imports / overlapping files
      final cleaned = await repo.cleanupDuplicates();
      if (cleaned.codes + cleaned.credentials + cleaned.licenses > 0) {
        result = result.merge(ImportResult(
          messages: [
            'Odstraněno duplicit: ${cleaned.codes} kódů, '
                '${cleaned.credentials} hesel, ${cleaned.licenses} licencí',
          ],
        ));
      }
    });
    await refreshSearch();
    return result;
  }

  Future<void> forcePersist() async {
    await store.persist(force: true);
    touch();
    notifyListeners();
  }

  Future<void> reloadVaultFromDisk() async {
    await store.reloadFromDisk();
    repository = Repository(store);
    touch();
    await refreshSearch();
    notifyListeners();
  }

  Future<void> checkVaultConflict() async {
    if (!unlocked) return;
    if (await store.hasExternalChange()) {
      store.hasUnresolvedConflict = true;
      notifyListeners();
    }
  }

  Future<({int codes, int credentials, int licenses})> cleanupDuplicates() async {
    final repo = repository;
    if (repo == null) throw StateError('Vault není odemčený');
    touch();
    final result = await repo.cleanupDuplicates();
    await refreshSearch();
    return result;
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _stopConflictPolling();
    super.dispose();
  }
}
