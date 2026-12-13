import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

Future<Response> onRequest(
  RequestContext context,
  String id,
  String itemId,
  String photoId,
) {
  return handleChecklistRunItemPhotoById(context, id, itemId, photoId);
}
