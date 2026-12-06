import 'package:bcrypt/bcrypt.dart';

/// Salted bcrypt password hasher and verifier for Staff Member credentials.
class PasswordHasher {
  const PasswordHasher({this.cost = 10});

  final int cost;

  String hash(String plaintext) {
    final salt = BCrypt.gensalt(logRounds: cost);
    return BCrypt.hashpw(plaintext, salt);
  }

  bool verify(String plaintext, String hashed) {
    if (plaintext.isEmpty || hashed.length != 60 || !hashed.startsWith(r'$2')) {
      return false;
    }
    try {
      return BCrypt.checkpw(plaintext, hashed);
    } on FormatException {
      return false;
    }
  }
}
