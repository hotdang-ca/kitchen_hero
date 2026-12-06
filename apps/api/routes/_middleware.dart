import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

Handler middleware(Handler handler) {
  return handler.use(apiMiddleware);
}
