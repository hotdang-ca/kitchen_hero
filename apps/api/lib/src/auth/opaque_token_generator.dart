import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Cryptographically secure opaque token and UUID generator + SHA-256 hasher.
class OpaqueTokenGenerator {
  OpaqueTokenGenerator({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  String generateToken({int byteLength = 32}) {
    final bytes = List<int>.generate(byteLength, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  String hashToken(String token) {
    return sha256.convert(utf8.encode(token)).toString();
  }

  String generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    String hex(int start, int end) {
      final buffer = StringBuffer();
      for (var i = start; i < end; i++) {
        buffer.write(bytes[i].toRadixString(16).padLeft(2, '0'));
      }
      return buffer.toString();
    }

    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-'
        '${hex(10, 16)}';
  }
}
