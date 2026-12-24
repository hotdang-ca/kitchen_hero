import 'package:kitchen_hero_app/src/history/csv_file_saver_io.dart'
    if (dart.library.js_interop) 'package:kitchen_hero_app/src/history/csv_file_saver_web.dart'
    as platform_saver;
import 'package:material_ui/material_ui.dart';

/// Platform seam for saving or downloading server-generated UTF-8 CSV exports
/// across Web browsers and native/desktop targets.
// ignore: one_member_abstracts
abstract interface class CsvFileSaver {
  /// Saves or triggers a download for [csvContent] under [filename] and
  /// returns a user-facing location/summary string.
  Future<String> saveCsv({
    required String filename,
    required String csvContent,
  });
}

/// Default cross-platform [CsvFileSaver] delegating to browser download on Web
/// and local file write on IO targets.
class PlatformCsvFileSaver implements CsvFileSaver {
  const PlatformCsvFileSaver();

  @override
  Future<String> saveCsv({
    required String filename,
    required String csvContent,
  }) {
    return platform_saver.saveCsvPlatform(
      filename: filename,
      csvContent: csvContent,
    );
  }
}

/// In-memory [CsvFileSaver] fake for Seam 2 Flutter widget and flow tests.
class RecordingCsvFileSaver implements CsvFileSaver {
  final List<({String filename, String csvContent})> savedExports =
      <({String filename, String csvContent})>[];

  @override
  Future<String> saveCsv({
    required String filename,
    required String csvContent,
  }) async {
    savedExports.add((filename: filename, csvContent: csvContent));
    return filename;
  }
}

/// Shell-level scope exposing the active [CsvFileSaver] to the **History** tab.
class CsvFileSaverScope extends InheritedWidget {
  const CsvFileSaverScope({
    required this.csvFileSaver,
    required super.child,
    super.key,
  });

  final CsvFileSaver csvFileSaver;

  static CsvFileSaver maybeOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<CsvFileSaverScope>()
            ?.csvFileSaver ??
        const PlatformCsvFileSaver();
  }

  @override
  bool updateShouldNotify(covariant CsvFileSaverScope oldWidget) {
    return oldWidget.csvFileSaver != csvFileSaver;
  }
}
