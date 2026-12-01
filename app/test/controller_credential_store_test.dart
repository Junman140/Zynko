import 'package:camera_app/controller_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('memory credential store persists and clears the Hub token', () async {
    final store = MemoryControllerCredentialStore();

    await store.writeHubToken('A' * 64, 'paired-controller-token');
    expect(await store.readHubToken('a' * 64), 'paired-controller-token');
    expect(await store.readHubToken('b' * 64), isNull);

    await store.deleteHubToken('a' * 64);
    expect(await store.readHubToken('a' * 64), isNull);
  });
}
