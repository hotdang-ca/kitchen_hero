import 'package:meta/meta.dart';

/// REST paths for individual authentication endpoints.
const String authLoginPath = '/api/v1/auth/login';
const String authRefreshPath = '/api/v1/auth/refresh';
const String authLogoutPath = '/api/v1/auth/logout';
const String authMePath = '/api/v1/auth/me';

/// Canonical operational Roles assigned to Staff Members.
enum StaffRole {
  admin(wireValue: 'admin', displayName: 'Admin'),
  manager(wireValue: 'manager', displayName: 'Manager'),
  cook(wireValue: 'cook', displayName: 'Cook'),
  packager(wireValue: 'packager', displayName: 'Packager'),
  driver(wireValue: 'driver', displayName: 'Driver');

  const StaffRole({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static StaffRole? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final role in StaffRole.values) {
      if (role.wireValue == normalized) {
        return role;
      }
    }
    return null;
  }

  static StaffRole fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown StaffRole wire value: $value');
    }
    return parsed;
  }
}

/// Top-level operational shell sections gated by Staff Member Roles.
enum OperationalSection {
  kitchen(wireValue: 'kitchen', label: 'Kitchen'),
  packaging(wireValue: 'packaging', label: 'Packaging'),
  driver(wireValue: 'driver', label: 'Driver'),
  managerAdmin(wireValue: 'manager_admin', label: 'Manager/Admin');

  const OperationalSection({
    required this.wireValue,
    required this.label,
  });

  final String wireValue;
  final String label;
}

/// Maps a Staff Member's assigned Roles to their accessible operational shell
/// sections in canonical display order without duplicates.
List<OperationalSection> accessibleSectionsForRoles(
  Iterable<StaffRole> roles,
) {
  final roleSet = roles.toSet();
  return <OperationalSection>[
    if (roleSet.contains(StaffRole.cook)) OperationalSection.kitchen,
    if (roleSet.contains(StaffRole.packager)) OperationalSection.packaging,
    if (roleSet.contains(StaffRole.driver)) OperationalSection.driver,
    if (roleSet.contains(StaffRole.manager) ||
        roleSet.contains(StaffRole.admin))
      OperationalSection.managerAdmin,
  ];
}

/// Session authentication mode attached to an authenticated principal.
enum AuthSessionType {
  individual(wireValue: 'individual'),
  station(wireValue: 'station');

  const AuthSessionType({required this.wireValue});

  final String wireValue;

  static AuthSessionType fromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in AuthSessionType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    throw FormatException('Unknown AuthSessionType wire value: $value');
  }
}

@immutable
class StaffMemberProfile {
  const StaffMemberProfile({
    required this.id,
    required this.displayName,
    required this.roles,
    required this.isActive,
    this.email,
  });

  factory StaffMemberProfile.fromJson(Map<String, Object?> json) {
    final rawRoles = json['roles']! as List<Object?>;
    return StaffMemberProfile(
      id: json['id']! as String,
      displayName: json['displayName']! as String,
      email: json['email'] as String?,
      roles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      isActive: json['isActive']! as bool,
    );
  }

  final String id;
  final String displayName;
  final String? email;
  final List<StaffRole> roles;
  final bool isActive;

  bool hasRole(StaffRole role) => roles.contains(role);

  bool hasAnyRole(Iterable<StaffRole> requiredRoles) =>
      requiredRoles.any(roles.contains);

  List<OperationalSection> get accessibleSections =>
      accessibleSectionsForRoles(roles);

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'displayName': displayName,
      if (email != null) 'email': email,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
      'isActive': isActive,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StaffMemberProfile &&
        other.id == id &&
        other.displayName == displayName &&
        other.email == email &&
        other.isActive == isActive &&
        _listEquals(other.roles, roles);
  }

  @override
  int get hashCode =>
      Object.hash(id, displayName, email, isActive, Object.hashAll(roles));
}

@immutable
class IndividualLoginRequest {
  const IndividualLoginRequest({
    required this.email,
    required this.password,
    this.deviceLabel,
  });

  factory IndividualLoginRequest.fromJson(Map<String, Object?> json) {
    return IndividualLoginRequest(
      email: json['email']! as String,
      password: json['password']! as String,
      deviceLabel: json['deviceLabel'] as String?,
    );
  }

  final String email;
  final String password;
  final String? deviceLabel;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'email': email,
      'password': password,
      if (deviceLabel != null) 'deviceLabel': deviceLabel,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is IndividualLoginRequest &&
        other.email == email &&
        other.password == password &&
        other.deviceLabel == deviceLabel;
  }

  @override
  int get hashCode => Object.hash(email, password, deviceLabel);
}

@immutable
class RefreshSessionRequest {
  const RefreshSessionRequest({
    required this.refreshToken,
    this.deviceLabel,
  });

  factory RefreshSessionRequest.fromJson(Map<String, Object?> json) {
    return RefreshSessionRequest(
      refreshToken: json['refreshToken']! as String,
      deviceLabel: json['deviceLabel'] as String?,
    );
  }

  final String refreshToken;
  final String? deviceLabel;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'refreshToken': refreshToken,
      if (deviceLabel != null) 'deviceLabel': deviceLabel,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RefreshSessionRequest &&
        other.refreshToken == refreshToken &&
        other.deviceLabel == deviceLabel;
  }

  @override
  int get hashCode => Object.hash(refreshToken, deviceLabel);
}

@immutable
class LogoutRequest {
  const LogoutRequest({required this.refreshToken});

  factory LogoutRequest.fromJson(Map<String, Object?> json) {
    return LogoutRequest(
      refreshToken: json['refreshToken']! as String,
    );
  }

  final String refreshToken;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'refreshToken': refreshToken,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LogoutRequest && other.refreshToken == refreshToken;
  }

  @override
  int get hashCode => refreshToken.hashCode;
}

@immutable
class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.accessTokenExpiresAtUtc,
    required this.refreshToken,
    required this.refreshTokenExpiresAtUtc,
    required this.staffMember,
  });

  factory AuthSession.fromJson(Map<String, Object?> json) {
    return AuthSession(
      accessToken: json['accessToken']! as String,
      accessTokenExpiresAtUtc:
          DateTime.parse(json['accessTokenExpiresAtUtc']! as String).toUtc(),
      refreshToken: json['refreshToken']! as String,
      refreshTokenExpiresAtUtc:
          DateTime.parse(json['refreshTokenExpiresAtUtc']! as String).toUtc(),
      staffMember: StaffMemberProfile.fromJson(
        Map<String, Object?>.from(
          json['staffMember']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String accessToken;
  final DateTime accessTokenExpiresAtUtc;
  final String refreshToken;
  final DateTime refreshTokenExpiresAtUtc;
  final StaffMemberProfile staffMember;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'accessToken': accessToken,
      'accessTokenExpiresAtUtc':
          accessTokenExpiresAtUtc.toUtc().toIso8601String(),
      'refreshToken': refreshToken,
      'refreshTokenExpiresAtUtc':
          refreshTokenExpiresAtUtc.toUtc().toIso8601String(),
      'staffMember': staffMember.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthSession &&
        other.accessToken == accessToken &&
        other.accessTokenExpiresAtUtc.toUtc() ==
            accessTokenExpiresAtUtc.toUtc() &&
        other.refreshToken == refreshToken &&
        other.refreshTokenExpiresAtUtc.toUtc() ==
            refreshTokenExpiresAtUtc.toUtc() &&
        other.staffMember == staffMember;
  }

  @override
  int get hashCode => Object.hash(
        accessToken,
        accessTokenExpiresAtUtc.toUtc(),
        refreshToken,
        refreshTokenExpiresAtUtc.toUtc(),
        staffMember,
      );
}

@immutable
class AuthenticatedIdentity {
  const AuthenticatedIdentity({
    required this.sessionType,
    required this.staffMember,
  });

  factory AuthenticatedIdentity.fromJson(Map<String, Object?> json) {
    return AuthenticatedIdentity(
      sessionType: AuthSessionType.fromWireValue(
        json['sessionType']! as String,
      ),
      staffMember: StaffMemberProfile.fromJson(
        Map<String, Object?>.from(
          json['staffMember']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final AuthSessionType sessionType;
  final StaffMemberProfile staffMember;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'sessionType': sessionType.wireValue,
      'staffMember': staffMember.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthenticatedIdentity &&
        other.sessionType == sessionType &&
        other.staffMember == staffMember;
  }

  @override
  int get hashCode => Object.hash(sessionType, staffMember);
}

@immutable
class AdminBootstrapStatus {
  const AdminBootstrapStatus({
    required this.canonicalRoles,
    required this.bistroName,
    required this.bistroTimezone,
  });

  factory AdminBootstrapStatus.fromJson(Map<String, Object?> json) {
    final rawRoles = json['canonicalRoles']! as List<Object?>;
    return AdminBootstrapStatus(
      canonicalRoles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      bistroName: json['bistroName']! as String,
      bistroTimezone: json['bistroTimezone']! as String,
    );
  }

  final List<StaffRole> canonicalRoles;
  final String bistroName;
  final String bistroTimezone;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'canonicalRoles':
          canonicalRoles.map((role) => role.wireValue).toList(growable: false),
      'bistroName': bistroName,
      'bistroTimezone': bistroTimezone,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AdminBootstrapStatus &&
        _listEquals(other.canonicalRoles, canonicalRoles) &&
        other.bistroName == bistroName &&
        other.bistroTimezone == bistroTimezone;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(canonicalRoles),
        bistroName,
        bistroTimezone,
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
