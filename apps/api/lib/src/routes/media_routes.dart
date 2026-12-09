import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';

Future<Response> handleMediaUpload(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withActingStaff(context, (authenticatedContext, attribution) async {
    final dependencies = authenticatedContext.read<ApiDependencies>();
    final rawLength = authenticatedContext.request.headers['content-length'];
    final declaredLength =
        rawLength == null ? null : int.tryParse(rawLength.trim());

    final uploaded = await dependencies.mediaService.uploadMediaStream(
      attribution: attribution,
      rawContentType: authenticatedContext.request.headers['content-type'],
      declaredContentLength: declaredLength,
      byteStream: authenticatedContext.request.bytes(),
    );

    return Response.json(
      statusCode: HttpStatus.created,
      body: uploaded.toJson(),
    );
  });
}

Future<Response> handleMediaMetadata(
  RequestContext context,
  String mediaId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withAuthenticatedPrincipal(context, (authenticatedContext, _) async {
    final dependencies = authenticatedContext.read<ApiDependencies>();
    final metadata = await dependencies.mediaService.getMetadata(mediaId);
    return Response.json(body: metadata.toJson());
  });
}

Future<Response> handleMediaContent(
  RequestContext context,
  String mediaId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withAuthenticatedPrincipal(context, (authenticatedContext, _) async {
    final dependencies = authenticatedContext.read<ApiDependencies>();
    final downloaded = await dependencies.mediaService.openMediaStream(mediaId);
    return Response.stream(
      body: downloaded.byteStream,
      headers: <String, Object>{
        'content-type': downloaded.metadata.contentType.wireValue,
        'content-length': '${downloaded.metadata.byteSize}',
        'cache-control': 'private, no-store',
        'x-content-type-options': 'nosniff',
      },
    );
  });
}
