import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Hostitelé povolené pro stažení aktualizací (GitHub Releases CDN).
const kUpdateAllowedHosts = <String>{
  'github.com',
  'api.github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
  'github-releases.githubusercontent.com',
};

/// Bezpečnostní kontroly pro self-update (testovatelné bez Flutter bindingů).
class UpdateSecurity {
  /// `https` + allowlist hostitele (včetně subdomén `*.githubusercontent.com`).
  static void assertAllowedDownloadUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const UpdateSecurityException(
        'Aktualizace musí jít jen přes HTTPS.',
      );
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty) {
      throw const UpdateSecurityException('URL aktualizace nemá hostitele.');
    }
    final allowed = kUpdateAllowedHosts.contains(host) ||
        host.endsWith('.githubusercontent.com');
    if (!allowed) {
      throw UpdateSecurityException(
        'Hostitel stahování není na allowlistu: $host',
      );
    }
  }

  /// Override repo musí mít stejného ownera jako build-time default.
  static bool isAllowedRepoOverride(String candidate, String bakedIn) {
    final c = candidate.trim();
    final b = bakedIn.trim();
    if (c.isEmpty || b.isEmpty) return false;
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(c)) return false;
    if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(b)) return false;
    final cOwner = c.split('/').first.toLowerCase();
    final bOwner = b.split('/').first.toLowerCase();
    return cOwner == bOwner;
  }

  static String releaseDownloadUrl(String repo, String tag, String fileName) {
    final t = tag.startsWith('v') || tag.startsWith('V') ? tag : 'v$tag';
    return 'https://github.com/$repo/releases/download/$t/$fileName';
  }

  static String releasesLatestHtml(String repo) =>
      'https://github.com/$repo/releases/latest';

  static String releasesApiLatest(String repo) =>
      'https://api.github.com/repos/$repo/releases/latest';

  /// Tag z URL typu …/releases/tag/v1.0.3
  static String tagFromReleasesUrl(Uri url) {
    final m = RegExp(r'/releases/tag/([^/]+)/?$').firstMatch(url.path);
    if (m == null) {
      throw UpdateSecurityException('Nepodařilo se zjistit tag z ${url.toString()}');
    }
    return Uri.decodeComponent(m.group(1)!);
  }

  static int? rateLimitRemaining(HttpHeaders headers) {
    final raw = headers.value('x-ratelimit-remaining');
    if (raw == null || raw.isEmpty) return null;
    return int.tryParse(raw);
  }

  static DateTime? rateLimitReset(HttpHeaders headers) {
    final raw = headers.value('x-ratelimit-reset');
    if (raw == null || raw.isEmpty) return null;
    final sec = int.tryParse(raw);
    if (sec == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true);
  }

  /// 429, nebo 403 s remaining 0 / tělem „rate limit“.
  static bool isRateLimitResponse({
    required int statusCode,
    required HttpHeaders headers,
    String bodyText = '',
  }) {
    if (statusCode == 429) return true;
    if (statusCode != 403) return false;
    if (rateLimitRemaining(headers) == 0) return true;
    final text = bodyText.toLowerCase();
    return text.contains('rate limit') ||
        text.contains('api rate limit exceeded');
  }

  static String formatRateLimitMessage({
    required int statusCode,
    required HttpHeaders headers,
  }) {
    final reset = rateLimitReset(headers);
    var when = '';
    if (reset != null) {
      // Europe/Prague ≈ UTC+1 (CET) / UTC+2 (CEST); zimní +1 stačí pro hlášku.
      final prague = reset.toUtc().add(const Duration(hours: 1));
      final stamp =
          '${prague.day}.${prague.month}.${prague.year} '
          '${prague.hour.toString().padLeft(2, '0')}:'
          '${prague.minute.toString().padLeft(2, '0')}';
      when = ' Limit se obnoví kolem $stamp (Europe/Prague).';
    }
    return 'GitHub API rate limit (HTTP $statusCode, anonymně max 60/h na IP).'
        '$when Zkouším fallback přes releases/latest.';
  }

  /// Formát `hash  filename` / `hash *filename` → mapa jméno→digest.
  static Map<String, String> parseSha256Sums(String text) {
    final result = <String, String>{};
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final hash = parts[0].toLowerCase();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) continue;
      var name = parts[1];
      if (name.startsWith('*') || name.startsWith('?')) {
        name = name.substring(1);
      }
      name = name.split(RegExp(r'[/\\]')).last;
      if (name.isEmpty) continue;
      result[name] = hash;
      result[name.toLowerCase()] = hash;
    }
    return result;
  }

  /// Parsuje výstup `sha256sum` / `shasum` / holý hex.
  static String? parseSha256Digest(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final hex = RegExp(r'\b([a-fA-F0-9]{64})\b').firstMatch(text)?.group(1);
    return hex?.toLowerCase();
  }

  static String sha256Hex(List<int> bytes) =>
      sha256.convert(bytes).toString();

  static Future<String> sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  /// Ověří, že cesta ZIP záznamu nesmí uniknout z [destDir].
  static void assertSafeArchiveEntry(String entryName, String destDir) {
    final name = entryName.replaceAll('\\', '/');
    if (name.isEmpty) {
      throw const UpdateSecurityException('ZIP obsahuje prázdný název souboru.');
    }
    if (name.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(name)) {
      throw UpdateSecurityException('ZIP obsahuje absolutní cestu: $entryName');
    }
    final parts = name.split('/');
    if (parts.any((part) => part == '..')) {
      throw UpdateSecurityException('ZIP slip (\'..\'): $entryName');
    }
    final destRoot = p.normalize(Directory(destDir).absolute.path);
    final resolved = p.normalize(p.join(destRoot, name));
    if (resolved != destRoot &&
        !resolved.startsWith('$destRoot${Platform.pathSeparator}')) {
      throw UpdateSecurityException('ZIP slip mimo cíl: $entryName');
    }
  }

  /// Symlink target musí zůstat uvnitř [destDir] (relative OK, absolute/`..` ne).
  static void assertSafeSymlinkTarget({
    required String linkPath,
    required String target,
    required String destDir,
  }) {
    if (target.isEmpty) {
      throw const UpdateSecurityException('ZIP obsahuje prázdný symlink.');
    }
    if (p.isAbsolute(target) ||
        target.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(target)) {
      throw UpdateSecurityException(
        'Symlink s absolutním cílem zakázán: $linkPath → $target',
      );
    }
    final destRoot = p.normalize(Directory(destDir).absolute.path);
    final absoluteTarget =
        p.normalize(p.join(p.dirname(linkPath), target));
    if (absoluteTarget != destRoot &&
        !absoluteTarget.startsWith('$destRoot${Platform.pathSeparator}')) {
      throw UpdateSecurityException(
        'Symlink mimo cíl: $linkPath → $target',
      );
    }
  }

  /// Po rozbalení: cesty pod [destDir]; symlinky uvnitř dest povoleny.
  static void assertExtractedTreeSafe(Directory destDir) {
    final destRoot = p.normalize(destDir.absolute.path);
    final entities = destDir.listSync(recursive: true, followLinks: false);
    for (final entity in entities) {
      final path = p.normalize(entity.absolute.path);
      if (path != destRoot &&
          !path.startsWith('$destRoot${Platform.pathSeparator}')) {
        throw UpdateSecurityException('Extrakt mimo cíl: $path');
      }
      if (entity is Link) {
        final target = entity.targetSync();
        assertSafeSymlinkTarget(
          linkPath: path,
          target: target,
          destDir: destRoot,
        );
      }
    }
  }

  /// Ověří SHA-256 souboru proti očekávanému hex digestu.
  static Future<void> assertFileSha256(File file, String expectedHex) async {
    final expected = expectedHex.trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) {
      throw const UpdateSecurityException('Neplatný formát SHA-256 checksumu.');
    }
    final actual = await sha256File(file);
    if (actual != expected) {
      throw UpdateSecurityException(
        'SHA-256 aktualizačního ZIP nesouhlasí — instalace zrušena.\n'
        'Očekáváno: $expected\nSpočteno: $actual',
      );
    }
  }

  static bool isSafeAssetName(String name) {
    if (name.isEmpty) return false;
    if (name.contains('..')) return false;
    if (RegExp(r'[\\/\0\r\n]').hasMatch(name)) return false;
    final lower = name.toLowerCase();
    return lower.endsWith('.zip') || lower.endsWith('.dmg');
  }

  /// Bezpečné zapsání bajtů (pro unit testy checksumu).
  static Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));
}

class UpdateSecurityException implements Exception {
  const UpdateSecurityException(this.message);
  final String message;

  @override
  String toString() => message;
}

class RateLimitException extends UpdateSecurityException {
  const RateLimitException(super.message);
}
