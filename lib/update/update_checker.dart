import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_meta.dart';

class UpdateInfo {
  UpdateInfo({
    required this.latestVersion,
    required this.currentVersion,
    required this.downloadUrl,
    this.notes,
    this.mandatory = false,
    this.releasePageUrl,
    this.assetName,
  });

  final String latestVersion;
  final String currentVersion;
  final String downloadUrl;
  final String? notes;
  final bool mandatory;
  final String? releasePageUrl;
  final String? assetName;

  bool get isNewer =>
      UpdateChecker.compareVersions(latestVersion, currentVersion) > 0;

  bool get canAutoApply =>
      !Platform.isIOS && downloadUrl.isNotEmpty && assetName != null;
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

  static Future<String?> resolveGithubRepo() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final override = prefs.getString(AppMeta.githubRepoPrefsKey)?.trim();
      if (override != null && override.isNotEmpty) return override;
    } catch (_) {}
    final baked = AppMeta.githubRepo.trim();
    return baked.isEmpty ? null : baked;
  }

  static Future<void> setGithubRepo(String? repo) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = repo?.trim() ?? '';
    if (trimmed.isEmpty) {
      await prefs.remove(AppMeta.githubRepoPrefsKey);
    } else {
      await prefs.setString(AppMeta.githubRepoPrefsKey, trimmed);
    }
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
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 12);
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set('X-GitHub-Api-Version', '2022-11-28');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final body = await response.transform(utf8.decoder).join();
      client.close(force: true);

      if (response.statusCode == 404) {
        return UpdateCheckResult.error('Release nenalezen (404) — je repo veřejné?');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return UpdateCheckResult.error(
          'GitHub odpověděl ${response.statusCode}.',
        );
      }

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
      if (suffix != null) {
        for (final raw in assets) {
          if (raw is! Map) continue;
          final name = (raw['name'] as String?) ?? '';
          final lower = name.toLowerCase();
          if (lower.endsWith(suffix) || lower.contains('-$suffix')) {
            downloadUrl = raw['browser_download_url'] as String?;
            assetName = name;
            break;
          }
        }
      }

      // iOS / missing asset: fall back to release page.
      if (downloadUrl == null || downloadUrl.isEmpty) {
        downloadUrl = htmlUrl ?? 'https://github.com/$repo/releases/latest';
        assetName = null;
      }

      final update = UpdateInfo(
        latestVersion: latest,
        currentVersion: current,
        downloadUrl: downloadUrl,
        notes: releaseBody,
        mandatory: _isMandatory(body: releaseBody, name: releaseName),
        releasePageUrl: htmlUrl,
        assetName: assetName,
      );

      return update.isNewer
          ? UpdateCheckResult.available(update)
          : UpdateCheckResult.upToDate(update);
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
    if (!await canLaunchUrl(uri)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Download zip, extract, launch updater script, then exit.
  static Future<void> downloadAndApply(UpdateInfo info) async {
    if (!info.canAutoApply) {
      throw StateError('Na této platformě nelze autoaktualizaci aplikovat.');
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

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 30);
    final request = await client.getUrl(Uri.parse(info.downloadUrl));
    request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    final response =
        await request.close().timeout(const Duration(minutes: 5));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      client.close(force: true);
      throw StateError('Stažení selhalo (${response.statusCode}).');
    }
    final sink = File(zipPath).openWrite();
    await response.pipe(sink);
    await sink.close();
    client.close(force: true);

    final extractDir = Directory(p.join(workDir.path, 'extract'));
    await extractDir.create(recursive: true);
    await _extractZip(zipPath, extractDir.path);

    final sourceDir = _findPayloadDir(extractDir);
    final installDir = _installDir();
    final script = _findUpdaterScript(extractDir, sourceDir);

    if (Platform.isMacOS) {
      await _launchMacUpdater(
        scriptPath: script.path,
        sourceApp: _findMacApp(sourceDir).path,
        targetApp: installDir,
      );
    } else if (Platform.isWindows) {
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

  /// Prefer system unzip/tar so Unix execute bits survive (Dart archive drops them).
  static Future<void> _extractZip(String zipPath, String destDir) async {
    if (Platform.isMacOS) {
      final r = await Process.run('unzip', ['-o', zipPath, '-d', destDir]);
      if (r.exitCode == 0) {
        await _restoreMacExecBits(Directory(destDir));
        return;
      }
    } else if (Platform.isWindows) {
      final r = await Process.run('tar', ['-xf', zipPath, '-C', destDir]);
      if (r.exitCode == 0) return;
    }

    await extractFileToDisk(zipPath, destDir);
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

  static Directory _findPayloadDir(Directory extractDir) {
    // Prefer directory that contains the updater script or Seznam.app / Seznam.exe
    final entities = extractDir.listSync();
    for (final e in entities) {
      if (e is Directory) {
        final name = p.basename(e.path);
        if (name.endsWith('.app')) return e.parent;
        final kids = e.listSync().map((x) => p.basename(x.path).toLowerCase());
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
    for (final e in sourceDir.listSync()) {
      if (e is Directory && e.path.endsWith('.app')) return e;
    }
    throw StateError('V ZIP není Seznam.app');
  }

  static File _findUpdaterScript(Directory extractDir, Directory sourceDir) {
    final names = Platform.isWindows
        ? ['aktualizace.ps1']
        : ['aktualizace.sh'];
    for (final dir in [sourceDir, extractDir, sourceDir.parent]) {
      for (final name in names) {
        final f = File(p.join(dir.path, name));
        if (f.existsSync()) return f;
      }
    }
    // Also search one level deep
    for (final e in extractDir.listSync(recursive: true)) {
      if (e is File && names.contains(p.basename(e.path))) return e;
    }
    throw StateError('V ZIP chybí aktualizační skript.');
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
    // Delayed start: give this process time to exit and release file locks.
    final bat = StringBuffer()
      ..writeln('@echo off')
      ..writeln('rem Seznam auto-update launcher')
      ..writeln('ping 127.0.0.1 -n 3 >nul')
      ..writeln(
        'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden '
        '-File "$ps1Dest" '
        '-Zdroj "$sourceDir" '
        '-Cil "$targetDir" '
        '-AppPid $pid',
      );
    await File(batPath).writeAsString(bat.toString());

    // Start-Process breaks away from the Flutter job object on Windows.
    final escapedBat = batPath.replaceAll("'", "''");
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-Command',
        "Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', '$escapedBat') -WindowStyle Hidden",
      ],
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
