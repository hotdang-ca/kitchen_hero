import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/routes/trip_routes.dart';

Future<Response> onRequest(
  RequestContext context,
  String id,
  String stopId,
) =>
    handleUpdateTripStop(context, id, stopId);
