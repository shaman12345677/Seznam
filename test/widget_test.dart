import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/vault/vault_crypto.dart';

void main() {
  test('vault encrypt/decrypt roundtrip', () async {
    const password = 'test-password-123';
    final plain = Uint8List.fromList(List.generate(200, (i) => i % 256));
    final encrypted = await VaultCrypto.encrypt(plain, password);
    final decrypted = await VaultCrypto.decrypt(encrypted, password);
    expect(decrypted, plain);
  });

  test('wrong password fails', () async {
    final plain = Uint8List.fromList([1, 2, 3, 4, 5]);
    final encrypted = await VaultCrypto.encrypt(plain, 'correct-horse');
    await expectLater(
      VaultCrypto.decrypt(encrypted, 'wrong'),
      throwsA(isA<VaultException>()),
    );
  });
}
