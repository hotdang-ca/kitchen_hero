import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

final Uint8List _sampleInvoicePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF'),
);

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 17, 15),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _managerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Manager',
  email: 'manager@restaurant.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

Future<InMemorySessionStorage> _createLoggedInStorage(
  InMemoryKitchenHeroTransport transport, {
  required String email,
  required String password,
}) async {
  final session = await transport.loginIndividual(
    IndividualLoginRequest(email: email, password: password),
  );
  final storage = InMemorySessionStorage();
  await storage.writeSession(session);
  return storage;
}

void main() {
  group(
    'Manager Catering Order Entry, Invoice PDF, Pack List & Cancellation '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Manager creates a draft order, creates a scheduled order with '
        'invoice PDF, views generated Pack List & PDF preview, and cancels '
        'with a required reason',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          // Seed an active Menu Item with Pack Rules as Admin.
          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Bannock Taco Bar',
              defaultColdLeadMinutes: 90,
              defaultHotLeadMinutes: 45,
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Cutlery Sets',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.weightPerUnit,
                  weightPerUnit: 18,
                  unitLabel: 'g',
                  packNotes: 'Weigh on counter scale',
                ),
                PackRuleInput(
                  componentName: 'Serving Tongs',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.ratio,
                  quantity: 1,
                  ratioDivisor: 15,
                  unitLabel: 'tongs',
                ),
              ],
            ),
          );

          final managerStorage = await _createLoggedInStorage(
            transport,
            email: 'manager@restaurant.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
            mediaPicker: () async => MediaUploadRequest(
              bytes: _sampleInvoicePdfBytes,
              contentType: MediaContentType.pdf,
            ),
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // Open Manager Orders tab.
          await tester.tap(find.byKey(const Key('manager_admin_tab_orders')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('manager_orders_tab_view')),
            findsOneWidget,
          );
          expect(find.text('Catering Orders'), findsOneWidget);

          // 1. Create a Draft order (Pickup).
          await tester.tap(find.byKey(const Key('orders_new_order_button')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('catering_order_form_dialog')),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('order_client_name_field')),
            'Tentative Quote Co.',
          );
          await tester.tap(
            find.byKey(const Key('order_fulfillment_type_dropdown')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Pickup').last);
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('order_save_draft_button')));
          await tester.pumpAndSettle();

          expect(find.textContaining('Tentative Quote Co.'), findsOneWidget);
          expect(find.text('Draft'), findsOneWidget);

          // 2. Create a Scheduled delivery order with invoice PDF & 25 guests.
          await tester.tap(find.byKey(const Key('orders_new_order_button')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('order_client_name_field')),
            'Assembly of Manitoba Chiefs',
          );
          await tester.enterText(
            find.byKey(const Key('order_delivery_address_field')),
            '200-275 Portage Ave, Winnipeg, MB',
          );
          await tester.enterText(
            find.byKey(const Key('order_external_invoice_ref_field')),
            'INV-4410',
          );
          await tester.enterText(
            find.byKey(const Key('order_dietary_tags_field')),
            'Nut-Free, Gluten-Free',
          );
          await tester.enterText(
            find.byKey(const Key('order_line_quantity_0')),
            '25',
          );

          // Attach Invoice PDF through authorized media pipeline.
          await tester.ensureVisible(
            find.byKey(const Key('order_upload_invoice_pdf_button')),
          );
          await tester.tap(
            find.byKey(const Key('order_upload_invoice_pdf_button')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('order_attached_pdf_chip')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('order_publish_button')));
          await tester.pumpAndSettle();

          // Order appears in the Orders list with Invoice PDF badge.
          expect(
            find.textContaining('Assembly of Manitoba Chiefs'),
            findsOneWidget,
          );
          expect(find.text('Invoice PDF'), findsOneWidget);

          // 3. Open order detail -> inspect generated Pack List & PDF preview.
          await tester.tap(
            find.textContaining('Assembly of Manitoba Chiefs'),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('catering_order_detail_dialog')),
            findsOneWidget,
          );
          expect(find.text('Generated Pack List (2)'), findsOneWidget);
          expect(find.text('Cutlery Sets — 450g'), findsOneWidget);
          expect(find.text('Serving Tongs — 2 tongs'), findsOneWidget);

          // Preview/download attached Invoice PDF.
          await tester.tap(
            find.byKey(const Key('order_detail_preview_pdf_button')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('order_detail_pdf_preview_status')),
            findsOneWidget,
          );

          // 4. Cancel the order -> empty reason rejected, valid reason cancels.
          await tester.tap(find.byKey(const Key('order_detail_cancel_button')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('cancel_order_reason_dialog')),
            findsOneWidget,
          );

          await tester.tap(
            find.byKey(const Key('confirm_cancel_order_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Cancellation reason is required.'), findsOneWidget);

          await tester.enterText(
            find.byKey(const Key('cancel_order_reason_field')),
            'Event postponed by client.',
          );
          await tester.tap(
            find.byKey(const Key('confirm_cancel_order_button')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('order_detail_cancellation_banner')),
            findsOneWidget,
          );
          expect(
            find.textContaining('Event postponed by client.'),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('order_detail_close_button')));
          await tester.pumpAndSettle();
          expect(find.text('Cancelled'), findsOneWidget);
        },
      );
    },
  );
}
