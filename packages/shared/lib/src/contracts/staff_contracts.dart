import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for Staff Admin collection endpoints.
const String adminStaffPath = '/api/v1/admin/staff';

/// REST path for fetching or updating a single Staff Member.
String adminStaffMemberPath(String staffMemberId) =>
    '$adminStaffPath/${Uri.encodeComponent(staffMemberId)}';

/// REST path for resetting a Staff Member's Station PIN.
String adminStaffMemberResetPinPath(String staffMemberId) =>
    '${adminStaffMemberPath(staffMemberId)}/reset_pin';

/// REST path for resetting a Staff Member's password.
String adminStaffMemberResetPasswordPath(String staffMemberId) =>
    '${adminStaffMemberPath(staffMemberId)}/reset_password';

/// REST path for deactivating a Staff Member.
String adminStaffMemberDeactivatePath(String staffMemberId) =>
    '${adminStaffMemberPath(staffMemberId)}/deactivate';

/// REST path for reactivating a previously deactivated Staff Member.
String adminStaffMemberReactivatePath(String staffMemberId) =>
    '${adminStaffMemberPath(staffMemberId)}/reactivate';

/// Minimum length enforced for individually authenticated Staff Member
/// passwords created or reset by an Admin.
const int minStaffPasswordLength = 8;

/// Roles that require an individual email address and password credential.
const Set<StaffRole> emailPasswordRequiredRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
  StaffRole.driver,
};

/// Returns true iff any role in [roles] requires email + password login
/// (`Admin`, `Manager`, or `Driver`).
bool rolesRequireEmailPassword(Iterable<StaffRole> roles) {
  return roles.any(emailPasswordRequiredRoles.contains);
}

final RegExp _staffEmailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Returns true iff [email] (after trimming) is a syntactically valid email
/// address suitable for Staff Member login.
bool isValidStaffEmail(String email) {
  final trimmed = email.trim();
  return trimmed.isNotEmpty && _staffEmailPattern.hasMatch(trimmed);
}

/// Administrative view of a Staff Member returned by Staff Admin endpoints.
/// Never exposes password or PIN hashes — only boolean credential flags.
@immutable
class StaffMemberSummary {
  const StaffMemberSummary({
    required this.id,
    required this.displayName,
    required this.roles,
    required this.isActive,
    required this.hasPassword,
    required this.hasPin,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.email,
  });

  factory StaffMemberSummary.fromJson(Map<String, Object?> json) {
    final rawRoles = json['roles']! as List<Object?>;
    return StaffMemberSummary(
      id: json['id']! as String,
      displayName: json['displayName']! as String,
      email: json['email'] as String?,
      roles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      isActive: json['isActive']! as bool,
      hasPassword: json['hasPassword']! as bool,
      hasPin: json['hasPin']! as bool,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String displayName;
  final String? email;
  final List<StaffRole> roles;
  final bool isActive;
  final bool hasPassword;
  final bool hasPin;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  bool hasRole(StaffRole role) => roles.contains(role);

  bool hasAnyRole(Iterable<StaffRole> requiredRoles) =>
      requiredRoles.any(roles.contains);

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'displayName': displayName,
      if (email != null) 'email': email,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
      'isActive': isActive,
      'hasPassword': hasPassword,
      'hasPin': hasPin,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StaffMemberSummary &&
        other.id == id &&
        other.displayName == displayName &&
        other.email == email &&
        other.isActive == isActive &&
        other.hasPassword == hasPassword &&
        other.hasPin == hasPin &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc() &&
        _listEquals(other.roles, roles);
  }

  @override
  int get hashCode => Object.hash(
        id,
        displayName,
        email,
        isActive,
        hasPassword,
        hasPin,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
        Object.hashAll(roles),
      );
}

@immutable
class StaffMemberListResponse {
  const StaffMemberListResponse({required this.staffMembers});

  factory StaffMemberListResponse.fromJson(Map<String, Object?> json) {
    final rawMembers = json['staffMembers']! as List<Object?>;
    return StaffMemberListResponse(
      staffMembers: rawMembers
          .map(
            (item) => StaffMemberSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<StaffMemberSummary> staffMembers;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'staffMembers':
          staffMembers.map((member) => member.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StaffMemberListResponse &&
        _listEquals(other.staffMembers, staffMembers);
  }

  @override
  int get hashCode => Object.hashAll(staffMembers);
}

@immutable
class CreateStaffMemberRequest {
  const CreateStaffMemberRequest({
    required this.displayName,
    required this.roles,
    this.email,
    this.password,
    this.pin,
  });

  factory CreateStaffMemberRequest.fromJson(Map<String, Object?> json) {
    final rawRoles = json['roles']! as List<Object?>;
    return CreateStaffMemberRequest(
      displayName: json['displayName']! as String,
      email: json['email'] as String?,
      password: json['password'] as String?,
      pin: json['pin'] as String?,
      roles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
    );
  }

  final String displayName;
  final String? email;
  final String? password;
  final String? pin;
  final List<StaffRole> roles;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'displayName': displayName,
      if (email != null) 'email': email,
      if (password != null) 'password': password,
      if (pin != null) 'pin': pin,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateStaffMemberRequest &&
        other.displayName == displayName &&
        other.email == email &&
        other.password == password &&
        other.pin == pin &&
        _listEquals(other.roles, roles);
  }

  @override
  int get hashCode => Object.hash(
        displayName,
        email,
        password,
        pin,
        Object.hashAll(roles),
      );
}

@immutable
class UpdateStaffMemberRequest {
  const UpdateStaffMemberRequest({
    required this.displayName,
    required this.roles,
    this.email,
  });

  factory UpdateStaffMemberRequest.fromJson(Map<String, Object?> json) {
    final rawRoles = json['roles']! as List<Object?>;
    return UpdateStaffMemberRequest(
      displayName: json['displayName']! as String,
      email: json['email'] as String?,
      roles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
    );
  }

  final String displayName;
  final String? email;
  final List<StaffRole> roles;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'displayName': displayName,
      if (email != null) 'email': email,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateStaffMemberRequest &&
        other.displayName == displayName &&
        other.email == email &&
        _listEquals(other.roles, roles);
  }

  @override
  int get hashCode => Object.hash(displayName, email, Object.hashAll(roles));
}

@immutable
class ResetStaffPinRequest {
  const ResetStaffPinRequest({required this.pin});

  factory ResetStaffPinRequest.fromJson(Map<String, Object?> json) {
    return ResetStaffPinRequest(
      pin: json['pin']! as String,
    );
  }

  final String pin;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'pin': pin,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ResetStaffPinRequest && other.pin == pin;
  }

  @override
  int get hashCode => pin.hashCode;
}

@immutable
class ResetStaffPasswordRequest {
  const ResetStaffPasswordRequest({required this.password});

  factory ResetStaffPasswordRequest.fromJson(Map<String, Object?> json) {
    return ResetStaffPasswordRequest(
      password: json['password']! as String,
    );
  }

  final String password;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'password': password,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ResetStaffPasswordRequest && other.password == password;
  }

  @override
  int get hashCode => password.hashCode;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
