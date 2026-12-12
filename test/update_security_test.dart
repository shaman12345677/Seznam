import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/update/update_security.dart';

void main() {
  group('UpdateSecurity.assertAllowedDownloadUri', () {
    test('allows github download hosts over https', () {
      UpdateSecurity.assertAllowedDownloadUri(
        Uri.parse(
          'https://objects.githubusercontent.com/github-production-release-asset/1/x',
        ),
      );
      UpdateSecurity.assertAllowedDownloadUri(
        Uri.parse('https://github.com/owner/repo/releases/download/v1/a.zip'),
      );
    });

    test('rejects http and unknown hosts', () {
      expect(
        () => UpdateSecurity.assertAllowedDownloadUri(
          Uri.parse('http://github.com/a/b'),
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
      expect(
        () => UpdateSecurity.assertAllowedDownloadUri(
          Uri.parse('https://evil.example/malware.zip'),
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
    });
  });

  group('UpdateSecurity.zip paths', () {
    test('rejects zip slip and absolute paths', () {
      expect(
        () => UpdateSecurity.assertSafeArchiveEntry('../evil', '/tmp/out'),
        throwsA(isA<UpdateSecurityException>()),
      );
      expect(
        () => UpdateSecurity.assertSafeArchiveEntry('/etc/passwd', '/tmp/out'),
        throwsA(isA<UpdateSecurityException>()),
      );
      UpdateSecurity.assertSafeArchiveEntry('Seznam.app/Contents/MacOS/Seznam', '/tmp/out');
    });

    test('detects symlink escape after extract', () async {
      final root = await Directory.systemTemp.createTemp('seznam_zip_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final link = Link('${root.path}/escape');
      await link.create('/tmp');
      expect(
        () => UpdateSecurity.assertExtractedTreeSafe(root),
        throwsA(isA<UpdateSecurityException>()),
      );
    }, skip: Platform.isWindows ? 'symlinks' : false);
  });

  group('checksum + repo override', () {
    test('parses sha256 digests', () {
      expect(
        UpdateSecurity.parseSha256Digest(
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  file.zip',
        ),
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
      expect(UpdateSecurity.parseSha256Digest('nope'), isNull);
    });

    test('repo override must share owner', () {
      expect(
        UpdateSecurity.isAllowedRepoOverride(
          'shaman12345677/Seznam',
          'shaman12345677/Seznam',
        ),
        isTrue,
      );
      expect(
        UpdateSecurity.isAllowedRepoOverride(
          'shaman12345677/fork',
          'shaman12345677/Seznam',
        ),
        isTrue,
      );
      expect(
        UpdateSecurity.isAllowedRepoOverride(
          'evil/Seznam',
          'shaman12345677/Seznam',
        ),
        isFalse,
      );
    });

    test('sha256 file roundtrip', () async {
      final dir = await Directory.systemTemp.createTemp('seznam_hash_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final f = File('${dir.path}/a.bin');
      await f.writeAsBytes(UpdateSecurity.utf8Bytes('seznam'));
      final hex = await UpdateSecurity.sha256File(f);
      await UpdateSecurity.assertFileSha256(f, hex);
      await expectLater(
        UpdateSecurity.assertFileSha256(f, '0' * 64),
        throwsA(isA<UpdateSecurityException>()),
      );
    });
  });
}
