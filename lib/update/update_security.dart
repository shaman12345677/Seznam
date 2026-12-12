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

  /// Po rozbalení: žádné symlinky ven, všechny cesty pod [destDir].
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
        final absoluteTarget = p.isAbsolute(target)
            ? p.normalize(target)
            : p.normalize(p.join(p.dirname(path), target));
        if (absoluteTarget != destRoot &&
            !absoluteTarget.startsWith('$destRoot${Platform.pathSeparator}')) {
          throw UpdateSecurityException(
            'Symlink mimo cíl: ${entity.path} → $target',
          );
        }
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
      throw const UpdateSecurityException(
        'SHA-256 aktualizačního ZIP nesouhlasí — instalace zrušena.',
      );
    }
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
