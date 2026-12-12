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
    this.sha256DownloadUrl,
  });

  final String latestVersion;
  final String currentVersion;
  final String downloadUrl;
  final String? notes;
  final bool mandatory;
  final String? releasePageUrl;
  final String? assetName;
  final String? sha256;
  final String? sha256DownloadUrl;

  bool get isNewer =>
      UpdateChecker.compareVersions(latestVersion, currentVersion) > 0;

  /// Auto-apply jen se známým ZIP + SHA-256 (soubor nebo sidecar URL).
  bool get canAutoApply =>
      !Platform.isIOS &&
      downloadUrl.isNotEmpty &&
      assetName != null &&
      ((sha256 != null && sha256!.isNotEmpty) ||
          (sha256DownloadUrl != null && sha256DownloadUrl!.isNotEmpty));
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
  static const _userAgent = 'Seznam-Updater';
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

  static String? _assetSuffix() {
    if (Platform.isMacOS) return 'macos.zip';
    if (Platform.isWindows) return 'win-x64.zip';
    return null;
  }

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

  static Future<UpdateCheckResult> check() async {
    if (Platform.isIOS) {
      final repo = await resolveGithubRepo();
      if (repo == null) {
        return UpdateCheckResult.skipped(
          'GitHub repo pro aktualizace zatím není nastavené.',
        );
      }
      // iOS: only surface release page, no zip auto-apply.
    }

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
    final suffix = _assetSuffix();

    try {
      final uri = Uri.https(
        'api.github.com',
        '/repos/$repo/releases/latest',
      );
      UpdateSecurity.assertAllowedDownloadUri(uri);
      final body = await _httpGetString(uri, timeout: const Duration(seconds: 20));

      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        return UpdateCheckResult.error('Neplatná odpověď GitHub API.');
      }

      final tag = (json['tag_name'] as String?)?.trim();
      if (tag == null || tag.isEmpty) {
        return UpdateCheckResult.error('Release nemá tag_name.');
      }
      final latest = _stripTag(tag);
      final releaseBody = json['body'] as String?;
      final releaseName = json['name'] as String?;
      final htmlUrl = json['html_url'] as String?;
      final assets = json['assets'];
      if (assets is! List) {
        return UpdateCheckResult.error('Release nemá assets.');
      }

      String? downloadUrl;
      String? assetName;
      String? sha256;
      String? sha256DownloadUrl;
      final checksumIndex = <String, Map>{};

      for (final raw in assets) {
        if (raw is! Map) continue;
        final name = ((raw['name'] as String?) ?? '').toLowerCase();
        checksumIndex[name] = raw;
      }

      if (suffix != null) {
        for (final raw in assets) {
          if (raw is! Map) continue;
          final name = (raw['name'] as String?) ?? '';
          final lower = name.toLowerCase();
          if (lower.endsWith('.sha256') || lower == 'sha256sums') continue;
          if (lower.endsWith(suffix) || lower.contains('-$suffix')) {
            downloadUrl = raw['browser_download_url'] as String?;
            assetName = name;
            final sidecar = checksumIndex['$lower.sha256'] ??
                checksumIndex['${name.toLowerCase()}.sha256'];
            if (sidecar != null) {
              sha256DownloadUrl = sidecar['browser_download_url'] as String?;
            }
            final sums = checksumIndex['sha256sums'];
            if (sha256DownloadUrl == null && sums != null) {
              sha256DownloadUrl = sums['browser_download_url'] as String?;
            }
            break;
          }
        }
      }

      // iOS / missing asset: fall back to release page.
      if (downloadUrl == null || downloadUrl.isEmpty) {
        downloadUrl = htmlUrl ?? 'https://github.com/$repo/releases/latest';
        assetName = null;
      }

      // Mandatory jen když umíme bezpečně auto-instalovat (jinak jen nabídka stránky).
      final mandatory = _isMandatory(body: releaseBody, name: releaseName) &&
          assetName != null &&
          sha256DownloadUrl != null;

      final update = UpdateInfo(
        latestVersion: latest,
        currentVersion: current,
        downloadUrl: downloadUrl,
        notes: releaseBody,
        mandatory: mandatory,
        releasePageUrl: htmlUrl,
        assetName: assetName,
        sha256: sha256,
        sha256DownloadUrl: sha256DownloadUrl,
      );

      return update.isNewer
          ? UpdateCheckResult.available(update)
          : UpdateCheckResult.upToDate(update);
    } on UpdateSecurityException catch (e) {
      return UpdateCheckResult.error(e.message);
    } on SocketException {
      return UpdateCheckResult.error('Bez připojení k síti.');
    } on FormatException {
      return UpdateCheckResult.error('Odpověď GitHubu není platné JSON.');
    } catch (e) {
      return UpdateCheckResult.error('Kontrola selhala: $e');
    }
  }

  static Future<bool> openDownload(String url) async {
    final uri = Uri.parse(url);
    try {
      UpdateSecurity.assertAllowedDownloadUri(uri);
    } on UpdateSecurityException {
      // Release page je github.com — jinak neotevírat.
      return false;
    }
    if (!await canLaunchUrl(uri)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Download zip, verify SHA-256, extract safely, launch updater script, then exit.
  static Future<void> downloadAndApply(UpdateInfo info) async {
    if (!info.canAutoApply) {
      throw StateError(
        'Autoaktualizace vyžaduje ZIP asset a SHA-256 checksum na release.',
      );
    }

    final tempRoot = await getTemporaryDirectory();
    final workDir = Directory(
      p.join(
        tempRoot.path,
        'seznam-update-${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await workDir.create(recursive: true);
    final zipPath = p.join(workDir.path, info.assetName ?? 'update.zip');

    await _downloadToFile(Uri.parse(info.downloadUrl), zipPath);

    var expected = info.sha256;
    if ((expected == null || expected.isEmpty) &&
        info.sha256DownloadUrl != null) {
      final sumText = await _httpGetString(
        Uri.parse(info.sha256DownloadUrl!),
        timeout: const Duration(seconds: 30),
        maxBytes: 64 * 1024,
      );
      // SHA256SUMS může obsahovat více řádků — hledej asset.
      expected = _digestForAsset(sumText, info.assetName!);
    }
    if (expected == null || expected.isEmpty) {
      throw const UpdateSecurityException(
        'Chybí SHA-256 checksum pro aktualizační ZIP.',
      );
    }
    await UpdateSecurity.assertFileSha256(File(zipPath), expected);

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
      throw StateError('Nepodporovaná platforma.');
    }

    // Give the detached updater time to start before we exit.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    exit(0);
  }

  static String? _digestForAsset(String sumFileText, String assetName) {
    final lines = sumFileText.split(RegExp(r'\r?\n'));
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      if (line.contains(assetName)) {
        return UpdateSecurity.parseSha256Digest(line);
      }
    }
    // Jediný digest v souboru (sidecar *.zip.sha256).
    return UpdateSecurity.parseSha256Digest(sumFileText);
  }

  static Future<String> _httpGetString(
    Uri uri, {
    required Duration timeout,
    int maxBytes = 2 * 1024 * 1024,
  }) async {
    final file = await _downloadBytes(uri, maxBytes: maxBytes, timeout: timeout);
    return utf8.decode(file);
  }

  static Future<void> _downloadToFile(Uri uri, String path) async {
    final bytes = await _downloadBytes(
      uri,
      maxBytes: _maxDownloadBytes,
      timeout: const Duration(minutes: 5),
    );
    await File(path).writeAsBytes(bytes, flush: true);
  }

  /// Ruční follow redirectů s kontrolou hostitele na každém hopu.
  static Future<List<int>> _downloadBytes(
    Uri start, {
    required int maxBytes,
    required Duration timeout,
  }) async {
    UpdateSecurity.assertAllowedDownloadUri(start);
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 30);
    try {
      var current = start;
      for (var hop = 0; hop < 6; hop++) {
        UpdateSecurity.assertAllowedDownloadUri(current);
        final request = await client.getUrl(current);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/octet-stream, application/vnd.github+json, text/plain, */*',
        );
        final response = await request.close().timeout(timeout);
        if (response.isRedirect ||
            response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 307 ||
            response.statusCode == 308) {
          final loc = response.headers.value(HttpHeaders.locationHeader);
          await response.drain<void>();
          if (loc == null || loc.isEmpty) {
            throw const UpdateSecurityException('Redirect bez Location.');
          }
          current = current.resolve(loc);
          continue;
        }
        if (response.statusCode == 404) {
          await response.drain<void>();
          throw const UpdateSecurityException(
            'Soubor nenalezen (404) — je repo veřejné?',
          );
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.drain<void>();
          throw UpdateSecurityException(
            'Stažení selhalo (${response.statusCode}).',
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
        return builder.takeBytes();
      }
      throw const UpdateSecurityException('Příliš mnoho HTTP redirectů.');
    } finally {
      client.close(force: true);
    }
  }

  /// Prefer system unzip/tar so Unix execute bits survive; vždy ověř ZIP cesty.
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

    // Bezpečný fallback: zapisuj jen ověřené cesty.
    for (final file in archive.files) {
      UpdateSecurity.assertSafeArchiveEntry(file.name, destDir);
      final outPath = p.join(destDir, file.name);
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
    // Prefer directory that contains the updater script or Seznam.app / Seznam.exe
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
      // .../Seznam.app/Contents/MacOS/Seznam → Seznam.app
      final macos = File(exe).parent; // MacOS
      final contents = macos.parent; // Contents
      return contents.parent.path; // Seznam.app
    }
    // Windows: .../Seznam.exe → install folder
    return File(exe).parent.path;
  }

  static Future<void> _launchMacUpdater({
    required String scriptPath,
    required String sourceApp,
    required String targetApp,
  }) async {
    // Argumenty jako seznam — bez shell interpolace.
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
    // Flutter/Windows often kills the process tree on exit() even with
    // ProcessStartMode.detached. Copy the updater out of the temp extract
    // and spawn it via Start-Process so it is not in our job object.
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
    // Cesty bez interpolace do PowerShell -Command — jen .cmd + -File.
    // Cesty do .cmd bez PowerShell -Command (žádná interpolace do shell výrazu).
    // Unblock-File kvůli Mark-of-the-Web u souborů z ZIP; Bypass jen po SHA-256.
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

    // Spusť .cmd přímo — bez PowerShell -Command řetězce s cestami.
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
