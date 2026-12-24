import 'dart:convert';
import 'dart:js_interop';

@JS('document')
external _JsDocument get _document;

extension type _JsDocument(JSObject _) implements JSObject {
  external _JsAnchorElement createElement(String tagName);
  external _JsNode? get body;
}

extension type _JsNode(JSObject _) implements JSObject {
  external void appendChild(_JsAnchorElement child);
  external void removeChild(_JsAnchorElement child);
}

extension type _JsAnchorElement(JSObject _) implements JSObject {
  external String get href;
  external set href(String value);
  external String get download;
  external set download(String value);
  external void click();
}

/// Triggers a browser file download for a UTF-8 CSV export on Flutter Web.
Future<String> saveCsvPlatform({
  required String filename,
  required String csvContent,
}) async {
  final encoded = base64Encode(utf8.encode(csvContent));
  final anchor = _document.createElement('a')
    ..href = 'data:text/csv;charset=utf-8;base64,$encoded'
    ..download = filename;
  final body = _document.body;
  body?.appendChild(anchor);
  anchor.click();
  body?.removeChild(anchor);
  return filename;
}
