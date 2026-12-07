import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:meta/meta.dart';

/// Unified authenticated request principal attached to Dart Frog request
/// context by RBAC middleware.
@immutable
sealed class RequestPrincipal {
  const RequestPrincipal();

  AuthSessionType get sessionType;

  StaffMemberProfile? get actingStaffMember;
}

@immutable
final class IndividualPrincipal extends RequestPrincipal {
  const IndividualPrincipal({required this.staffMember});

  final StaffMemberProfile staffMember;

  @override
  AuthSessionType get sessionType => AuthSessionType.individual;

  @override
  StaffMemberProfile get actingStaffMember => staffMember;
}

@immutable
final class StationPrincipal extends RequestPrincipal {
  const StationPrincipal({
    required this.stationId,
    this.station,
    this.actingStaffMember,
  });

  final String stationId;
  final StationSummary? station;

  @override
  final StaffMemberProfile? actingStaffMember;

  @override
  AuthSessionType get sessionType => AuthSessionType.station;
}

/// Verified audit attribution attached to request context by
/// `requireActingStaff`. Always provides [actingStaffMemberId] and carries
/// [stationId] when the request originated from a paired shared Station tablet.
@immutable
class ActingStaffAttribution {
  const ActingStaffAttribution({
    required this.sessionType,
    required this.actingStaffMember,
    this.stationId,
  });

  final AuthSessionType sessionType;
  final String? stationId;
  final StaffMemberProfile actingStaffMember;

  String get actingStaffMemberId => actingStaffMember.id;
}
