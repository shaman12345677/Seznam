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
      UpdateSecurity.assertSafeArchiveEntry(
        'Seznam.app/Contents/MacOS/Seznam',
        '/tmp/out',
      );
    });

    test('allows relative symlink inside dest, blocks escape', () async {
      final root = await Directory.systemTemp.createTemp('seznam_zip_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      UpdateSecurity.assertSafeSymlinkTarget(
        linkPath: '${root.path}/Frameworks/Current',
        target: 'A',
        destDir: root.path,
      );
      expect(
        () => UpdateSecurity.assertSafeSymlinkTarget(
          linkPath: '${root.path}/escape',
          target: '../../tmp',
          destDir: root.path,
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
      expect(
        () => UpdateSecurity.assertSafeSymlinkTarget(
          linkPath: '${root.path}/abs',
          target: '/etc/passwd',
          destDir: root.path,
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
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

  group('checksum + repo + tag', () {
    test('parses SHA256SUMS map', () {
      const text = '''
# comment
0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  Seznam-1.0.4-macos.zip
abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789 *Seznam-1.0.4-win-x64.zip
''';
      final map = UpdateSecurity.parseSha256Sums(text);
      expect(
        map['Seznam-1.0.4-macos.zip'],
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
      expect(
        map['Seznam-1.0.4-win-x64.zip'],
        'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
      );
    });

    test('tagFromReleasesUrl', () {
      expect(
        UpdateSecurity.tagFromReleasesUrl(
          Uri.parse('https://github.com/o/r/releases/tag/v1.0.4'),
        ),
        'v1.0.4',
      );
    });

    test('releaseDownloadUrl', () {
      expect(
        UpdateSecurity.releaseDownloadUrl('o/r', '1.0.4', 'SHA256SUMS'),
        'https://github.com/o/r/releases/download/v1.0.4/SHA256SUMS',
      );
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
