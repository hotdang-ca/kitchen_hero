import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_app/src/transport/media_upload_sender.dart';
import 'package:kitchen_hero_app/src/transport/websocket_connector.dart';
import 'package:kitchen_hero_app/src/transport/websocket_realtime_socket.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

typedef WebSocketChannelFactory = Future<WebSocketChannel> Function({
  required Uri wsUri,
  required String token,
});

class HttpKitchenHeroTransport implements KitchenHeroTransport {
  HttpKitchenHeroTransport({
    required this.baseUrl,
    http.Client? httpClient,
    WebSocketChannelFactory? webSocketChannelFactory,
    MediaImageCompressor? imageCompressor,
    Duration requestTimeout = const Duration(seconds: 5),
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _webSocketChannelFactory =
            webSocketChannelFactory ?? openAuthenticatedWebSocket,
        _imageCompressor = imageCompressor,
        _requestTimeout = requestTimeout;

  final Uri baseUrl;
  final http.Client _httpClient;
  final bool _ownsClient;
  final WebSocketChannelFactory _webSocketChannelFactory;
  final MediaImageCompressor? _imageCompressor;
  final Duration _requestTimeout;

  @override
  Future<LivenessStatus> checkLiveness() async {
    final json = await _sendJson(method: 'GET', path: healthLivePath);
    return LivenessStatus.fromJson(json);
  }

  @override
  Future<ReadinessStatus> checkReadiness() async {
    final json = await _sendJson(method: 'GET', path: healthReadyPath);
    return ReadinessStatus.fromJson(json);
  }

  @override
  Future<AuthSession> loginIndividual(IndividualLoginRequest request) async {
    final json = await _sendJson(
      method: 'POST',
      path: authLoginPath,
      body: request.toJson(),
    );
    return AuthSession.fromJson(json);
  }

  @override
  Future<AuthSession> refreshSession(RefreshSessionRequest request) async {
    final json = await _sendJson(
      method: 'POST',
      path: authRefreshPath,
      body: request.toJson(),
    );
    return AuthSession.fromJson(json);
  }

  @override
  Future<void> logout(LogoutRequest request) async {
    await _sendNoContent(
      method: 'POST',
      path: authLogoutPath,
      body: request.toJson(),
    );
  }

  @override
  Future<AuthenticatedIdentity> fetchCurrentIdentity({
    required String accessToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: authMePath,
      accessToken: accessToken,
    );
    return AuthenticatedIdentity.fromJson(json);
  }

  @override
  Future<List<StaffMemberSummary>> listStaffMembers({
    required String accessToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: adminStaffPath,
      accessToken: accessToken,
    );
    return StaffMemberListResponse.fromJson(json).staffMembers;
  }

  @override
  Future<StaffMemberSummary> createStaffMember({
    required String accessToken,
    required CreateStaffMemberRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStaffPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<StaffMemberSummary> updateStaffMember({
    required String accessToken,
    required String staffMemberId,
    required UpdateStaffMemberRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: adminStaffMemberPath(staffMemberId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<StaffMemberSummary> resetStaffPin({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPinRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStaffMemberResetPinPath(staffMemberId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<StaffMemberSummary> resetStaffPassword({
    required String accessToken,
    required String staffMemberId,
    required ResetStaffPasswordRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStaffMemberResetPasswordPath(staffMemberId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<StaffMemberSummary> deactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStaffMemberDeactivatePath(staffMemberId),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<StaffMemberSummary> reactivateStaffMember({
    required String accessToken,
    required String staffMemberId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStaffMemberReactivatePath(staffMemberId),
      accessToken: accessToken,
    );
    return StaffMemberSummary.fromJson(json);
  }

  @override
  Future<List<StationSummary>> listStations({
    required String accessToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: adminStationsPath,
      accessToken: accessToken,
    );
    return StationListResponse.fromJson(json).stations;
  }

  @override
  Future<StationSummary> createStation({
    required String accessToken,
    required CreateStationRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStationsPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StationSummary.fromJson(json);
  }

  @override
  Future<StationSummary> updateStation({
    required String accessToken,
    required String stationId,
    required UpdateStationRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: adminStationPath(stationId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return StationSummary.fromJson(json);
  }

  @override
  Future<StationPairingCode> generateStationPairingCode({
    required String accessToken,
    required String stationId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStationPairingCodePath(stationId),
      accessToken: accessToken,
    );
    return StationPairingCode.fromJson(json);
  }

  @override
  Future<StationSummary> revokeStation({
    required String accessToken,
    required String stationId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: adminStationRevokePath(stationId),
      accessToken: accessToken,
    );
    return StationSummary.fromJson(json);
  }

  @override
  Future<StationSession> pairStation(PairStationRequest request) async {
    final json = await _sendJson(
      method: 'POST',
      path: stationPairPath,
      body: request.toJson(),
    );
    return StationSession.fromJson(json);
  }

  @override
  Future<StationSummary> fetchCurrentStation({
    required String deviceToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: stationMePath,
      accessToken: deviceToken,
    );
    return StationSummary.fromJson(json);
  }

  @override
  Future<List<StationStaffMember>> fetchStationRoster({
    required String deviceToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: stationRosterPath,
      accessToken: deviceToken,
    );
    return StationRosterResponse.fromJson(json).staffMembers;
  }

  @override
  Future<StationActingSession> verifyStationPin({
    required String deviceToken,
    required VerifyStationPinRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: stationPinVerifyPath,
      body: request.toJson(),
      accessToken: deviceToken,
    );
    return StationActingSession.fromJson(json);
  }

  @override
  Future<KitchenHeroRealtimeSocket> connectRealtime({
    required String token,
  }) async {
    final resolvedHttpUri = baseUrl.resolve(realtimeEventsPath);
    final wsScheme = resolvedHttpUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = resolvedHttpUri.replace(scheme: wsScheme);

    try {
      final channel = await _webSocketChannelFactory(
        wsUri: wsUri,
        token: token,
      ).timeout(_requestTimeout);
      return WebSocketRealtimeSocket(channel);
    } on ApiException {
      rethrow;
    } on Exception catch (error) {
      throw ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Unable to connect to Kitchen Hero real-time hub: $error',
        ),
      );
    }
  }

  @override
  Future<MediaObjectSummary> uploadMedia({
    required String token,
    required MediaUploadRequest request,
    String? actingStaffToken,
    MediaImageCompressor? compressImage,
    MediaUploadProgressCallback? onProgress,
  }) async {
    final compressor = compressImage ?? _imageCompressor;
    final prepared = (request.contentType.isImage && compressor != null)
        ? await compressor(request)
        : request;

    final response = await sendMediaUpload(
      uri: baseUrl.resolve(mediaUploadPath),
      headers: <String, String>{
        'authorization': 'Bearer $token',
        'content-type': prepared.contentType.wireValue,
        if (actingStaffToken != null && actingStaffToken.trim().isNotEmpty)
          actingStaffTokenHeader: actingStaffToken.trim(),
      },
      bytes: prepared.bytes,
      httpClient: _httpClient,
      timeout: _requestTimeout,
      useNativeWebXhr: _ownsClient,
      onProgress: onProgress,
    );
    return MediaObjectSummary.fromJson(_decodeJsonMapResponse(response));
  }

  @override
  Future<MediaObjectSummary> fetchMediaMetadata({
    required String token,
    required String mediaId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: mediaMetadataPath(mediaId),
      accessToken: token,
    );
    return MediaObjectSummary.fromJson(json);
  }

  @override
  Future<DownloadedMedia> downloadMedia({
    required String token,
    required String mediaId,
  }) async {
    final response = await _execute(
      method: 'GET',
      path: mediaContentPath(mediaId),
      accessToken: token,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final parsedType = MediaContentType.tryFromWireValue(
        response.headers['content-type'],
      );
      if (parsedType == null) {
        throw ApiException(
          statusCode: response.statusCode,
          error: const ApiError(
            code: ApiErrorCodes.invalidResponse,
            message: 'Server returned an unsupported media Content-Type.',
          ),
        );
      }
      return DownloadedMedia(
        mediaId: mediaId,
        contentType: parsedType,
        bytes: response.bodyBytes,
      );
    }

    _throwResponseError(
      response.statusCode,
      _tryDecodeJsonMap(response.body),
    );
  }

  @override
  Future<List<ChecklistTemplate>> listChecklistTemplates({
    required String token,
    bool includeInactive = false,
  }) async {
    final path = includeInactive
        ? '$checklistTemplatesPath?includeInactive=true'
        : checklistTemplatesPath;
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: token,
    );
    return ChecklistTemplateListResponse.fromJson(json).templates;
  }

  @override
  Future<ChecklistTemplate> fetchChecklistTemplate({
    required String token,
    required String templateId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: checklistTemplatePath(templateId),
      accessToken: token,
    );
    return ChecklistTemplate.fromJson(json);
  }

  @override
  Future<ChecklistTemplate> createChecklistTemplate({
    required String accessToken,
    required CreateChecklistTemplateRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: checklistTemplatesPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return ChecklistTemplate.fromJson(json);
  }

  @override
  Future<ChecklistTemplate> updateChecklistTemplate({
    required String accessToken,
    required String templateId,
    required UpdateChecklistTemplateRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: checklistTemplatePath(templateId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return ChecklistTemplate.fromJson(json);
  }

  @override
  Future<ChecklistTemplate> deactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: checklistTemplateDeactivatePath(templateId),
      accessToken: accessToken,
    );
    return ChecklistTemplate.fromJson(json);
  }

  @override
  Future<ChecklistTemplate> reactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: checklistTemplateReactivatePath(templateId),
      accessToken: accessToken,
    );
    return ChecklistTemplate.fromJson(json);
  }

  @override
  Future<ChecklistRunListResponse> listChecklistRuns({
    required String token,
    String? date,
  }) async {
    final trimmedDate = date?.trim();
    final path = (trimmedDate != null && trimmedDate.isNotEmpty)
        ? '$checklistRunsPath?date=${Uri.encodeQueryComponent(trimmedDate)}'
        : checklistRunsPath;
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: token,
    );
    return ChecklistRunListResponse.fromJson(json);
  }

  @override
  Future<ChecklistRunDetail> fetchChecklistRun({
    required String token,
    required String runId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: checklistRunPath(runId),
      accessToken: token,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  @override
  Future<ChecklistRunDetail> startAdHocChecklistRun({
    required String token,
    required StartAdHocChecklistRunRequest request,
    String? actingStaffToken,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: checklistRunsPath,
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  @override
  Future<ChecklistRunDetail> updateChecklistRunItem({
    required String token,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: checklistRunItemPath(runId, itemId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  @override
  Future<List<ChecklistItemEvent>> fetchChecklistRunEvents({
    required String token,
    required String runId,
    String? itemId,
  }) async {
    final trimmedItemId = itemId?.trim();
    final basePath = checklistRunEventsPath(runId);
    final path = (trimmedItemId != null && trimmedItemId.isNotEmpty)
        ? '$basePath?itemId=${Uri.encodeQueryComponent(trimmedItemId)}'
        : basePath;
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: token,
    );
    return ChecklistItemEventListResponse.fromJson(json).events;
  }

  @override
  Future<List<ChecklistRunItemPhoto>> listChecklistRunItemPhotos({
    required String token,
    required String runId,
    required String itemId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: checklistRunItemPhotosPath(runId, itemId),
      accessToken: token,
    );
    return ChecklistRunItemPhotoListResponse.fromJson(json).photos;
  }

  @override
  Future<ChecklistRunDetail> attachChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required AttachChecklistRunItemPhotoRequest request,
    String? actingStaffToken,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: checklistRunItemPhotosPath(runId, itemId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  @override
  Future<ChecklistRunDetail> removeChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required String photoId,
    String? actingStaffToken,
  }) async {
    final json = await _sendJson(
      method: 'DELETE',
      path: checklistRunItemPhotoPath(runId, itemId, photoId),
      accessToken: token,
      actingStaffToken: actingStaffToken,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  @override
  Future<List<MenuItem>> listMenuItems({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    final path =
        includeInactive ? '$menuItemsPath?includeInactive=true' : menuItemsPath;
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: accessToken,
    );
    return MenuItemListResponse.fromJson(json).menuItems;
  }

  @override
  Future<MenuItem> fetchMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: menuItemPath(menuItemId),
      accessToken: accessToken,
    );
    return MenuItem.fromJson(json);
  }

  @override
  Future<MenuItem> createMenuItem({
    required String accessToken,
    required CreateMenuItemRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: menuItemsPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return MenuItem.fromJson(json);
  }

  @override
  Future<MenuItem> updateMenuItem({
    required String accessToken,
    required String menuItemId,
    required UpdateMenuItemRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: menuItemPath(menuItemId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return MenuItem.fromJson(json);
  }

  @override
  Future<MenuItem> deactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: menuItemDeactivatePath(menuItemId),
      accessToken: accessToken,
    );
    return MenuItem.fromJson(json);
  }

  @override
  Future<MenuItem> reactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: menuItemReactivatePath(menuItemId),
      accessToken: accessToken,
    );
    return MenuItem.fromJson(json);
  }

  @override
  Future<CateringOrderListResponse> listCateringOrders({
    required String token,
    CateringOrderDateWindow? window,
    String? date,
    CateringOrderStatus? status,
  }) async {
    final queryParams = <String, String>{
      if (window != null) 'window': window.wireValue,
      if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
      if (status != null) 'status': status.wireValue,
    };
    final path = queryParams.isEmpty
        ? cateringOrdersPath
        : Uri(path: cateringOrdersPath, queryParameters: queryParams)
            .toString();
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: token,
    );
    return CateringOrderListResponse.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> fetchCateringOrder({
    required String token,
    required String orderId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: cateringOrderPath(orderId),
      accessToken: token,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> createCateringOrder({
    required String accessToken,
    required CreateCateringOrderRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrdersPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> publishCateringOrder({
    required String accessToken,
    required String orderId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderPublishPath(orderId),
      accessToken: accessToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> cancelCateringOrder({
    required String accessToken,
    required String orderId,
    required CancelCateringOrderRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderCancelPath(orderId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> updateCateringOrder({
    required String accessToken,
    required String orderId,
    required UpdateCateringOrderRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: cateringOrderPath(orderId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> addAdHocPackItem({
    required String token,
    required String orderId,
    required CreateAdHocPackItemRequest request,
    String? actingStaffToken,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderPackItemsPath(orderId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> removeAdHocPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
  }) async {
    final json = await _sendJson(
      method: 'DELETE',
      path: cateringOrderPackItemPath(orderId, packItemId),
      accessToken: token,
      actingStaffToken: actingStaffToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> acknowledgeRemovedPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderPackItemAcknowledgeRemovalPath(orderId, packItemId),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> updateKitchenReadiness({
    required String token,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderKitchenReadinessPath(orderId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> resolvePackItem({
    required String token,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: cateringOrderPackItemPath(orderId, packItemId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<List<CateringVariance>> listOrderVariances({
    required String accessToken,
    required String orderId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: cateringOrderVariancesPath(orderId),
      accessToken: accessToken,
    );
    final raw = json['variances'];
    if (raw is! List<Object?>) {
      throw const ApiException(
        statusCode: 500,
        error: ApiError(
          code: ApiErrorCodes.invalidResponse,
          message: 'Expected "variances" list in server response.',
        ),
      );
    }
    return raw
        .map(
          (item) => CateringVariance.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<CateringVariance> updateOrderVariance({
    required String accessToken,
    required String orderId,
    required String varianceId,
    required UpdateVarianceRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: cateringOrderVariancePath(orderId, varianceId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return CateringVariance.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> markOrderPacked({
    required String token,
    required String orderId,
    required MarkOrderPackedRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderPackPath(orderId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<CateringOrderDetail> recordClientPickup({
    required String token,
    required String orderId,
    required RecordClientPickupRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: cateringOrderClientPickupPath(orderId),
      body: request.toJson(),
      accessToken: token,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return CateringOrderDetail.fromJson(json);
  }

  @override
  Future<List<Vehicle>> listVehicles({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    final path = includeInactive
        ? Uri(
            path: vehiclesPath,
            queryParameters: const <String, String>{'includeInactive': 'true'},
          ).toString()
        : vehiclesPath;
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: accessToken,
    );
    return VehicleListResponse.fromJson(json).vehicles;
  }

  @override
  Future<Vehicle> fetchVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: vehiclePath(vehicleId),
      accessToken: accessToken,
    );
    return Vehicle.fromJson(json);
  }

  @override
  Future<Vehicle> createVehicle({
    required String accessToken,
    required CreateVehicleRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: vehiclesPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Vehicle.fromJson(json);
  }

  @override
  Future<Vehicle> updateVehicle({
    required String accessToken,
    required String vehicleId,
    required UpdateVehicleRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: vehiclePath(vehicleId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Vehicle.fromJson(json);
  }

  @override
  Future<Vehicle> deactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: vehicleDeactivatePath(vehicleId),
      accessToken: accessToken,
    );
    return Vehicle.fromJson(json);
  }

  @override
  Future<Vehicle> reactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: vehicleReactivatePath(vehicleId),
      accessToken: accessToken,
    );
    return Vehicle.fromJson(json);
  }

  @override
  Future<List<ConditionReport>> listConditionReports({
    required String accessToken,
    ConditionReportAssetType? assetType,
    String? assetId,
    ConditionReportStatus? status,
    ConditionReportSeverity? severity,
  }) async {
    final queryParams = <String, String>{
      if (assetType != null) 'assetType': assetType.wireValue,
      if (assetId != null && assetId.trim().isNotEmpty)
        'assetId': assetId.trim(),
      if (status != null) 'status': status.wireValue,
      if (severity != null) 'severity': severity.wireValue,
    };
    final path = queryParams.isEmpty
        ? conditionReportsPath
        : Uri(path: conditionReportsPath, queryParameters: queryParams)
            .toString();
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: accessToken,
    );
    return ConditionReportListResponse.fromJson(json).conditionReports;
  }

  @override
  Future<ConditionReport> fetchConditionReport({
    required String accessToken,
    required String reportId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: conditionReportPath(reportId),
      accessToken: accessToken,
    );
    return ConditionReport.fromJson(json);
  }

  @override
  Future<ConditionReport> createConditionReport({
    required String accessToken,
    required CreateConditionReportRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: conditionReportsPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return ConditionReport.fromJson(json);
  }

  @override
  Future<ConditionReport> updateConditionReport({
    required String accessToken,
    required String reportId,
    required UpdateConditionReportRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: conditionReportPath(reportId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return ConditionReport.fromJson(json);
  }

  @override
  Future<List<Trip>> listTrips({
    required String accessToken,
    TripStage? stage,
    String? driverStaffId,
    String? vehicleId,
  }) async {
    final queryParams = <String, String>{
      if (stage != null) 'stage': stage.wireValue,
      if (driverStaffId != null && driverStaffId.trim().isNotEmpty)
        'driverStaffId': driverStaffId.trim(),
      if (vehicleId != null && vehicleId.trim().isNotEmpty)
        'vehicleId': vehicleId.trim(),
    };
    final path = queryParams.isEmpty
        ? tripsPath
        : Uri(path: tripsPath, queryParameters: queryParams).toString();
    final json = await _sendJson(
      method: 'GET',
      path: path,
      accessToken: accessToken,
    );
    return TripListResponse.fromJson(json).trips;
  }

  @override
  Future<List<TripStopOrderSummary>> listReadyDeliveryOrders({
    required String accessToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: tripReadyOrdersPath,
      accessToken: accessToken,
    );
    return ReadyDeliveryOrdersResponse.fromJson(json).orders;
  }

  @override
  Future<Trip> fetchTrip({
    required String accessToken,
    required String tripId,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: tripPath(tripId),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> createAssignedTrip({
    required String accessToken,
    required CreateAssignedTripRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripsPath,
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> updateAssignedTrip({
    required String accessToken,
    required String tripId,
    required UpdateAssignedTripRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: tripPath(tripId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> adjustAssignedTripStops({
    required String accessToken,
    required String tripId,
    required AdjustAssignedTripStopsRequest request,
  }) async {
    final json = await _sendJson(
      method: 'PUT',
      path: tripStopsPath(tripId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> startDeliveryTrip({
    required String accessToken,
    required StartDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripDeliveryPath,
      body: request.toJson(),
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> startAssignedTrip({
    required String accessToken,
    required String tripId,
    required StartAssignedTripRequest request,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripStartPath(tripId),
      body: request.toJson(),
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> updateTripStop({
    required String accessToken,
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'PATCH',
      path: tripStopPath(tripId, stopId),
      body: request.toJson(),
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> cancelAssignedTrip({
    required String accessToken,
    required String tripId,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripCancelPath(tripId),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> startNonDeliveryTrip({
    required String accessToken,
    required StartNonDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripNonDeliveryPath,
      body: request.toJson(),
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> parkTrip({
    required String accessToken,
    required String tripId,
    required ParkTripRequest request,
    String? idempotencyKey,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripParkPath(tripId),
      body: request.toJson(),
      accessToken: accessToken,
      idempotencyKey: idempotencyKey,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<Trip> forceCloseTrip({
    required String accessToken,
    required String tripId,
    required ForceCloseTripRequest request,
  }) async {
    final json = await _sendJson(
      method: 'POST',
      path: tripForceClosePath(tripId),
      body: request.toJson(),
      accessToken: accessToken,
    );
    return Trip.fromJson(json);
  }

  @override
  Future<OperationsDashboardSnapshot> fetchOperationsDashboard({
    required String accessToken,
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: operationsDashboardPath,
      accessToken: accessToken,
    );
    return OperationsDashboardSnapshot.fromJson(json);
  }

  @override
  Future<PaginatedHistoryResponse<ChecklistHistoryRow>> fetchChecklistHistory({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: _withQuery(historyChecklistsPath, filter.toQueryParameters()),
      accessToken: accessToken,
    );
    return PaginatedHistoryResponse<ChecklistHistoryRow>.fromJson(
      json,
      ChecklistHistoryRow.fromJson,
    );
  }

  @override
  Future<CsvExportResult> exportChecklistHistoryCsv({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  }) {
    return _fetchCsvExport(
      path: _withQuery(
        historyChecklistsExportPath,
        filter.toQueryParameters(includePagination: false),
      ),
      accessToken: accessToken,
      fallbackFilename: 'checklists-history.csv',
    );
  }

  @override
  Future<PaginatedHistoryResponse<TripHistoryRow>> fetchTripHistory({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: _withQuery(historyTripsPath, filter.toQueryParameters()),
      accessToken: accessToken,
    );
    return PaginatedHistoryResponse<TripHistoryRow>.fromJson(
      json,
      TripHistoryRow.fromJson,
    );
  }

  @override
  Future<CsvExportResult> exportTripHistoryCsv({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  }) {
    return _fetchCsvExport(
      path: _withQuery(
        historyTripsExportPath,
        filter.toQueryParameters(includePagination: false),
      ),
      accessToken: accessToken,
      fallbackFilename: 'trips-mileage-history.csv',
    );
  }

  @override
  Future<PaginatedHistoryResponse<FulfillmentHistoryRow>>
      fetchFulfillmentHistory({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  }) async {
    final json = await _sendJson(
      method: 'GET',
      path: _withQuery(historyFulfillmentPath, filter.toQueryParameters()),
      accessToken: accessToken,
    );
    return PaginatedHistoryResponse<FulfillmentHistoryRow>.fromJson(
      json,
      FulfillmentHistoryRow.fromJson,
    );
  }

  @override
  Future<CsvExportResult> exportFulfillmentHistoryCsv({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  }) {
    return _fetchCsvExport(
      path: _withQuery(
        historyFulfillmentExportPath,
        filter.toQueryParameters(includePagination: false),
      ),
      accessToken: accessToken,
      fallbackFilename: 'fulfillment-variances-history.csv',
    );
  }

  String _withQuery(String path, Map<String, String> queryParameters) {
    if (queryParameters.isEmpty) return path;
    return Uri(path: path, queryParameters: queryParameters).toString();
  }

  Future<CsvExportResult> _fetchCsvExport({
    required String path,
    required String accessToken,
    required String fallbackFilename,
  }) async {
    final response = await _executeRaw(
      method: 'GET',
      path: path,
      headers: <String, String>{
        'accept': 'text/csv, application/json',
        'authorization': 'Bearer $accessToken',
      },
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _throwResponseError(
        response.statusCode,
        _tryDecodeJsonMap(response.body),
      );
    }

    final disposition = response.headers['content-disposition'];
    final filename =
        _extractFilenameFromDisposition(disposition) ?? fallbackFilename;
    final contentType =
        response.headers['content-type'] ?? historyCsvContentType;
    return CsvExportResult(
      filename: filename,
      csvContent: utf8.decode(response.bodyBytes),
      contentType: contentType,
    );
  }

  String? _extractFilenameFromDisposition(String? header) {
    if (header == null || header.isEmpty) return null;
    final match = RegExp('filename="([^"]+)"').firstMatch(header);
    if (match != null) {
      return match.group(1);
    }
    return null;
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<Map<String, Object?>> _sendJson({
    required String method,
    required String path,
    Map<String, Object?>? body,
    String? accessToken,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    final response = await _execute(
      method: method,
      path: path,
      body: body,
      accessToken: accessToken,
      actingStaffToken: actingStaffToken,
      idempotencyKey: idempotencyKey,
    );
    return _decodeJsonMapResponse(response);
  }

  Map<String, Object?> _decodeJsonMapResponse(http.Response response) {
    final decoded = _tryDecodeJsonMap(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded == null) {
        throw ApiException(
          statusCode: response.statusCode,
          error: const ApiError(
            code: ApiErrorCodes.invalidResponse,
            message: 'Expected JSON object from server.',
          ),
        );
      }
      return decoded;
    }
    _throwResponseError(response.statusCode, decoded);
  }

  Future<void> _sendNoContent({
    required String method,
    required String path,
    Map<String, Object?>? body,
    String? accessToken,
    String? actingStaffToken,
  }) async {
    final response = await _execute(
      method: method,
      path: path,
      body: body,
      accessToken: accessToken,
      actingStaffToken: actingStaffToken,
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }
    _throwResponseError(
      response.statusCode,
      _tryDecodeJsonMap(response.body),
    );
  }

  Future<http.Response> _execute({
    required String method,
    required String path,
    Map<String, Object?>? body,
    String? accessToken,
    String? actingStaffToken,
    String? idempotencyKey,
  }) {
    final trimmedActing = actingStaffToken?.trim();
    final trimmedIdempotencyKey = idempotencyKey?.trim();
    final headers = <String, String>{
      if (body != null) 'content-type': 'application/json',
      if (accessToken != null) 'authorization': 'Bearer $accessToken',
      if (trimmedActing != null && trimmedActing.isNotEmpty)
        actingStaffTokenHeader: trimmedActing,
      if (trimmedIdempotencyKey != null && trimmedIdempotencyKey.isNotEmpty)
        idempotencyKeyHeader: trimmedIdempotencyKey,
    };
    return _executeRaw(
      method: method,
      path: path,
      headers: headers,
      body: body == null ? null : jsonEncode(body),
    );
  }

  Future<http.Response> _executeRaw({
    required String method,
    required String path,
    required Map<String, String> headers,
    Object? body,
  }) async {
    final uri = baseUrl.resolve(path);
    try {
      return switch (method) {
        'GET' =>
          await _httpClient.get(uri, headers: headers).timeout(_requestTimeout),
        'POST' => await _httpClient
            .post(uri, headers: headers, body: body)
            .timeout(_requestTimeout),
        'PATCH' => await _httpClient
            .patch(uri, headers: headers, body: body)
            .timeout(_requestTimeout),
        'PUT' => await _httpClient
            .put(uri, headers: headers, body: body)
            .timeout(_requestTimeout),
        'DELETE' => await _httpClient
            .delete(uri, headers: headers, body: body)
            .timeout(_requestTimeout),
        _ => throw ApiException(
            statusCode: 0,
            error: ApiError(
              code: ApiErrorCodes.methodNotAllowed,
              message: 'Unsupported HTTP method: $method',
            ),
          ),
      };
    } on ApiException {
      rethrow;
    } on Exception catch (error) {
      throw ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Unable to reach Kitchen Hero API: $error',
        ),
      );
    }
  }

  Never _throwResponseError(int statusCode, Map<String, Object?>? decoded) {
    if (decoded != null && decoded['error'] is Map) {
      final envelope = ApiErrorEnvelope.fromJson(decoded);
      throw ApiException(
        statusCode: statusCode,
        error: envelope.error,
      );
    }

    throw ApiException(
      statusCode: statusCode,
      error: ApiError(
        code: 'http_$statusCode',
        message: 'Server returned HTTP $statusCode.',
      ),
    );
  }

  Map<String, Object?>? _tryDecodeJsonMap(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        return Map<String, Object?>.from(parsed);
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}
