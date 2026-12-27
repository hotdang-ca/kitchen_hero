import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

final Uint8List _validPngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

final Uint8List _samplePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj <<>> endobj\n%%EOF\n'),
);

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 27, 14),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin, StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _samCook = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Cook',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Maya Driver',
  email: 'maya@restaurant.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

class _SpyMediaPickerAdapter implements MediaPickerAdapter {
  _SpyMediaPickerAdapter(this._response);

  final MediaUploadRequest _response;
  final List<MediaPickKind> requestedKinds = <MediaPickKind>[];

  @override
  Future<MediaUploadRequest?> pickMedia({
    required BuildContext context,
    required MediaPickKind kind,
  }) async {
    requestedKinds.add(kind);
    return _response;
  }
}

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin_key_$digit')));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Ticket 06: Real picker, compression, upload progress & error recovery '
    'across all 4 media surfaces (Seam 2)',
    () {
      testWidgets(
        'Surface 1 (Checklist Run item photos): invokes image picker + '
        'compressor, renders determinate & indeterminate progress, and '
        'recovers via glove-friendly Retry',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final station = await transport.createStation(
            accessToken: adminSession.accessToken,
            request: const CreateStationRequest(
              name: 'Main Kitchen',
              defaultView: StationDefaultView.kitchen,
            ),
          );
          final code = await transport.generateStationPairingCode(
            accessToken: adminSession.accessToken,
            stationId: station.id,
          );
          final stationSession = await transport.pairStation(
            PairStationRequest(pairingCode: code.pairingCode),
          );
          final tabletStorage = InMemorySessionStorage();
          await tabletStorage.writeStationSession(stationSession);

          final template = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Opening Kitchen Checks',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Verify walk-in cooler',
                  itemType: ChecklistItemType.checkbox,
                  photoRequirement: ChecklistPhotoRequirement.required,
                ),
              ],
            ),
          );
          final run = transport.seedChecklistRun(
            template: template,
            dueAtUtc: DateTime.utc(2026, 12, 27, 16),
          );
          final photoItem = run.items.first;

          final pickerSpy = _SpyMediaPickerAdapter(
            MediaUploadRequest(
              bytes: _validPngBytes,
              contentType: MediaContentType.png,
            ),
          );
          var compressionCalls = 0;

          final firstAttemptGate = Completer<void>();
          final retryAttemptGate = Completer<void>();
          var uploadAttempt = 0;
          transport.onUploadMediaHook = (prepared, onProgress) async {
            uploadAttempt += 1;
            if (uploadAttempt == 1) {
              onProgress?.call(0.45);
              await firstAttemptGate.future;
              throw const ApiException(
                statusCode: 0,
                error: ApiError(
                  code: ApiErrorCodes.networkError,
                  message: 'Network dropped.',
                ),
              );
            }
            onProgress?.call(indeterminateUploadProgress);
            await retryAttemptGate.future;
          };

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
            mediaPickerAdapter: pickerSpy,
            imageCompressor: (input) async {
              compressionCalls += 1;
              return input;
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // PIN verify as Sam Cook.
          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');

          // Open the Checklist Run.
          await tester.tap(find.text('Opening Kitchen Checks'));
          await tester.pumpAndSettle();

          // Tap Add Photo -> first attempt pauses at 45% determinate progress.
          final addPhotoBtn = find.byKey(
            Key('item_add_photo_button_${photoItem.id}'),
          );
          await tester.ensureVisible(addPhotoBtn);
          await tester.tap(addPhotoBtn);
          await tester.pump();
          await tester.pump();

          expect(
            pickerSpy.requestedKinds,
            equals(<MediaPickKind>[MediaPickKind.image]),
          );
          expect(compressionCalls, 1);

          final determinateBar = tester.widget<LinearProgressIndicator>(
            find.byKey(Key('item_photo_progress_bar_${photoItem.id}')),
          );
          expect(determinateBar.value, closeTo(0.45, 0.001));
          expect(find.text('Uploading photo 45%'), findsOneWidget);

          // Fail first attempt -> offline error banner + glove-friendly Retry.
          firstAttemptGate.complete();
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('item_photo_error_${photoItem.id}')),
            findsOneWidget,
          );
          expect(
            find.textContaining('You are offline'),
            findsOneWidget,
          );
          expectGloveFriendlyTargets(
            tester,
            find.byKey(Key('item_photo_error_${photoItem.id}')),
          );
          final retryBtn = find.byKey(
            Key('item_photo_retry_button_${photoItem.id}'),
          );
          expect(retryBtn, findsOneWidget);

          // Tap Retry -> indeterminate fallback while uploading, then succeeds.
          await tester.tap(retryBtn);
          await tester.pump();
          await tester.pump();

          final indeterminateBar = tester.widget<LinearProgressIndicator>(
            find.byKey(Key('item_photo_progress_bar_${photoItem.id}')),
          );
          expect(indeterminateBar.value, isNull);
          expect(find.text('Uploading photo...'), findsOneWidget);

          retryAttemptGate.complete();
          await tester.pumpAndSettle();

          expect(compressionCalls, 2);
          expect(find.text('Photos (1 / 10)'), findsOneWidget);
        },
      );

      testWidgets(
        'Surface 2 (Catering Order invoice PDF): invokes PDF picker, bypasses '
        'image compressor, renders live progress, and recovers via Retry',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Sandwich Platter',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Sandwich tray',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'tray',
                ),
              ],
            ),
          );

          final storage = InMemorySessionStorage();
          await storage.writeSession(adminSession);

          final pickerSpy = _SpyMediaPickerAdapter(
            MediaUploadRequest(
              bytes: _samplePdfBytes,
              contentType: MediaContentType.pdf,
            ),
          );
          var compressionCalls = 0;

          final firstAttemptGate = Completer<void>();
          var uploadAttempt = 0;
          transport.onUploadMediaHook = (prepared, onProgress) async {
            uploadAttempt += 1;
            if (uploadAttempt == 1) {
              onProgress?.call(0.6);
              await firstAttemptGate.future;
              throw const ApiException(
                statusCode: 503,
                error: ApiError(
                  code: ApiErrorCodes.internalError,
                  message: 'Object storage temporarily unavailable.',
                ),
              );
            }
          };

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
            mediaPickerAdapter: pickerSpy,
            imageCompressor: (input) async {
              compressionCalls += 1;
              return input;
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          await tapManagerAdminTab(tester, ManagerAdminTab.orders);
          await tester.tap(find.byKey(const Key('orders_new_order_button')));
          await tester.pumpAndSettle();

          final uploadPdfBtn = find.byKey(
            const Key('order_upload_invoice_pdf_button'),
          );
          await tester.ensureVisible(uploadPdfBtn);
          await tester.tap(uploadPdfBtn);
          await tester.pump();
          await tester.pump();

          expect(
            pickerSpy.requestedKinds,
            equals(<MediaPickKind>[MediaPickKind.pdf]),
          );
          expect(compressionCalls, 0);

          final progressBar = tester.widget<LinearProgressIndicator>(
            find.byKey(const Key('order_invoice_pdf_progress_bar')),
          );
          expect(progressBar.value, closeTo(0.6, 0.001));
          expect(find.text('Uploading PDF 60%'), findsOneWidget);

          firstAttemptGate.complete();
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('order_invoice_pdf_error')),
            findsOneWidget,
          );
          expect(
            find.textContaining('Object storage temporarily unavailable'),
            findsOneWidget,
          );

          await tester.tap(
            find.byKey(const Key('order_invoice_pdf_retry_button')),
          );
          await tester.pumpAndSettle();

          expect(compressionCalls, 0);
          expect(
            find.byKey(const Key('order_attached_pdf_chip')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'Surface 3 (Condition Report photo): invokes image picker + '
        'compressor, renders live progress, and recovers via Retry',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          await transport.createVehicle(
            accessToken: adminSession.accessToken,
            request: const CreateVehicleRequest(
              name: 'Catering Van 1',
              licensePlate: 'KH-101',
              currentOdometer: 12000,
            ),
          );

          final storage = InMemorySessionStorage();
          await storage.writeSession(adminSession);

          final pickerSpy = _SpyMediaPickerAdapter(
            MediaUploadRequest(
              bytes: _validPngBytes,
              contentType: MediaContentType.png,
            ),
          );
          var compressionCalls = 0;

          final firstAttemptGate = Completer<void>();
          var uploadAttempt = 0;
          transport.onUploadMediaHook = (prepared, onProgress) async {
            uploadAttempt += 1;
            if (uploadAttempt == 1) {
              onProgress?.call(0.35);
              await firstAttemptGate.future;
              throw const ApiException(
                statusCode: 0,
                error: ApiError(
                  code: ApiErrorCodes.networkError,
                  message: 'Offline',
                ),
              );
            }
          };

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
            mediaPickerAdapter: pickerSpy,
            imageCompressor: (input) async {
              compressionCalls += 1;
              return input;
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          await tapManagerAdminTab(tester, ManagerAdminTab.fleet);
          await tester.tap(
            find.byKey(const Key('fleet_report_vehicle_issue_button')),
          );
          await tester.pumpAndSettle();

          final attachBtn = find.byKey(
            const Key('condition_report_attach_photo_button'),
          );
          await tester.ensureVisible(attachBtn);
          await tester.tap(attachBtn);
          await tester.pump();
          await tester.pump();

          expect(
            pickerSpy.requestedKinds,
            equals(<MediaPickKind>[MediaPickKind.image]),
          );
          expect(compressionCalls, 1);

          final progressBar = tester.widget<LinearProgressIndicator>(
            find.byKey(const Key('condition_report_photo_progress_bar')),
          );
          expect(progressBar.value, closeTo(0.35, 0.001));
          expect(find.text('Uploading photo 35%'), findsOneWidget);

          firstAttemptGate.complete();
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('condition_report_photo_error')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const Key('condition_report_photo_retry_button')),
          );
          await tester.pumpAndSettle();

          expect(compressionCalls, 2);
          expect(find.textContaining('Photo attached'), findsOneWidget);
        },
      );

      testWidgets(
        'Surface 4 (Trip Stop delivery proof photo): invokes image picker + '
        'compressor, renders live progress, and recovers via Retry',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_driverStaff, password: 'driver-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final driverSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'maya@restaurant.local',
              password: 'driver-password',
            ),
          );

          final vehicle = await transport.createVehicle(
            accessToken: adminSession.accessToken,
            request: const CreateVehicleRequest(
              name: 'Catering Van 1',
              licensePlate: 'KH-101',
              currentOdometer: 12000,
            ),
          );
          final menuItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Lunch Box',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Lunch box',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'tray',
                ),
              ],
            ),
          );
          final created = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Riverbend Clinic',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '100 Main St',
              handoffAtUtc: DateTime.utc(2026, 12, 27, 17),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
              ],
            ),
          );
          for (final item in created.packItems) {
            await transport.resolvePackItem(
              token: adminSession.accessToken,
              orderId: created.order.id,
              packItemId: item.id,
              request: const ResolvePackItemRequest(
                status: PackItemStatus.packed,
              ),
            );
          }
          await transport.markOrderPacked(
            token: adminSession.accessToken,
            orderId: created.order.id,
            request: const MarkOrderPackedRequest(containerCount: 2),
          );

          final trip = await transport.startDeliveryTrip(
            accessToken: driverSession.accessToken,
            request: StartDeliveryTripRequest(
              vehicleId: vehicle.id,
              stops: <TripStopInput>[
                TripStopInput(
                  destinationLabel: 'Riverbend Clinic',
                  address: '100 Main St',
                  cateringOrderIds: <String>[created.order.id],
                ),
              ],
              startOdometer: 12000,
              conditionCheck: const TripConditionCheckInput.passed(),
              orderLoads: <DriverOrderLoadInput>[
                DriverOrderLoadInput(
                  cateringOrderId: created.order.id,
                  actualContainerCount: 2,
                ),
              ],
            ),
          );
          final stop = trip.stops.first;
          await transport.updateTripStop(
            accessToken: driverSession.accessToken,
            tripId: trip.id,
            stopId: stop.id,
            request: const UpdateTripStopRequest(
              stage: TripStopStage.arrived,
              arrivalOdometer: 12015,
            ),
          );

          final storage = InMemorySessionStorage();
          await storage.writeSession(driverSession);

          final pickerSpy = _SpyMediaPickerAdapter(
            MediaUploadRequest(
              bytes: _validPngBytes,
              contentType: MediaContentType.png,
            ),
          );
          var compressionCalls = 0;

          final firstAttemptGate = Completer<void>();
          var uploadAttempt = 0;
          transport.onUploadMediaHook = (prepared, onProgress) async {
            uploadAttempt += 1;
            if (uploadAttempt == 1) {
              onProgress?.call(0.75);
              await firstAttemptGate.future;
              throw const ApiException(
                statusCode: 500,
                error: ApiError(
                  code: ApiErrorCodes.internalError,
                  message: 'Upload interrupted.',
                ),
              );
            }
          };

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
            mediaPickerAdapter: pickerSpy,
            imageCompressor: (input) async {
              compressionCalls += 1;
              return input;
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          final completeStopBtn = find.byKey(
            Key('stop_complete_button_${stop.id}'),
          );
          await tester.ensureVisible(completeStopBtn);
          await tester.tap(completeStopBtn);
          await tester.pumpAndSettle();

          final photoBtn = find.byKey(const Key('stop_delivery_photo_button'));
          await tester.ensureVisible(photoBtn);
          await tester.tap(photoBtn);
          await tester.pump();
          await tester.pump();

          expect(
            pickerSpy.requestedKinds,
            equals(<MediaPickKind>[MediaPickKind.image]),
          );
          expect(compressionCalls, 1);

          final progressBar = tester.widget<LinearProgressIndicator>(
            find.byKey(const Key('stop_delivery_photo_progress_bar')),
          );
          expect(progressBar.value, closeTo(0.75, 0.001));
          expect(find.text('Uploading photo 75%'), findsOneWidget);

          firstAttemptGate.complete();
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('stop_delivery_photo_error')),
            findsOneWidget,
          );
          expect(find.textContaining('Upload interrupted'), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('stop_delivery_photo_retry_button')),
          );
          await tester.pumpAndSettle();

          expect(compressionCalls, 2);
          expect(find.text('Delivery photo attached'), findsOneWidget);
        },
      );
    },
  );
}
