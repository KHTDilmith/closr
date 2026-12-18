import 'package:flutter_test/flutter_test.dart';

import 'package:app_windows/update/update_service.dart';

/// Regression test for audit finding F-05: only the ROOT `signature` key may be excluded from the
/// signed payload. Nested fields with that name must stay part of what is signed.
void main() {
  group('FeedSignatureVerifier canonicalization', () {
    test('root signature is excluded, nested signature fields are signed', () {
      final canonical = FeedSignatureVerifier.getCanonicalJsonString({
        'version': '1.0.0',
        'signature': 'ROOT',
        'artifacts': {
          'installer': {'url': 'https://example.com/a.exe', 'signature': 'NESTED'},
        },
      });
      expect(canonical.contains('ROOT'), isFalse);
      expect(canonical.contains('NESTED'), isTrue);
    });

    test('key order does not affect the canonical form', () {
      final a = FeedSignatureVerifier.getCanonicalJsonString({'b': 1, 'a': 2});
      final b = FeedSignatureVerifier.getCanonicalJsonString({'a': 2, 'b': 1});
      expect(a, b);
    });
  });
}
