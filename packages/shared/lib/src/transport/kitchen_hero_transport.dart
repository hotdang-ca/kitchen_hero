import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/checklist_run_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/checklist_template_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/fleet_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/health_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/history_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/media_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/menu_catalog_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/operations_dashboard_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/realtime_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/staff_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/station_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/trip_contracts.dart';

/// HTTP header name carrying a client-generated UUID idempotency key for
/// queueable operational mutations (ADR-0004).
const String idempotencyKeyHeader = 'idempotency-key';

/// Sentinel passed to [MediaUploadProgressCallback] when total upload byte
/// length is unavailable (indeterminate progress fallback).
const double indeterminateUploadProgress = -1;

/// Optional callback invoked with normalized upload progress (`0.0` to `1.0`),
/// or [indeterminateUploadProgress] when total length is unavailable.
typedef MediaUploadProgressCallback = void Function(double fraction);

/// A single live bidirectional WebSocket connection carrying typed real-time
/// messages between the Flutter client and the Kitchen Hero API.
abstract interface class KitchenHeroRealtimeSocket {
  /// Stream of server-to-client messages; completes when the connection closes.
  Stream<RealtimeServerMessage> get messages;

  /// Sends a client-to-server control frame (subscribe, unsubscribe, ping).
  void send(RealtimeClientMessage message);

  /// Closes the underlying WebSocket connection cleanly.
  Future<void> close();
}

/// Shared typed client transport boundary for Kitchen Hero API and real-time
/// operations. Implemented by the live HTTP/WebSocket transport in production
/// and by an in-memory transport fake in Seam 2 Flutter widget/flow tests.
abstract interface class KitchenHeroTransport {
  Future<LivenessStatus> checkLiveness();

  Future<ReadinessStatus> checkReadiness();

  Future<AuthSession> loginIndividual(IndividualLoginRequest request);

  Future<AuthSession> refreshSession(RefreshSessionRequest request);

  Future<void> logout(LogoutRequest request);

  Future<AuthenticatedIdentity> fetchCurrentIdentity({
    required String accessToken,
  });

  Future<List<StaffMemberSummary>> listStaffMembers({
    required String accessToken,
  });

  Future<StaffMemberSummary> createStaffMember({
    required String accessToken,
    required CreateStaffMemberRequest request,
  });

  Future<StaffMemberSummary> updateStaffMember({
    required String accessToken,
    required String staffMemberId,
    required UpdateStaffMemberRequest request,
  });

  Future<StaffMemberSummary> resetStaffPin({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPinRequest request,
  });

  Future<StaffMemberSummary> resetStaffPassword({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPasswordRequest request,
  });

  Future<StaffMemberSummary> deactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  });

  Future<StaffMemberSummary> reactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  });

  Future<List<StationSummary>> listStations({
    required String accessToken,
  });

  Future<StationSummary> createStation({
    required String accessToken,
    required CreateStationRequest request,
  });

  Future<StationSummary> updateStation({
    required String accessToken,
    required String stationId,
    required UpdateStationRequest request,
  });

  Future<StationPairingCode> generateStationPairingCode({
    required String accessToken,
    required String stationId,
  });

  Future<StationSummary> revokeStation({
    required String accessToken,
    required String stationId,
  });

  Future<StationSession> pairStation(PairStationRequest request);

  Future<StationSummary> fetchCurrentStation({
    required String deviceToken,
  });

  Future<List<StationStaffMember>> fetchStationRoster({
    required String deviceToken,
  });

  Future<StationActingSession> verifyStationPin({
    required String deviceToken,
    required VerifyStationPinRequest request,
  });

  /// Opens an authenticated real-time WebSocket connection using either an
  /// individual JWT access token or an active Station device token.
  Future<KitchenHeroRealtimeSocket> connectRealtime({
    required String token,
  });

  /// Uploads an image or PDF through the authorized media pipeline.
  ///
  /// When `request.contentType.isImage` is true, an optional client-side
  /// [compressImage] hook (or transport-level image compressor) runs before
  /// uploading. Non-image uploads (such as PDFs) bypass image compression.
  /// When provided, [onProgress] receives normalized progress (`0.0` to `1.0`).
  Future<MediaObjectSummary> uploadMedia({
    required String token,
    required MediaUploadRequest request,
    String? actingStaffToken,
    MediaImageCompressor? compressImage,
    MediaUploadProgressCallback? onProgress,
  });

  /// Fetches persisted metadata for an uploaded media object.
  Future<MediaObjectSummary> fetchMediaMetadata({
    required String token,
    required String mediaId,
  });

  /// Retrieves authorized binary bytes for an uploaded media object.
  Future<DownloadedMedia> downloadMedia({
    required String token,
    required String mediaId,
  });

  /// Lists Checklist Templates visible to the authenticated principal.
  /// Only Admin and Manager callers receive inactive templates when
  /// [includeInactive] is true.
  Future<List<ChecklistTemplate>> listChecklistTemplates({
    required String token,
    bool includeInactive = false,
  });

  /// Fetches a single Checklist Template by ID.
  Future<ChecklistTemplate> fetchChecklistTemplate({
    required String token,
    required String templateId,
  });

  /// Creates a new Checklist Template (individual Admin session required).
  Future<ChecklistTemplate> createChecklistTemplate({
    required String accessToken,
    required CreateChecklistTemplateRequest request,
  });

  /// Replaces a Checklist Template definition and increments its version in
  /// place (individual Admin session required).
  Future<ChecklistTemplate> updateChecklistTemplate({
    required String accessToken,
    required String templateId,
    required UpdateChecklistTemplateRequest request,
  });

  /// Deactivates (archives) a Checklist Template (individual Admin session
  /// required).
  Future<ChecklistTemplate> deactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  });

  /// Reactivates a previously deactivated Checklist Template (individual Admin
  /// session required).
  Future<ChecklistTemplate> reactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  });

  /// Lists Checklist Runs visible to the authenticated principal for [date]
  /// (defaults to Today in the bistro's local timezone when omitted).
  Future<ChecklistRunListResponse> listChecklistRuns({
    required String token,
    String? date,
  });

  /// Fetches full detail including snapshotted items for a single Checklist
  /// Run.
  Future<ChecklistRunDetail> fetchChecklistRun({
    required String token,
    required String runId,
  });

  /// Starts an ad-hoc Checklist Run from an active Checklist Template.
  /// Paired Station callers must pass [actingStaffToken]
  /// (`X-Acting-Staff-Token`).
  Future<ChecklistRunDetail> startAdHocChecklistRun({
    required String token,
    required StartAdHocChecklistRunRequest request,
    String? actingStaffToken,
  });

  /// Updates a single Checklist Run item's state, measurement reading, reason,
  /// or note. Paired Station callers must pass [actingStaffToken]
  /// (`X-Acting-Staff-Token`).
  Future<ChecklistRunDetail> updateChecklistRunItem({
    required String token,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Fetches the chronological append-only Item Audit Log for [runId],
  /// optionally filtered to a single [itemId].
  Future<List<ChecklistItemEvent>> fetchChecklistRunEvents({
    required String token,
    required String runId,
    String? itemId,
  });

  /// Lists attached photos (`1..N`, ordered by attachment time) for a single
  /// Checklist Run item.
  Future<List<ChecklistRunItemPhoto>> listChecklistRunItemPhotos({
    required String token,
    required String runId,
    required String itemId,
  });

  /// Attaches an uploaded image object to a Checklist Run item (`1..N`, capped
  /// at [maxChecklistRunItemPhotos]). Paired Station callers must pass
  /// [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<ChecklistRunDetail> attachChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required AttachChecklistRunItemPhotoRequest request,
    String? actingStaffToken,
  });

  /// Removes an attached photo from a Checklist Run item. Paired Station
  /// callers must pass [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<ChecklistRunDetail> removeChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required String photoId,
    String? actingStaffToken,
  });

  /// Lists catering Menu Items and their attached Pack Rules (individual
  /// Admin or Manager session required).
  Future<List<MenuItem>> listMenuItems({
    required String accessToken,
    bool includeInactive = false,
  });

  /// Fetches a single catering Menu Item by ID (individual Admin or Manager
  /// session required).
  Future<MenuItem> fetchMenuItem({
    required String accessToken,
    required String menuItemId,
  });

  /// Creates a new catering Menu Item with attached Pack Rules (individual
  /// Admin session required).
  Future<MenuItem> createMenuItem({
    required String accessToken,
    required CreateMenuItemRequest request,
  });

  /// Updates a catering Menu Item and replaces/reorders its Pack Rules
  /// transactionally (individual Admin session required).
  Future<MenuItem> updateMenuItem({
    required String accessToken,
    required String menuItemId,
    required UpdateMenuItemRequest request,
  });

  /// Deactivates (archives) a catering Menu Item (individual Admin session
  /// required).
  Future<MenuItem> deactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  });

  /// Reactivates an archived catering Menu Item (individual Admin session
  /// required).
  Future<MenuItem> reactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  });

  /// Lists Catering Orders visible to the authenticated principal.
  /// Managers and Admins may filter by [window], [date] (`YYYY-MM-DD`), and
  /// [status]; Kitchen/Packaging operational callers receive active orders.
  Future<CateringOrderListResponse> listCateringOrders({
    required String token,
    CateringOrderDateWindow? window,
    String? date,
    CateringOrderStatus? status,
  });

  /// Fetches a single Catering Order with its ordered Menu Item lines and
  /// generated Pack List.
  Future<CateringOrderDetail> fetchCateringOrder({
    required String token,
    required String orderId,
  });

  /// Creates a new Catering Order (`draft` or `scheduled`) and generates its
  /// initial Pack List when published as `scheduled` (individual Manager or
  /// Admin session required).
  Future<CateringOrderDetail> createCateringOrder({
    required String accessToken,
    required CreateCateringOrderRequest request,
  });

  /// Publishes a `draft` Catering Order to `scheduled`, generating and
  /// persisting its initial Pack List (individual Manager or Admin session
  /// required).
  Future<CateringOrderDetail> publishCateringOrder({
    required String accessToken,
    required String orderId,
  });

  /// Cancels an uncompleted Catering Order with a required reason (individual
  /// Manager or Admin session required).
  Future<CateringOrderDetail> cancelCateringOrder({
    required String accessToken,
    required String orderId,
    required CancelCateringOrderRequest request,
  });

  /// Updates an editable Catering Order (applying `PackListDiffer`
  /// transactionally when active; requires `confirmReopenPacked: true` to edit
  /// a `packed` order, individual Manager or Admin session required).
  Future<CateringOrderDetail> updateCateringOrder({
    required String accessToken,
    required String orderId,
    required UpdateCateringOrderRequest request,
  });

  /// Adds a one-off ad-hoc Pack Item to an active Catering Order's Pack List.
  /// Paired Station callers must pass [actingStaffToken]
  /// (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> addAdHocPackItem({
    required String token,
    required String orderId,
    required CreateAdHocPackItemRequest request,
    String? actingStaffToken,
  });

  /// Removes an unstarted (`pending`) ad-hoc Pack Item from an active Catering
  /// Order's Pack List. Paired Station callers must pass [actingStaffToken]
  /// (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> removeAdHocPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
  });

  /// Acknowledges a `removed` Pack Item on an active Catering Order's Pack
  /// List. Paired Station callers must pass [actingStaffToken]
  /// (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> acknowledgeRemovedPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Updates Kitchen Cold or Hot readiness (`mark_ready`, `undo_ready`, or
  /// `delay_eta`) on a `scheduled` or `in_prep` Catering Order. Paired Station
  /// callers must pass [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> updateKitchenReadiness({
    required String token,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Resolves a single Pack Item as `packed`, `shorted`, `substituted`, or
  /// `waived` (creating an open Variance for non-`packed` resolutions). Paired
  /// Station callers must pass [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> resolvePackItem({
    required String token,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Lists all Variances recorded on a Catering Order (individual Manager or
  /// Admin session required).
  Future<List<CateringVariance>> listOrderVariances({
    required String accessToken,
    required String orderId,
  });

  /// Acknowledges or resolves a Variance on a Catering Order (individual
  /// Manager or Admin session required).
  Future<CateringVariance> updateOrderVariance({
    required String accessToken,
    required String orderId,
    required String varianceId,
    required UpdateVarianceRequest request,
  });

  /// Marks a `scheduled` or `in_prep` Catering Order as `packed` with required
  /// total container count (`>= 1`) and optional Hot/Cold/Dry breakdown. Paired
  /// Station callers must pass [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> markOrderPacked({
    required String token,
    required String orderId,
    required MarkOrderPackedRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Records a client `Picked Up` Handoff on a `packed` pick-up Catering Order,
  /// transitioning the order to `picked_up`. Paired Station callers must pass
  /// [actingStaffToken] (`X-Acting-Staff-Token`).
  Future<CateringOrderDetail> recordClientPickup({
    required String token,
    required String orderId,
    required RecordClientPickupRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  });

  /// Lists bistro **Vehicles** (individual Admin, Manager, or Driver session
  /// required; Station tokens rejected).
  Future<List<Vehicle>> listVehicles({
    required String accessToken,
    bool includeInactive = false,
  });

  /// Fetches a single **Vehicle** by ID (individual Admin, Manager, or Driver
  /// session required).
  Future<Vehicle> fetchVehicle({
    required String accessToken,
    required String vehicleId,
  });

  /// Creates a new bistro **Vehicle** (individual Admin session required).
  Future<Vehicle> createVehicle({
    required String accessToken,
    required CreateVehicleRequest request,
  });

  /// Updates an existing **Vehicle** (individual Admin session required).
  Future<Vehicle> updateVehicle({
    required String accessToken,
    required String vehicleId,
    required UpdateVehicleRequest request,
  });

  /// Deactivates a **Vehicle** (individual Admin session required; rejected if
  /// `in_transit`).
  Future<Vehicle> deactivateVehicle({
    required String accessToken,
    required String vehicleId,
  });

  /// Reactivates a previously deactivated **Vehicle** (individual Admin
  /// session required).
  Future<Vehicle> reactivateVehicle({
    required String accessToken,
    required String vehicleId,
  });

  /// Lists polymorphic **Condition Reports** (individual Admin, Manager, or
  /// Driver session required).
  Future<List<ConditionReport>> listConditionReports({
    required String accessToken,
    ConditionReportAssetType? assetType,
    String? assetId,
    ConditionReportStatus? status,
    ConditionReportSeverity? severity,
  });

  /// Fetches a single **Condition Report** by ID (individual Admin, Manager,
  /// or Driver session required).
  Future<ConditionReport> fetchConditionReport({
    required String accessToken,
    required String reportId,
  });

  /// Creates a standalone **Condition Report** (individual Admin, Manager, or
  /// Driver session required).
  Future<ConditionReport> createConditionReport({
    required String accessToken,
    required CreateConditionReportRequest request,
  });

  /// Acknowledges or resolves a **Condition Report** (individual Admin or
  /// Manager session required).
  Future<ConditionReport> updateConditionReport({
    required String accessToken,
    required String reportId,
    required UpdateConditionReportRequest request,
  });

  /// Lists **Trips** (individual Admin, Manager, or Driver session required;
  /// Drivers see only their own Trips).
  Future<List<Trip>> listTrips({
    required String accessToken,
    TripStage? stage,
    String? driverStaffId,
    String? vehicleId,
  });

  /// Lists `packed` unassigned delivery **Catering Orders** ready for a
  /// **Driver** to self-start or add to an `assigned` **Trip** (individual
  /// Admin, Manager, or Driver session required).
  Future<List<TripStopOrderSummary>> listReadyDeliveryOrders({
    required String accessToken,
  });

  /// Fetches a single **Trip** by ID (individual Admin, Manager, or assigned
  /// Driver session required).
  Future<Trip> fetchTrip({
    required String accessToken,
    required String tripId,
  });

  /// Creates an `assigned` catering delivery **Trip** (individual Manager or
  /// Admin session required).
  Future<Trip> createAssignedTrip({
    required String accessToken,
    required CreateAssignedTripRequest request,
  });

  /// Updates an `assigned` catering delivery **Trip** before departure
  /// (individual Manager or Admin session required).
  Future<Trip> updateAssignedTrip({
    required String accessToken,
    required String tripId,
    required UpdateAssignedTripRequest request,
  });

  /// Adjusts **Trip Stops** and attached orders on an `assigned` delivery
  /// **Trip** pre-departure (assigned **Driver**, individual session).
  Future<Trip> adjustAssignedTripStops({
    required String accessToken,
    required String tripId,
    required AdjustAssignedTripStopsRequest request,
  });

  /// Self-starts a catering delivery **Trip** from `packed` unassigned
  /// delivery **Catering Orders** with **Loaded** **Handoff** confirmations,
  /// start odometer, and pre-trip condition check (individual **Driver**
  /// session).
  Future<Trip> startDeliveryTrip({
    required String accessToken,
    required StartDeliveryTripRequest request,
    String? idempotencyKey,
  });

  /// Confirms **Loaded** **Handoffs** and departs an `assigned` catering
  /// delivery **Trip** (assigned **Driver**, individual session).
  Future<Trip> startAssignedTrip({
    required String accessToken,
    required String tripId,
    required StartAssignedTripRequest request,
    String? idempotencyKey,
  });

  /// Progresses a **Trip Stop** (`en_route`, `arrived`, or `completed`) on an
  /// active delivery **Trip** (assigned **Driver**, individual session).
  Future<Trip> updateTripStop({
    required String accessToken,
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
    String? idempotencyKey,
  });

  /// Cancels an `assigned` catering delivery **Trip** before departure
  /// (individual Manager or Admin session required).
  Future<Trip> cancelAssignedTrip({
    required String accessToken,
    required String tripId,
  });

  /// Starts an authorized non-delivery **Trip** (`supply_run`,
  /// `vehicle_maintenance`, or `other_authorized`) for the authenticated
  /// **Driver** (individual session required).
  Future<Trip> startNonDeliveryTrip({
    required String accessToken,
    required StartNonDeliveryTripRequest request,
    String? idempotencyKey,
  });

  /// Parks an active (`returning` or `on_non_delivery_trip`) **Trip** with
  /// monotonic end odometer and post-trip **Vehicle** condition check
  /// (individual session required).
  Future<Trip> parkTrip({
    required String accessToken,
    required String tripId,
    required ParkTripRequest request,
    String? idempotencyKey,
  });

  /// Force-closes an active (`en_route`, `on_non_delivery_trip`, or
  /// `returning`) **Trip** with a required audit note, optional closing
  /// odometer, and explicit dispositions for any non-completed **Trip Stops**
  /// (individual Manager or Admin session required).
  Future<Trip> forceCloseTrip({
    required String accessToken,
    required String tripId,
    required ForceCloseTripRequest request,
  });

  /// Fetches the aggregated live Operations Dashboard snapshot (individual
  /// Manager or Admin session required).
  Future<OperationsDashboardSnapshot> fetchOperationsDashboard({
    required String accessToken,
  });

  /// Fetches paginated **Checklists** History rows (individual Manager or
  /// Admin session required).
  Future<PaginatedHistoryResponse<ChecklistHistoryRow>> fetchChecklistHistory({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  });

  /// Exports the full filtered **Checklists** History result set as an RFC 4180
  /// UTF-8 CSV (individual Manager or Admin session required).
  Future<CsvExportResult> exportChecklistHistoryCsv({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  });

  /// Fetches paginated **Trips & Mileage** History rows (individual Manager or
  /// Admin session required).
  Future<PaginatedHistoryResponse<TripHistoryRow>> fetchTripHistory({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  });

  /// Exports the full filtered **Trips & Mileage** History result set as an
  /// RFC 4180 UTF-8 CSV (individual Manager or Admin session required).
  Future<CsvExportResult> exportTripHistoryCsv({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  });

  /// Fetches paginated **Fulfillment & Variances** History rows (individual
  /// Manager or Admin session required).
  Future<PaginatedHistoryResponse<FulfillmentHistoryRow>>
      fetchFulfillmentHistory({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  });

  /// Exports the full filtered **Fulfillment & Variances** History result set
  /// as an RFC 4180 UTF-8 CSV (individual Manager or Admin session required).
  Future<CsvExportResult> exportFulfillmentHistoryCsv({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  });

  void dispose();
}
