import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/routes/catering_order_routes.dart';

Future<Response> onRequest(RequestContext context, String id) {
  return handleRecordClientPickup(context, id);
}
