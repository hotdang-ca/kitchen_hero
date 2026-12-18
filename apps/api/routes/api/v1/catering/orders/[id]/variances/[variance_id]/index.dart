import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

Future<Response> onRequest(
  RequestContext context,
  String id,
  String varianceId,
) {
  return handleCateringOrderVarianceById(context, id, varianceId);
}
