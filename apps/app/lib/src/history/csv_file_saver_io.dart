import 'dart:io';

/// Saves a UTF-8 CSV export into the system temporary directory on native and
/// desktop platforms and returns the written file path.
Future<String> saveCsvPlatform({
  required String filename,
  required String csvContent,
}) async {
  final safeName = filename.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
  final file = File('${Directory.systemTemp.path}/$safeName');
  await file.writeAsString(csvContent);
  return file.path;
}
