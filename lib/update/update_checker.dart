import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_meta.dart';
import 'update_security.dart';

class UpdateInfo {
  UpdateInfo({
    required this.latestVersion,
    required this.currentVersion,
    required this.downloadUrl,
    this.notes,
    this.mandatory = false,
    this.releasePageUrl,
    this.assetName,
    this.sha256,
    this.tag,
  });

  final String latestVersion;
  final String currentVersion;
  final String downloadUrl;
  final String? notes;
  final bool mandatory;
  final String? releasePageUrl;
  final String? assetName;
  final String? sha256;
  final String? tag;

  bool get isNewer =>
      UpdateChecker.compareVersions(latestVersion, currentVersion) > 0;

  /// Auto-apply jen se ZIP + povinným SHA-256 z SHA256SUMS.
  bool get canAutoApply =>
      !Platform.isIOS &&
      downloadUrl.isNotEmpty &&
      assetName != null &&
      sha256 != null &&
      sha256!.isNotEmpty;
}

class UpdateCheckResult {
  UpdateCheckResult._({
    this.update,
    this.error,
    this.skippedReason,
  });

  factory UpdateCheckResult.available(UpdateInfo info) =>
      UpdateCheckResult._(update: info);

  factory UpdateCheckResult.upToDate(UpdateInfo info) =>
      UpdateCheckResult._(update: info);

  factory UpdateCheckResult.error(String message) =>
      UpdateCheckResult._(error: message);

  factory UpdateCheckResult.skipped(String reason) =>
      UpdateCheckResult._(skippedReason: reason);

  final UpdateInfo? update;
  final String? error;
  final String? skippedReason;

  bool get hasUpdate => update?.isNewer == true;
  bool get isUpToDate => update != null && !update!.isNewer;
}

class UpdateChecker {
  static const _userAgent = 'Seznam-Updater/1.0.4';
  static const _maxDownloadBytes = 400 * 1024 * 1024; // 400 MB

  static Future<String?> resolveGithubRepo() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final override = prefs.getString(AppMeta.githubRepoPrefsKey)?.trim();
      if (override != null &&
          override.isNotEmpty &&
          UpdateSecurity.isAllowedRepoOverride(
            override,
            AppMeta.githubRepo,
          )) {
        return override;
      }
    } catch (_) {}
    final baked = AppMeta.githubRepo.trim();
    return baked.isEmpty ? null : baked;
  }

  static Future<void> setGithubRepo(String? repo) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = repo?.trim() ?? '';
    if (trimmed.isEmpty) {
      await prefs.remove(AppMeta.githubRepoPrefsKey);
      return;
    }
    if (!UpdateSecurity.isAllowedRepoOverride(trimmed, AppMeta.githubRepo)) {
      throw const UpdateSecurityException(
        'Repo musí být ve tvaru owner/name a mít stejného ownera '
        'jako výchozí build.',
      );
    }
    await prefs.setString(AppMeta.githubRepoPrefsKey, trimmed);
  }

  static Future<bool> isAutoUpdateEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(AppMeta.autoUpdatePrefsKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> setAutoUpdateEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AppMeta.autoUpdatePrefsKey, enabled);
  }

  /// Legacy prefs key cleanup (old JSON feed).
  static Future<void> clearLegacyFeedUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('update_feed_url');
    } catch (_) {}
  }

  static Future<PackageInfo> currentPackage() => PackageInfo.fromPlatform();

  static String _stripTag(String tag) {
    var t = tag.trim();
    if (t.startsWith('v') || t.startsWith('V')) {
      t = t.substring(1);
    }
    return t;
  }

  static bool _isMandatory({
    required String? body,
    required String? name,
  }) {
    final hay = '${name ?? ''}\n${body ?? ''}'.toLowerCase();
    return hay.contains('[mandatory]') ||
        hay.contains('mandatory: true') ||
        hay.contains('povinná aktualizace');
  }

  /// Preferovaný platformní asset (macOS / Windows).
  static String? _preferredAssetFromHashes(Map<String, String> hashes) {
    final names = hashes.keys
        .where((n) => n.toUpperCase() != 'SHA256SUMS')
        .where(UpdateSecurity.isSafeAssetName)
        .toSet()
        .toList();
    if (names.isEmpty) return null;

    int rank(String name) {
      final lower = name.toLowerCase();
      var score = 0;
      if (Platform.isMacOS) {
        if (lower.contains('win') || lower.endsWith('.exe')) return -1000;
        if (lower.endsWith('.zip')) score += 30;
        if (lower.endsWith('.dmg')) score += 20;
        if (lower.contains('macos') || lower.contains('darwin')) score += 10;
        if (lower.contains('notarized') || lower.contains('notarised')) {
          score += 15;
        }
        if (lower.contains('arm64') || lower.contains('aarch64')) score += 40;
      } else if (Platform.isWindows) {
        if (lower.contains('macos') || lower.contains('darwin')) return -1000;
        if (lower.contains('win') && lower.endsWith('.zip')) score += 50;
        if (lower.endsWith('.zip')) score += 20;
        if (lower.contains('x64') || lower.contains('win-x64')) score += 30;
      }
      return score;
    }

    names.sort((a, b) => rank(b).compareTo(rank(a)));
    final best = names.first;
    return rank(best) < 0 ? null : best;
  }

  static Future<UpdateCheckResult> check() async {
    final repo = await resolveGithubRepo();
    if (repo == null) {
      return UpdateCheckResult.skipped(
        'GitHub repo (owner/name) zatím není nastavené.',
      );
    }
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)) {
      return UpdateCheckResult.error('Neplatný formát repo: očekáváno owner/name.');
    }

    final info = await PackageInfo.fromPlatform();
    final current = info.version;

    try {
      // 1) Primárně bez API (HTML redirect + releases/download) — nebere kvótu 60/h.
      UpdateSecurityException? htmlError;
      try {
        final offer = await _lookupViaHtmlFallback(repo: repo, current: current);
        return _resultFromOffer(offer);
      } on RateLimitException catch (e) {
        htmlError = e;
      } on UpdateSecurityException catch (e) {
        htmlError = e;
      } catch (e) {
        htmlError = UpdateSecurityException('$e');
      }

      // 2) API fallback (anonymně, bez Authorization).
      try {
        final offer = await _lookupViaApi(repo: repo, current: current);
        return _resultFromOffer(offer);
      } on RateLimitException catch (e) {
        return UpdateCheckResult.error(
          'Kontrola aktualizace selhala (rate limit).\n'
          'Bez API: ${htmlError.message}\nAPI: ${e.message}',
        );
      } catch (e) {
        return UpdateCheckResult.error(
          'Kontrola aktualizace selhala.\n'
          'Bez API: ${htmlError.message}\nAPI: $e',
        );
      }
    } on SocketException {
      return UpdateCheckResult.error('Bez připojení k síti.');
    } on FormatException {
      return UpdateCheckResult.error('Odpověď GitHubu není platné JSON.');
    } catch (e) {
      return UpdateCheckResult.error('Kontrola selhala: $e');
    }
  }

  static UpdateCheckResult _resultFromOffer(UpdateInfo offer) {
    return offer.isNewer
        ? UpdateCheckResult.available(offer)
        : UpdateCheckResult.upToDate(offer);
  }

  /// `/releases/latest` → 302 Location …/tag/vX → SHA256SUMS + asset URL.
  static Future<UpdateInfo> _lookupViaHtmlFallback({
    required String repo,
    required String current,
  }) async {
    final tag = await _resolveLatestTagViaHtml(repo);
    final latest = _stripTag(tag);
    final sumsUrl = UpdateSecurity.releaseDownloadUrl(repo, tag, 'SHA256SUMS');
    final sumText = await _httpGetString(
      Uri.parse(sumsUrl),
      timeout: const Duration(seconds: 30),
      maxBytes: 256 * 1024,
    );
    final hashes = UpdateSecurity.parseSha256Sums(sumText);
    if (hashes.isEmpty) {
      throw const UpdateSecurityException(
        'SHA256SUMS je prázdný nebo ve špatném formátu.',
      );
    }
    if (compareVersions(current, latest) >= 0) {
      return UpdateInfo(
        latestVersion: latest,
        currentVersion: current,
        downloadUrl: UpdateSecurity.releasesLatestHtml(repo),
        releasePageUrl: 'https://github.com/$repo/releases/tag/$tag',
        tag: tag,
      );
    }
    final assetName = _preferredAssetFromHashes(hashes);
    if (assetName == null) {
      throw UpdateSecurityException(
        'Je dostupná verze $latest, ale SHA256SUMS nemá vhodný '
        '${Platform.isMacOS ? 'macOS' : 'Windows'} asset (.zip).',
      );
    }
    final sha = hashes[assetName] ?? hashes[assetName.toLowerCase()];
    if (sha == null || sha.isEmpty) {
      throw UpdateSecurityException(
        'Je dostupná verze $latest, ale chybí SHA256SUMS pro $assetName.',
      );
    }
    final url = UpdateSecurity.releaseDownloadUrl(repo, tag, assetName);
    UpdateSecurity.assertAllowedDownloadUri(Uri.parse(url));
    return UpdateInfo(
      latestVersion: latest,
      currentVersion: current,
      downloadUrl: url,
      releasePageUrl: 'https://github.com/$repo/releases/tag/$tag',
      assetName: assetName,
      sha256: sha,
      tag: tag,
    );
  }

  static Future<String> _resolveLatestTagViaHtml(String repo) async {
    var current = Uri.parse(UpdateSecurity.releasesLatestHtml(repo));
    for (var hop = 0; hop < 8; hop++) {
      UpdateSecurity.assertAllowedDownloadUri(current);
      final res = await _httpExchange(
        current,
        method: 'GET',
        accept: 'text/html',
        timeout: const Duration(seconds: 20),
        maxBytes: 64 * 1024,
        drainBody: true,
      );
      if (res.isRedirect && res.location != null) {
        final next = current.resolve(res.location!);
        UpdateSecurity.assertAllowedDownloadUri(next);
        try {
          return UpdateSecurity.tagFromReleasesUrl(next);
        } catch (_) {
          current = next;
          continue;
        }
      }
      if (res.statusCode == 200) {
        return UpdateSecurity.tagFromReleasesUrl(current);
      }
      if (UpdateSecurity.isRateLimitResponse(
        statusCode: res.statusCode,
        headers: res.headers,
        bodyText: res.bodyText,
      )) {
        throw RateLimitException(
          UpdateSecurity.formatRateLimitMessage(
            statusCode: res.statusCode,
            headers: res.headers,
          ),
        );
      }
      throw UpdateSecurityException(
        'Nelze načíst releases/latest (HTTP ${res.statusCode}).',
      );
    }
    throw const UpdateSecurityException(
      'Příliš mnoho redirectů při zjišťování latest tagu.',
    );
  }

  static Future<UpdateInfo> _lookupViaApi({
    required String repo,
    required String current,
  }) async {
    final uri = Uri.parse(UpdateSecurity.releasesApiLatest(repo));
    final body = await _httpGetString(
      uri,
      timeout: const Duration(seconds: 20),
      accept: 'application/vnd.github+json',
    );
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) {
      throw const UpdateSecurityException('Neplatná odpověď GitHub API.');
    }
    final tag = (json['tag_name'] as String?)?.trim();
    if (tag == null || tag.isEmpty) {
      throw const UpdateSecurityException('Release nemá tag_name.');
    }
    final latest = _stripTag(tag);
    final releaseBody = json['body'] as String?;
    final releaseName = json['name'] as String?;
    final htmlUrl = json['html_url'] as String?;
    final assets = json['assets'];
    if (assets is! List) {
      throw const UpdateSecurityException('Release nemá assets.');
    }

    // Nejdřív verze — když jsme aktuální, nehlásíme chybějící SHA256SUMS.
    if (compareVersions(current, latest) >= 0) {
      return UpdateInfo(
        latestVersion: latest,
        currentVersion: current,
        downloadUrl: htmlUrl ?? UpdateSecurity.releasesLatestHtml(repo),
        releasePageUrl: htmlUrl,
        notes: releaseBody,
        tag: tag,
      );
    }

    Map? sumsAsset;
    final assetMaps = <Map>[];
    for (final raw in assets) {
      if (raw is! Map) continue;
      assetMaps.add(raw);
      final name = ((raw['name'] as String?) ?? '').toUpperCase();
      if (name == 'SHA256SUMS') sumsAsset = raw;
    }
    if (sumsAsset == null) {
      throw const UpdateSecurityException(
        'Release postrádá soubor SHA256SUMS. Bez něj update odmítám.',
      );
    }

    // Preferuj github.com/…/download/… (nebere API kvótu).
    final sumsUrl = UpdateSecurity.releaseDownloadUrl(repo, tag, 'SHA256SUMS');
    String sumText;
    try {
      sumText = await _httpGetString(
        Uri.parse(sumsUrl),
        timeout: const Duration(seconds: 30),
        maxBytes: 256 * 1024,
      );
    } catch (_) {
      final fallback = sumsAsset['browser_download_url'] as String?;
      if (fallback == null || fallback.isEmpty) rethrow;
      sumText = await _httpGetString(
        Uri.parse(fallback),
        timeout: const Duration(seconds: 30),
        maxBytes: 256 * 1024,
      );
    }
    final hashes = UpdateSecurity.parseSha256Sums(sumText);
    if (hashes.isEmpty) {
      throw const UpdateSecurityException(
        'SHA256SUMS je prázdný nebo ve špatném formátu.',
      );
    }

    // Sestav „virtuální“ hash mapu jmen z assetů release + SHA256SUMS.
    final namesFromAssets = <String>{};
    for (final a in assetMaps) {
      final n = a['name'] as String?;
      if (n != null && UpdateSecurity.isSafeAssetName(n)) namesFromAssets.add(n);
    }
    // Preferuj jména, která jsou v SHA256SUMS.
    final pickSource = <String, String>{
      for (final e in hashes.entries)
        if (UpdateSecurity.isSafeAssetName(e.key)) e.key: e.value,
    };
    final assetName = _preferredAssetFromHashes(pickSource) ??
        _preferredAssetFromHashes({
          for (final n in namesFromAssets)
            if (hashes.containsKey(n) || hashes.containsKey(n.toLowerCase()))
              n: hashes[n] ?? hashes[n.toLowerCase()]!,
        });
    if (assetName == null) {
      throw UpdateSecurityException(
        'Je dostupná verze $latest, ale release nemá vhodný '
        '${Platform.isMacOS ? 'macOS' : 'Windows'} ZIP asset.',
      );
    }
    final sha = hashes[assetName] ?? hashes[assetName.toLowerCase()];
    if (sha == null || sha.isEmpty) {
      throw UpdateSecurityException(
        'Je dostupná verze $latest, ale chybí SHA256SUMS pro $assetName.',
      );
    }
    final url = UpdateSecurity.releaseDownloadUrl(repo, tag, assetName);
    UpdateSecurity.assertAllowedDownloadUri(Uri.parse(url));

    final mandatory = _isMandatory(body: releaseBody, name: releaseName);
    return UpdateInfo(
      latestVersion: latest,
      currentVersion: current,
      downloadUrl: url,
      notes: releaseBody,
      mandatory: mandatory,
      releasePageUrl: htmlUrl,
      assetName: assetName,
      sha256: sha,
      tag: tag,
    );
  }

  static Future<bool> openDownload(String url) async {
    final uri = Uri.parse(url);
    try {
      UpdateSecurity.assertAllowedDownloadUri(uri);
    } on UpdateSecurityException {
      return false;
    }
    if (!await canLaunchUrl(uri)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Download zip, verify SHA-256, extract safely, launch updater script, then exit.
  static Future<void> downloadAndApply(UpdateInfo info) async {
    if (!info.canAutoApply) {
      throw const UpdateSecurityException(
        'Autoaktualizace vyžaduje ZIP asset a SHA256SUMS na release.',
      );
    }
    if (!UpdateSecurity.isSafeAssetName(info.assetName!)) {
      throw const UpdateSecurityException('Neplatný název balíčku aktualizace.');
    }

    final tempRoot = await getTemporaryDirectory();
    final workDir = Directory(
      p.join(
        tempRoot.path,
        'seznam-update-${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await workDir.create(recursive: true);
    final zipPath = p.join(workDir.path, info.assetName!);

    await _downloadToFile(Uri.parse(info.downloadUrl), zipPath);
    await UpdateSecurity.assertFileSha256(File(zipPath), info.sha256!);

    final extractDir = Directory(p.join(workDir.path, 'extract'));
    await extractDir.create(recursive: true);
    await _extractZip(zipPath, extractDir.path);
    UpdateSecurity.assertExtractedTreeSafe(extractDir);

    final sourceDir = _findPayloadDir(extractDir);
    final installDir = _installDir();
    final script = _findUpdaterScript(sourceDir, extractDir);

    if (Platform.isMacOS) {
      final app = _findMacApp(sourceDir);
      await _verifyMacCodeSignature(app.path);
      await _launchMacUpdater(
        scriptPath: script.path,
        sourceApp: app.path,
        targetApp: installDir,
      );
    } else if (Platform.isWindows) {
      final exe = File(p.join(sourceDir.path, 'Seznam.exe'));
      if (!await exe.exists()) {
        throw const UpdateSecurityException('V ZIP chybí Seznam.exe.');
      }
      await _launchWinUpdater(
        scriptPath: script.path,
        sourceDir: sourceDir.path,
        targetDir: installDir,
      );
    } else {
      throw const UpdateSecurityException('Nepodporovaná platforma.');
    }

    await Future<void>.delayed(const Duration(milliseconds: 1200));
    exit(0);
  }

  // ─── HTTP (anonymní, bez Authorization) ───────────────────────────

  static Future<String> _httpGetString(
    Uri uri, {
    required Duration timeout,
    int maxBytes = 2 * 1024 * 1024,
    String accept =
        'application/octet-stream, application/vnd.github+json, text/plain, */*',
  }) async {
    final bytes = await _downloadBytes(
      uri,
      maxBytes: maxBytes,
      timeout: timeout,
      accept: accept,
    );
    return utf8.decode(bytes);
  }

  static Future<void> _downloadToFile(Uri uri, String path) async {
    final bytes = await _downloadBytes(
      uri,
      maxBytes: _maxDownloadBytes,
      timeout: const Duration(minutes: 5),
    );
    await File(path).writeAsBytes(bytes, flush: true);
  }

  /// Ruční follow redirectů + anonymní retry na 401/403 + rate-limit detekce.
  static Future<List<int>> _downloadBytes(
    Uri start, {
    required int maxBytes,
    required Duration timeout,
    String accept =
        'application/octet-stream, application/vnd.github+json, text/plain, */*',
  }) async {
    UpdateSecurity.assertAllowedDownloadUri(start);
    var current = start;
    var anonymousRetryUsed = false;
    for (var hop = 0; hop < 8; hop++) {
      UpdateSecurity.assertAllowedDownloadUri(current);
      final res = await _httpExchange(
        current,
        method: 'GET',
        accept: accept,
        timeout: timeout,
        maxBytes: maxBytes,
      );
      if (res.isRedirect && res.location != null) {
        current = current.resolve(res.location!);
        continue;
      }
      if (UpdateSecurity.isRateLimitResponse(
        statusCode: res.statusCode,
        headers: res.headers,
        bodyText: res.bodyText,
      )) {
        throw RateLimitException(
          UpdateSecurity.formatRateLimitMessage(
            statusCode: res.statusCode,
            headers: res.headers,
          ),
        );
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        if (!anonymousRetryUsed) {
          anonymousRetryUsed = true;
          // Retry anonymně na stejné URL (žádný Authorization).
          continue;
        }
        throw UpdateSecurityException(
          'GitHub odpověděl HTTP ${res.statusCode}. '
          'Repozitář je veřejný — updater nepoužívá token. '
          'Zkontrolujte síť / rate limit.',
        );
      }
      if (res.statusCode == 404) {
        throw const UpdateSecurityException(
          'Soubor nenalezen (404) — je repo veřejné a je nahraný SHA256SUMS?',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw UpdateSecurityException(
          'Stažení selhalo (HTTP ${res.statusCode}).',
        );
      }
      return res.bodyBytes;
    }
    throw const UpdateSecurityException('Příliš mnoho HTTP redirectů.');
  }

  static Future<_HttpResult> _httpExchange(
    Uri uri, {
    required String method,
    required String accept,
    required Duration timeout,
    int maxBytes = 2 * 1024 * 1024,
    bool drainBody = false,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 30);
    // Žádný ambient token — veřejný repo.
    try {
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, accept);
      request.headers.removeAll(HttpHeaders.authorizationHeader);
      final response = await request.close().timeout(timeout);
      final isRedirect = response.isRedirect ||
          response.statusCode == 301 ||
          response.statusCode == 302 ||
          response.statusCode == 303 ||
          response.statusCode == 307 ||
          response.statusCode == 308;
      final location = response.headers.value(HttpHeaders.locationHeader);

      if (drainBody || isRedirect) {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (builder.length + chunk.length > maxBytes) break;
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        return _HttpResult(
          statusCode: response.statusCode,
          headers: response.headers,
          bodyBytes: bytes,
          location: location,
          isRedirect: isRedirect,
        );
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (builder.length + chunk.length > maxBytes) {
          throw const UpdateSecurityException(
            'Stažený soubor je příliš velký.',
          );
        }
        builder.add(chunk);
      }
      return _HttpResult(
        statusCode: response.statusCode,
        headers: response.headers,
        bodyBytes: builder.takeBytes(),
        location: location,
        isRedirect: isRedirect,
      );
    } finally {
      client.close(force: true);
    }
  }

  // ─── Extract ──────────────────────────────────────────────────────

  /// Prefer system unzip/tar (symlinky + execute bits); ZIP slip vždy blokovat.
  static Future<void> _extractZip(String zipPath, String destDir) async {
    final bytes = await File(zipPath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    for (final file in archive.files) {
      UpdateSecurity.assertSafeArchiveEntry(file.name, destDir);
    }

    if (Platform.isMacOS) {
      final r = await Process.run('unzip', ['-o', zipPath, '-d', destDir]);
      if (r.exitCode == 0) {
        UpdateSecurity.assertExtractedTreeSafe(Directory(destDir));
        await _restoreMacExecBits(Directory(destDir));
        return;
      }
    } else if (Platform.isWindows) {
      final r = await Process.run('tar', ['-xf', zipPath, '-C', destDir]);
      if (r.exitCode == 0) {
        UpdateSecurity.assertExtractedTreeSafe(Directory(destDir));
        return;
      }
    }

    // Fallback: soubory + symlinky uvnitř dest (zip-slip blokován výše).
    for (final file in archive.files) {
      UpdateSecurity.assertSafeArchiveEntry(file.name, destDir);
      final outPath = p.join(destDir, file.name);
      if (file.isSymbolicLink) {
        final target = utf8.decode(file.content as List<int>);
        UpdateSecurity.assertSafeSymlinkTarget(
          linkPath: outPath,
          target: target,
          destDir: destDir,
        );
        await Directory(p.dirname(outPath)).create(recursive: true);
        await Link(outPath).create(target, recursive: false);
        continue;
      }
      if (file.isFile) {
        final out = File(outPath);
        await out.parent.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
    UpdateSecurity.assertExtractedTreeSafe(Directory(destDir));
    if (Platform.isMacOS) {
      await _restoreMacExecBits(Directory(destDir));
    }
  }

  static Future<void> _restoreMacExecBits(Directory root) async {
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final path = entity.path;
      final base = p.basename(path);
      final looksBinary = !base.contains('.') ||
          base.endsWith('.dylib') ||
          base.endsWith('.so') ||
          base == 'Seznam' ||
          base == 'FlutterMacOS' ||
          base == 'App' ||
          base == 'objective_c' ||
          base == 'sqlite3' ||
          base.endsWith('.sh');
      if (!looksBinary) continue;
      try {
        final result = await Process.run('file', ['-b', path]);
        final desc = (result.stdout as String?) ?? '';
        if (desc.contains('Mach-O') ||
            desc.contains('script') ||
            path.endsWith('.sh') ||
            path.endsWith('.dylib')) {
          await Process.run('chmod', ['+x', path]);
        }
      } catch (_) {}
    }
  }

  static Future<void> _verifyMacCodeSignature(String appPath) async {
    final verify = await Process.run(
      'codesign',
      ['--verify', '--deep', '--strict', appPath],
    );
    if (verify.exitCode != 0) {
      final err = (verify.stderr as String?)?.trim() ?? '';
      throw UpdateSecurityException(
        'codesign ověření selhalo — aktualizace zrušena. $err',
      );
    }
  }

  static Directory _findPayloadDir(Directory extractDir) {
    final entities = extractDir.listSync(followLinks: false);
    for (final e in entities) {
      if (e is Directory) {
        final name = p.basename(e.path);
        if (name.endsWith('.app')) return e.parent;
        final kids = e
            .listSync(followLinks: false)
            .map((x) => p.basename(x.path).toLowerCase());
        if (kids.contains('seznam.exe') ||
            kids.contains('aktualizace.ps1') ||
            kids.contains('aktualizace.sh') ||
            kids.any((k) => k.endsWith('.app'))) {
          return e;
        }
      }
    }
    return extractDir;
  }

  static Directory _findMacApp(Directory sourceDir) {
    if (sourceDir.path.endsWith('.app')) return sourceDir;
    for (final e in sourceDir.listSync(followLinks: false)) {
      if (e is Directory && e.path.endsWith('.app')) return e;
    }
    throw const UpdateSecurityException('V ZIP není Seznam.app');
  }

  /// Jen top-level vedle payloadu — žádné rekurzivní hledání skriptů.
  static File _findUpdaterScript(Directory sourceDir, Directory extractDir) {
    final name = Platform.isWindows ? 'aktualizace.ps1' : 'aktualizace.sh';
    for (final dir in [sourceDir, extractDir]) {
      final f = File(p.join(dir.path, name));
      if (f.existsSync()) return f;
    }
    throw UpdateSecurityException('V kořeni ZIP chybí $name.');
  }

  static String _installDir() {
    final exe = Platform.resolvedExecutable;
    if (Platform.isMacOS) {
      final macos = File(exe).parent;
      final contents = macos.parent;
      return contents.parent.path;
    }
    return File(exe).parent.path;
  }

  static Future<void> _launchMacUpdater({
    required String scriptPath,
    required String sourceApp,
    required String targetApp,
  }) async {
    await Process.start(
      '/bin/bash',
      [
        scriptPath,
        '--zdroj',
        sourceApp,
        '--cil',
        targetApp,
        '--pid',
        '$pid',
      ],
      mode: ProcessStartMode.detached,
      workingDirectory: p.dirname(scriptPath),
    );
  }

  static Future<void> _launchWinUpdater({
    required String scriptPath,
    required String sourceDir,
    required String targetDir,
  }) async {
    final support = Directory(
      p.join(
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path,
        'Seznam',
      ),
    );
    await support.create(recursive: true);

    final ps1Dest = p.join(support.path, 'aktualizace.ps1');
    await File(scriptPath).copy(ps1Dest);

    final batPath = p.join(support.path, 'run-update.cmd');
    final bat = StringBuffer()
      ..writeln('@echo off')
      ..writeln('rem Seznam auto-update launcher')
      ..writeln('ping 127.0.0.1 -n 3 >nul')
      ..writeln(
        'powershell.exe -NoProfile -WindowStyle Hidden -Command '
        '"Unblock-File -LiteralPath \'$ps1Dest\'"',
      )
      ..writeln(
        'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden '
        '-File "$ps1Dest" '
        '-Zdroj "$sourceDir" '
        '-Cil "$targetDir" '
        '-AppPid $pid',
      );
    await File(batPath).writeAsString(bat.toString());

    await Process.start(
      batPath,
      const [],
      mode: ProcessStartMode.detached,
      workingDirectory: support.path,
    );
  }

  /// Semver-ish compare: "1.2.3" vs "1.10.0". Returns >0 if a > b.
  static int compareVersions(String a, String b) {
    List<int> parts(String v) {
      final core = v.split('+').first.split('-').first;
      return core
          .split('.')
          .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
    }

    final pa = parts(a);
    final pb = parts(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}

class _HttpResult {
  _HttpResult({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
    required this.isRedirect,
    this.location,
  });

  final int statusCode;
  final HttpHeaders headers;
  final List<int> bodyBytes;
  final bool isRedirect;
  final String? location;

  String get bodyText {
    try {
      return utf8.decode(bodyBytes);
    } catch (_) {
      return '';
    }
  }
}
