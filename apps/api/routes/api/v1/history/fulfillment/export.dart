import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/routes/history_routes.dart';

Future<Response> onRequest(RequestContext context) =>
    handleFulfillmentHistoryExport(context);
