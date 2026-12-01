import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Encrypted vault file format:
/// magic(8) | version(1) | salt(16) | nonce(12) | ciphertext+mac
class VaultCrypto {
  static const magic = [0x53, 0x45, 0x5A, 0x4E, 0x41, 0x4D, 0x56, 0x31]; // SEZNAMV1
  static const version = 1;
  static const saltLength = 16;
  static const nonceLength = 12;

  static final _aes = AesGcm.with256bits();
  static final _argon2 = Argon2id(
    parallelism: 2,
    memory: 65536, // 64 MB
    iterations: 3,
    hashLength: 32,
  );

  static Future<SecretKey> deriveKey(String password, List<int> salt) {
    return _argon2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }

  static Future<Uint8List> encrypt(Uint8List plaintext, String password) async {
    final salt = _randomBytes(saltLength);
    final key = await deriveKey(password, salt);
    final secretBox = await _aes.encrypt(
      plaintext,
      secretKey: key,
    );

    final out = BytesBuilder(copy: false);
    out.add(magic);
    out.addByte(version);
    out.add(salt);
    out.add(secretBox.nonce);
    out.add(secretBox.cipherText);
    out.add(secretBox.mac.bytes);
    return out.toBytes();
  }

  static Future<Uint8List> decrypt(Uint8List fileBytes, String password) async {
    if (fileBytes.length < 8 + 1 + saltLength + nonceLength + 16) {
      throw const VaultException('Soubor vaultu je poškozený nebo příliš krátký.');
    }
    for (var i = 0; i < magic.length; i++) {
      if (fileBytes[i] != magic[i]) {
        throw const VaultException('Neplatný formát vault souboru.');
      }
    }
    final fileVersion = fileBytes[8];
    if (fileVersion != version) {
      throw VaultException('Nepodporovaná verze vaultu: $fileVersion');
    }

    var offset = 9;
    final salt = fileBytes.sublist(offset, offset + saltLength);
    offset += saltLength;
    final nonce = fileBytes.sublist(offset, offset + nonceLength);
    offset += nonceLength;
    final rest = fileBytes.sublist(offset);
    if (rest.length < 16) {
      throw const VaultException('Soubor vaultu je poškozený.');
    }
    final macBytes = rest.sublist(rest.length - 16);
    final cipherText = rest.sublist(0, rest.length - 16);

    final key = await deriveKey(password, salt);
    try {
      final clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: key,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const VaultException('Špatné heslo nebo poškozený vault.');
    }
  }

  static Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }
}

class VaultException implements Exception {
  const VaultException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Vault file on disk changed since we last loaded/saved (e.g. OneDrive sync).
class VaultConflictException extends VaultException {
  const VaultConflictException([
    super.message =
        'Vault soubor na disku se změnil (např. OneDrive). '
        'Lokální změny ještě nebyly uloženy.',
  ]);
}
