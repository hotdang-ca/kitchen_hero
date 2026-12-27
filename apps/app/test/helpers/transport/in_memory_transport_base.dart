part of '../app_test_harness.dart';

class FakeRealtimeSocket implements KitchenHeroRealtimeSocket {
  FakeRealtimeSocket({
    required this.token,
    required this.onClosed,
    this.respondToPings = true,
  });

  final String token;
  final void Function(FakeRealtimeSocket socket) onClosed;
  bool respondToPings;

  final StreamController<RealtimeServerMessage> _controller =
      StreamController<RealtimeServerMessage>.broadcast(sync: true);
  final List<RealtimeClientMessage> sentMessages = <RealtimeClientMessage>[];
  final Set<EventTopic> subscribedTopics = <EventTopic>{};
  bool isClosed = false;

  @override
  Stream<RealtimeServerMessage> get messages => _controller.stream;

  @override
  void send(RealtimeClientMessage message) {
    if (isClosed) {
      throw StateError('Cannot send on closed FakeRealtimeSocket.');
    }
    sentMessages.add(message);
    switch (message) {
      case SubscribeTopicsMessage(:final topics):
        subscribedTopics.addAll(topics);
        _emit(SubscribedMessage(topics: topics));
      case UnsubscribeTopicsMessage(:final topics):
        subscribedTopics.removeAll(topics);
        _emit(UnsubscribedMessage(topics: topics));
      case PingMessage():
        if (respondToPings) {
          _emit(PongMessage(timestampUtc: DateTime.utc(2026, 12, 9, 18)));
        }
    }
  }

  /// Delivers a server message to the connected Flutter client.
  void emitServerMessage(RealtimeServerMessage message) {
    _emit(message);
  }

  /// Simulates an unexpected transient network drop from the server side.
  void simulateDrop() {
    if (isClosed) return;
    isClosed = true;
    onClosed(this);
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    isClosed = true;
    onClosed(this);
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  void _emit(RealtimeServerMessage message) {
    if (!isClosed && !_controller.isClosed) {
      _controller.add(message);
    }
  }
}

class _FakeStaffAccount {
  _FakeStaffAccount({
    required this.profile,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.password,
    this.pin,
  });

  StaffMemberProfile profile;
  String? password;
  String? pin;
  final DateTime createdAtUtc;
  DateTime updatedAtUtc;

  StaffMemberSummary toSummary() {
    return StaffMemberSummary(
      id: profile.id,
      displayName: profile.displayName,
      email: profile.email,
      roles: StaffRole.values
          .where(profile.roles.contains)
          .toList(growable: false),
      isActive: profile.isActive,
      hasPassword: password != null && password!.isNotEmpty,
      hasPin: pin != null && pin!.isNotEmpty,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }
}

class _FakeRefreshTokenRecord {
  _FakeRefreshTokenRecord({
    required this.familyId,
    required this.staffMemberId,
    required this.token,
  });

  final String familyId;
  final String staffMemberId;
  final String token;
  bool revoked = false;
  bool expired = false;
  String? replacedByToken;
}

class _FakeAccessTokenRecord {
  _FakeAccessTokenRecord({
    required this.staffMemberId,
    required this.token,
  });

  final String staffMemberId;
  final String token;
  bool expired = false;
}

class _FakeActingTokenRecord {
  _FakeActingTokenRecord({
    required this.token,
    required this.stationId,
    required this.staffMemberId,
  });

  final String token;
  final String stationId;
  final String staffMemberId;
}

class _FakeMediaRecord {
  _FakeMediaRecord({
    required this.summary,
    required this.bytes,
  });

  final MediaObjectSummary summary;
  final Uint8List bytes;
}

class _FakeStationRecord {
  _FakeStationRecord({
    required this.id,
    required this.name,
    required this.defaultView,
    required this.idleTimeoutSeconds,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  final String id;
  String name;
  StationDefaultView defaultView;
  int idleTimeoutSeconds;
  final DateTime createdAtUtc;
  DateTime updatedAtUtc;
  String? pairingCodeNormalized;
  DateTime? pairingCodeExpiresAtUtc;
  bool pairingCodeExpired = false;
  String? deviceToken;
  DateTime? pairedAtUtc;
  DateTime? revokedAtUtc;
  final Map<String, int> failedPinAttemptsByStaffId = <String, int>{};

  int get totalFailedPinAttempts =>
      failedPinAttemptsByStaffId.values.fold<int>(0, (sum, n) => sum + n);

  StationSummary toSummary() {
    final status = revokedAtUtc != null
        ? StationStatus.revoked
        : (deviceToken != null ? StationStatus.active : StationStatus.unpaired);
    return StationSummary(
      id: id,
      name: name,
      defaultView: defaultView,
      idleTimeoutSeconds: idleTimeoutSeconds,
      status: status,
      pairedAtUtc: pairedAtUtc,
      revokedAtUtc: revokedAtUtc,
      pairingCodeExpiresAtUtc:
          pairingCodeExpired ? null : pairingCodeExpiresAtUtc,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }
}

abstract class _InMemoryTransportBase implements KitchenHeroTransport {
  _InMemoryTransportBase.healthy({
    required ReadinessStatus readiness,
    LivenessStatus? liveness,
  })  : _readiness = readiness,
        _liveness = liveness ??
            LivenessStatus(
              status: HealthStatuses.ok,
              service: readiness.service,
              timestampUtc: readiness.timestampUtc,
            ),
        _readinessError = null;

  _InMemoryTransportBase.unavailable(ApiException exception)
      : _readiness = null,
        _liveness = LivenessStatus(
          status: HealthStatuses.ok,
          service: 'kitchen_hero_api',
          timestampUtc: DateTime.utc(2026, 12, 6, 12),
        ),
        _readinessError = exception;

  _InMemoryTransportBase.unreachable({
    String message = 'Connection refused',
  })  : _readiness = null,
        _liveness = null,
        _readinessError = ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: message,
          ),
        );

  LivenessStatus? _liveness;
  ReadinessStatus? _readiness;
  ApiException? _readinessError;
  bool disposed = false;
  int logoutCount = 0;
  bool failAuthWithNetworkError = false;
  bool failRealtimeConnect = false;
  final Map<String, Vehicle> _vehiclesById = <String, Vehicle>{};
  final Map<String, ConditionReport> _conditionReportsById =
      <String, ConditionReport>{};
  final Map<String, Trip> _tripsById = <String, Trip>{};
  int _vehicleSequence = 0;
  int _conditionReportSequence = 0;
  int _tripSequence = 0;
  int _tripStopSequence = 0;
  bool respondToRealtimePings = true;
  int realtimeConnectCount = 0;
  final List<String> recordedIdempotencyKeys = <String>[];
  ApiException? Function(String? idempotencyKey)?
      operationalMutationInterceptor;

  void _recordIdempotencyKey(String? idempotencyKey) {
    final trimmed = idempotencyKey?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      recordedIdempotencyKeys.add(trimmed);
    }
    final interceptor = operationalMutationInterceptor;
    if (interceptor != null) {
      final failure = interceptor(trimmed);
      if (failure != null) {
        throw failure;
      }
    }
  }

  final List<FakeRealtimeSocket> _activeRealtimeSockets =
      <FakeRealtimeSocket>[];

  List<FakeRealtimeSocket> get activeRealtimeSockets =>
      List<FakeRealtimeSocket>.unmodifiable(_activeRealtimeSockets);

  final Map<String, _FakeStaffAccount> _accountsById =
      <String, _FakeStaffAccount>{};
  final Map<String, _FakeAccessTokenRecord> _accessTokens =
      <String, _FakeAccessTokenRecord>{};
  final Map<String, _FakeRefreshTokenRecord> _refreshTokens =
      <String, _FakeRefreshTokenRecord>{};
  final Map<String, _FakeStationRecord> _stationsById =
      <String, _FakeStationRecord>{};
  final Map<String, _FakeActingTokenRecord> _actingTokens =
      <String, _FakeActingTokenRecord>{};
  final Map<String, _FakeMediaRecord> _mediaById = <String, _FakeMediaRecord>{};
  final Map<String, ChecklistTemplate> _templatesById =
      <String, ChecklistTemplate>{};
  final Map<String, MenuItem> _menuItemsById = <String, MenuItem>{};
  final Map<String, CateringOrderDetail> _cateringOrdersById =
      <String, CateringOrderDetail>{};
  int _cateringOrderSequence = 1000;
  int _cateringOrderLineSequence = 0;
  int _packItemSequence = 0;
  int defaultColdLeadMinutes = 60;
  int defaultHotLeadMinutes = 30;
  final Map<String, ChecklistRunDetail> _runsById =
      <String, ChecklistRunDetail>{};
  final Map<String, List<ChecklistItemEvent>> _runEventsByRunId =
      <String, List<ChecklistItemEvent>>{};
  String fakeTodayBistroDate = '2026-07-06';
  String fakeBistroTimezone = 'America/Winnipeg';
  DateTime fakeNowUtc = DateTime.utc(2026, 7, 6, 14);
  int _tokenSequence = 0;
  int _staffSequence = 0;
  int _stationSequence = 0;
  int _mediaSequence = 0;
  int _templateSequence = 0;
  int _templateItemSequence = 0;
  int _menuItemSequence = 0;
  int _packRuleSequence = 0;
  int _runSequence = 0;
  int _runItemSequence = 0;
  int _eventSequence = 0;
  int pinMaxFailedAttempts = 5;

  /// Optional test hook invoked during [uploadMedia] after image compression
  /// and before storing the uploaded bytes, allowing Seam 2 tests to simulate
  /// determinate/indeterminate progress updates or transient upload failures.
  Future<void> Function(
    MediaUploadRequest prepared,
    MediaUploadProgressCallback? onProgress,
  )? onUploadMediaHook;

  int maxMediaUploadBytes = defaultMediaMaxBytes;

  List<MediaObjectSummary> get storedMedia =>
      _mediaById.values.map((record) => record.summary).toList(growable: false);

  void registerStaffMember(
    StaffMemberProfile profile, {
    String? password,
    String? pin,
  }) {
    final nowUtc = DateTime.utc(2026, 12, 6, 15, ++_staffSequence);
    _accountsById[profile.id] = _FakeStaffAccount(
      profile: profile,
      password: password,
      pin: pin,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
  }

  void markStaffMemberDeactivated(String staffMemberId) {
    final account = _accountsById[staffMemberId];
    if (account == null) return;
    account.profile = StaffMemberProfile(
      id: account.profile.id,
      displayName: account.profile.displayName,
      email: account.profile.email,
      roles: account.profile.roles,
      isActive: false,
    );
  }

  void expireAllAccessTokens() {
    for (final token in _accessTokens.values) {
      token.expired = true;
    }
  }

  void expireAllRefreshTokens() {
    for (final token in _refreshTokens.values) {
      token.expired = true;
    }
  }

  void expireAllPairingCodes() {
    for (final station in _stationsById.values) {
      if (station.pairingCodeNormalized != null) {
        station.pairingCodeExpired = true;
      }
    }
  }

  void setHealthy(ReadinessStatus readiness) {
    _readiness = readiness;
    _liveness = LivenessStatus(
      status: HealthStatuses.ok,
      service: readiness.service,
      timestampUtc: readiness.timestampUtc,
    );
    _readinessError = null;
  }

  void setUnavailable(ApiException exception) {
    _readiness = null;
    _readinessError = exception;
  }

  void setUnreachable({String message = 'Connection refused'}) {
    _readiness = null;
    _liveness = null;
    _readinessError = ApiException(
      statusCode: 0,
      error: ApiError(code: ApiErrorCodes.networkError, message: message),
    );
  }

  @override
  Future<LivenessStatus> checkLiveness() async {
    final liveness = _liveness;
    if (liveness != null) {
      return liveness;
    }
    throw _readinessError ??
        const ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: 'Server unreachable',
          ),
        );
  }

  @override
  Future<ReadinessStatus> checkReadiness() async {
    if (_readinessError != null) {
      throw _readinessError!;
    }
    return _readiness!;
  }

  _FakeStationRecord _requireStationDeviceToken(String deviceToken) {
    if (failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Temporary network outage.',
        ),
      );
    }

    if (!deviceToken.startsWith(stationDeviceTokenPrefix)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.stationSessionRequired,
          message:
              'A paired Station device session is required for this endpoint.',
        ),
      );
    }

    for (final station in _stationsById.values) {
      if (station.deviceToken == deviceToken) {
        if (station.revokedAtUtc != null) {
          throw const ApiException(
            statusCode: 401,
            error: ApiError(
              code: ApiErrorCodes.tokenRevoked,
              message: 'Station device token has been revoked.',
            ),
          );
        }
        return station;
      }
    }

    throw const ApiException(
      statusCode: 401,
      error: ApiError(
        code: ApiErrorCodes.unauthenticated,
        message: 'Invalid Station device token.',
      ),
    );
  }

  _FakeStaffAccount _requireAdminAccessToken(String accessToken) {
    return _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin},
    );
  }

  _FakeStaffAccount _requireIndividualRoleAccessToken(
    String accessToken,
    Set<StaffRole> allowedRoles,
  ) {
    if (accessToken.startsWith(stationDeviceTokenPrefix)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.individualSessionRequired,
          message: 'An individual authenticated session is required for this '
              'endpoint; Station tokens are not permitted.',
        ),
      );
    }
    final record = _accessTokens[accessToken];
    if (record == null) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.unauthenticated,
          message: 'Invalid access token.',
        ),
      );
    }
    if (record.expired) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.tokenExpired,
          message: 'Access token has expired.',
        ),
      );
    }
    final account = _accountsById[record.staffMemberId];
    if (account == null || !account.profile.isActive) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.staffDeactivated,
          message: 'This Staff Member account has been deactivated.',
        ),
      );
    }
    if (!account.profile.hasAnyRole(allowedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to perform this action.',
        ),
      );
    }
    return account;
  }

  AuthSession _issueSession(
    StaffMemberProfile profile, {
    required String familyId,
  }) {
    final nowUtc = DateTime.utc(2026, 12, 6, 16);
    final accessToken = 'fake-access-${++_tokenSequence}';
    final refreshToken = 'fake-refresh-${++_tokenSequence}';

    _accessTokens[accessToken] = _FakeAccessTokenRecord(
      staffMemberId: profile.id,
      token: accessToken,
    );
    _refreshTokens[refreshToken] = _FakeRefreshTokenRecord(
      familyId: familyId,
      staffMemberId: profile.id,
      token: refreshToken,
    );

    return AuthSession(
      accessToken: accessToken,
      accessTokenExpiresAtUtc: nowUtc.add(const Duration(minutes: 15)),
      refreshToken: refreshToken,
      refreshTokenExpiresAtUtc: nowUtc.add(const Duration(days: 30)),
      staffMember: profile,
    );
  }

  @override
  Future<KitchenHeroRealtimeSocket> connectRealtime({
    required String token,
  }) async {
    realtimeConnectCount += 1;
    if (failRealtimeConnect || failAuthWithNetworkError) {
      throw const ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Unable to reach Kitchen Hero real-time hub.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      _requireStationDeviceToken(token);
    } else {
      final record = _accessTokens[token];
      if (record == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid access token.',
          ),
        );
      }
      if (record.expired) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.tokenExpired,
            message: 'Access token has expired.',
          ),
        );
      }
      final account = _accountsById[record.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
    }

    final socket = FakeRealtimeSocket(
      token: token,
      onClosed: _activeRealtimeSockets.remove,
      respondToPings: respondToRealtimePings,
    );
    _activeRealtimeSockets.add(socket);
    return socket;
  }

  /// Drops all active fake WebSocket connections to simulate a transient
  /// network outage or server restart.
  void simulateRealtimeDisconnectAll() {
    final sockets = List<FakeRealtimeSocket>.of(_activeRealtimeSockets);
    for (final socket in sockets) {
      socket.simulateDrop();
    }
  }

  /// Broadcasts [event] to all active fake WebSocket sockets subscribed to
  /// `event.topic`.
  void broadcastRealtimeEvent(RealtimeEventEnvelope event) {
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (socket.subscribedTopics.contains(event.topic)) {
        socket.emitServerMessage(EventServerMessage(event: event));
      }
    }
  }

  /// Convenience helper creating and broadcasting a topic event using
  /// [fakeNowUtc].
  void broadcastTopicEvent({
    required EventTopic topic,
    required String eventType,
    required Map<String, Object?> payload,
  }) {
    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'evt-${++_eventSequence}',
        topic: topic,
        eventType: eventType,
        timestampUtc: fakeNowUtc,
        payload: payload,
      ),
    );
  }

  @override
  Future<MediaObjectSummary> uploadMedia({
    required String token,
    required MediaUploadRequest request,
    String? actingStaffToken,
    MediaImageCompressor? compressImage,
    MediaUploadProgressCallback? onProgress,
  }) async {
    onProgress?.call(0);
    final ({String staffMemberId, String? stationId}) attribution;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'A PIN-verified acting Staff Member is required for this '
                'Station action.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final actingAccount = _accountsById[actingRecord.staffMemberId];
      if (actingAccount == null || !actingAccount.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      attribution = (
        staffMemberId: actingAccount.profile.id,
        stationId: station.id,
      );
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      attribution = (
        staffMemberId: identity.staffMember.id,
        stationId: null,
      );
    }

    final prepared = (request.contentType.isImage && compressImage != null)
        ? await compressImage(request)
        : request;

    if (onUploadMediaHook != null) {
      await onUploadMediaHook!(prepared, onProgress);
    }

    if (prepared.bytes.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Media upload payload cannot be empty.',
        ),
      );
    }
    if (prepared.bytes.length > maxMediaUploadBytes) {
      throw ApiException(
        statusCode: 413,
        error: ApiError(
          code: ApiErrorCodes.payloadTooLarge,
          message: 'Media upload exceeds maximum allowed size of '
              '$maxMediaUploadBytes bytes.',
          details: <String, Object?>{
            mediaMaxBytesDetailKey: maxMediaUploadBytes,
            mediaReceivedBytesDetailKey: prepared.bytes.length,
          },
        ),
      );
    }

    final mediaId = 'media-${++_mediaSequence}';
    final summary = MediaObjectSummary(
      id: mediaId,
      storageKey: 'media/2026/12/09/$mediaId.'
          '${prepared.contentType.fileExtension}',
      contentType: prepared.contentType,
      byteSize: prepared.bytes.length,
      staffMemberId: attribution.staffMemberId,
      stationId: attribution.stationId,
      createdAtUtc: DateTime.utc(2026, 12, 9, 20, _mediaSequence),
      downloadUrl: mediaContentPath(mediaId),
    );
    _mediaById[mediaId] = _FakeMediaRecord(
      summary: summary,
      bytes: Uint8List.fromList(prepared.bytes),
    );
    onProgress?.call(1);
    return summary;
  }

  @override
  Future<MediaObjectSummary> fetchMediaMetadata({
    required String token,
    required String mediaId,
  }) async {
    await _requireAnyAuthenticatedToken(token);
    final record = _mediaById[mediaId];
    if (record == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    return record.summary;
  }

  @override
  Future<DownloadedMedia> downloadMedia({
    required String token,
    required String mediaId,
  }) async {
    await _requireAnyAuthenticatedToken(token);
    final record = _mediaById[mediaId];
    if (record == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    return DownloadedMedia(
      mediaId: mediaId,
      contentType: record.summary.contentType,
      bytes: Uint8List.fromList(record.bytes),
    );
  }

  Future<void> _requireAnyAuthenticatedToken(String token) async {
    if (token.startsWith(stationDeviceTokenPrefix)) {
      _requireStationDeviceToken(token);
    } else {
      await fetchCurrentIdentity(accessToken: token);
    }
  }

  @override
  void dispose() {
    disposed = true;
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      unawaited(socket.close());
    }
  }
}
