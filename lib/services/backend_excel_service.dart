import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';

class BackendExcelExportResult {
  const BackendExcelExportResult({
    required this.bytes,
    required this.filename,
    this.exportToken,
    this.serverTimestamp,
  });

  final Uint8List bytes;
  final String filename;
  final String? exportToken;
  final String? serverTimestamp;
}

class BackendSavedColumn {
  const BackendSavedColumn({
    required this.sheet,
    required this.column,
    required this.teacher,
    required this.date,
    required this.status,
    required this.totalRawScore,
  });

  final String sheet;
  final String column;
  final String teacher;
  final String date;
  final String status; // 'assessed' | 'absent_nil' | 'missed_nil' | 'unlocked_saved'
  final double totalRawScore;

  bool get isMissedNil => status == 'absent_nil' || status == 'missed_nil';
  bool get isAbsentNil => status == 'absent_nil' || status == 'missed_nil';
  bool get isUnlockedSaved => status == 'unlocked_saved';

  factory BackendSavedColumn.fromJson(Map<String, dynamic> json) =>
      BackendSavedColumn(
        sheet: (json['sheet'] ?? '').toString(),
        column: (json['column'] ?? '').toString(),
        teacher: (json['teacher'] ?? '').toString(),
        date: (json['date'] ?? '').toString(),
        status: (json['status'] ?? 'assessed').toString(),
        totalRawScore: (json['totalRawScore'] as num?)?.toDouble() ?? 0.0,
      );
}

class BackendSkippedColumn {
  const BackendSkippedColumn({
    required this.sheet,
    required this.column,
    required this.teacher,
    required this.reason,
  });

  final String sheet;
  final String column;
  final String teacher;
  final String reason;

  factory BackendSkippedColumn.fromJson(Map<String, dynamic> json) =>
      BackendSkippedColumn(
        sheet: (json['sheet'] ?? '').toString(),
        column: (json['column'] ?? '').toString(),
        teacher: (json['teacher'] ?? '').toString(),
        reason: (json['reason'] ?? '').toString(),
      );
}

class BackendBlockedColumn {
  const BackendBlockedColumn({
    required this.sheet,
    required this.column,
    required this.reason,
  });

  final String sheet;
  final String column;
  final String reason;

  factory BackendBlockedColumn.fromJson(Map<String, dynamic> json) =>
      BackendBlockedColumn(
        sheet: (json['sheet'] ?? '').toString(),
        column: (json['column'] ?? '').toString(),
        reason: (json['reason'] ?? '').toString(),
      );
}

class BackendManualReviewColumn {
  const BackendManualReviewColumn({
    required this.sheet,
    required this.column,
    required this.teacher,
    required this.date,
  });

  final String sheet;
  final String column;
  final String teacher;
  final String date;

  factory BackendManualReviewColumn.fromJson(Map<String, dynamic> json) =>
      BackendManualReviewColumn(
        sheet: (json['sheet'] ?? '').toString(),
        column: (json['column'] ?? '').toString(),
        teacher: (json['teacher'] ?? '').toString(),
        date: (json['date'] ?? '').toString(),
      );
}

class BackendExcelImportSummary {
  const BackendExcelImportSummary({
    required this.detectedWeek,
    required this.termTitle,
    required this.serverTimestamp,
    required this.savedColumns,
    required this.skippedColumns,
    required this.blockedColumns,
    required this.manualReviewColumns,
    required this.savedCount,
    required this.missedCount,
    required this.manualReviewCount,
    required this.skippedCount,
    required this.blockedCount,
  });

  final int detectedWeek;
  final String termTitle;
  final String serverTimestamp;
  final List<BackendSavedColumn> savedColumns;
  final List<BackendSkippedColumn> skippedColumns;
  final List<BackendBlockedColumn> blockedColumns;
  final List<BackendManualReviewColumn> manualReviewColumns;
  final int savedCount;
  final int missedCount;
  final int manualReviewCount;
  final int skippedCount;
  final int blockedCount;

  bool get hasSavedAny => savedCount > 0 || manualReviewCount > 0;
  bool get hasBlocked => blockedColumns.isNotEmpty;

  factory BackendExcelImportSummary.fromJson(Map<String, dynamic> json) {
    List<T> parseList<T>(
      dynamic raw,
      T Function(Map<String, dynamic>) mapper,
    ) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => mapper(Map<String, dynamic>.from(e)))
          .toList();
    }

    final saved = parseList(json['savedColumns'], BackendSavedColumn.fromJson);
    final skipped =
        parseList(json['skippedColumns'], BackendSkippedColumn.fromJson);
    final blocked =
        parseList(json['blockedColumns'], BackendBlockedColumn.fromJson);
    final manual = parseList(
      json['manualReviewColumns'],
      BackendManualReviewColumn.fromJson,
    );

    return BackendExcelImportSummary(
      detectedWeek: (json['detectedWeek'] as num?)?.toInt() ?? 0,
      termTitle: (json['termTitle'] ?? '').toString(),
      serverTimestamp: (json['serverTimestamp'] ?? '').toString(),
      savedColumns: saved,
      skippedColumns: skipped,
      blockedColumns: blocked,
      manualReviewColumns: manual,
      savedCount: (json['savedCount'] as num?)?.toInt() ?? saved.length,
      missedCount: (json['missedCount'] as num?)?.toInt() ??
          saved.where((c) => c.isMissedNil).length,
      manualReviewCount:
          (json['manualReviewCount'] as num?)?.toInt() ?? manual.length,
      skippedCount: (json['skippedCount'] as num?)?.toInt() ?? skipped.length,
      blockedCount: (json['blockedCount'] as num?)?.toInt() ?? blocked.length,
    );
  }
}

/// Calls the server-side Supabase Edge Functions (`export-assessment-sheet` and
/// `import-assessment-sheet`) so server time, cell locking, sheet password
/// protection, formula preservation, and unlock enforcement live strictly on
/// the backend.
class BackendExcelService {
  BackendExcelService({SupabaseClient? client}) : _clientOverride = client;

  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

  Future<BackendExcelExportResult> exportAssessmentSheet({
    required Uint8List templateBytes,
    required int weekNumber,
    required String fallbackFilename,
    String? targetOfficerId,
    String? termTitle,
  }) async {
    final accessToken = _client.auth.currentSession?.accessToken;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Your session has expired. Please sign in again.');
    }

    final uri = Uri.parse(
      '${SupabaseConfig.url}/functions/v1/export-assessment-sheet',
    );
    final payload = <String, dynamic>{
      'template_base64': base64Encode(templateBytes),
      'week_number': weekNumber,
      if (targetOfficerId != null && targetOfficerId.trim().isNotEmpty)
        'target_officer_id': targetOfficerId.trim(),
      if (termTitle != null && termTitle.trim().isNotEmpty)
        'term_title': termTitle.trim(),
    };

    try {
      // Use package:http directly so binary .xlsx responses with
      // `application/vnd.openxmlformats-officedocument.spreadsheetml.sheet`
      // are returned as raw bytes instead of being UTF-8 decoded by
      // functions_client (which corrupts/throws on Excel ZIP bytes).
      final res = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'apikey': SupabaseConfig.publishableKey,
          'Authorization': 'Bearer $accessToken',
        },
        body: jsonEncode(payload),
      );

      final contentType = (res.headers['content-type'] ?? '')
          .split(';')
          .first
          .trim()
          .toLowerCase();
      final exportToken = res.headers['x-export-token'];
      final serverTimestamp = res.headers['x-server-timestamp'];
      final headerFilename = _extractFilename(res.headers);

      if (res.statusCode < 200 || res.statusCode >= 300) {
        String errMsg = 'Backend Excel service error (HTTP ${res.statusCode}).';
        try {
          final text = utf8.decode(res.bodyBytes);
          if (text.trim().isNotEmpty) {
            final decoded = jsonDecode(text);
            if (decoded is Map &&
                decoded['error']?.toString().trim().isNotEmpty == true) {
              errMsg = decoded['error'].toString().trim();
            } else {
              errMsg = text.trim();
            }
          }
        } catch (_) {}
        throw Exception(errMsg);
      }

      if (contentType == 'application/json') {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final err = map['error']?.toString();
          if (err != null && err.trim().isNotEmpty) {
            throw Exception(err.trim());
          }
          final b64 = map['file_base64']?.toString();
          if (b64 != null && b64.isNotEmpty) {
            return BackendExcelExportResult(
              bytes: base64Decode(b64),
              filename: (map['filename']?.toString().trim().isNotEmpty == true)
                  ? map['filename'].toString().trim()
                  : (headerFilename ?? fallbackFilename),
              exportToken: map['export_token']?.toString() ?? exportToken,
              serverTimestamp:
                  map['server_timestamp']?.toString() ?? serverTimestamp,
            );
          }
        }
        throw Exception('Unexpected JSON response from export-assessment-sheet.');
      }

      final bytes = res.bodyBytes;
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        // Not a valid ZIP/XLSX payload — try reading text error if any.
        String hint = '';
        try {
          hint = utf8.decode(bytes).trim();
        } catch (_) {}
        throw Exception(
          hint.isNotEmpty
              ? hint
              : 'Server returned an invalid assessment workbook.',
        );
      }

      return BackendExcelExportResult(
        bytes: bytes,
        filename: headerFilename ?? fallbackFilename,
        exportToken: exportToken,
        serverTimestamp: serverTimestamp,
      );
    } on Exception {
      rethrow;
    } catch (e) {
      throw Exception('Failed to download assessment sheet: $e');
    }
  }

  String? _extractFilename(Map<String, String> headers) {
    final direct = headers['x-export-filename']?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final disp = headers['content-disposition'] ?? '';
    final match = RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
        .firstMatch(disp);
    final extracted = match?.group(1)?.trim();
    return (extracted != null && extracted.isNotEmpty) ? extracted : null;
  }

  Future<BackendExcelImportSummary> importAssessmentSheet({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    try {
      final res = await _client.functions.invoke(
        'import-assessment-sheet',
        body: {
          'file_base64': base64Encode(fileBytes),
          'file_name': fileName,
        },
      );
      final data = res.data;
      Map<String, dynamic> map;
      if (data is Map) {
        map = Map<String, dynamic>.from(data);
      } else if (data is String && data.trim().isNotEmpty) {
        final decoded = jsonDecode(data);
        if (decoded is! Map) {
          throw Exception('Invalid JSON returned from import-assessment-sheet.');
        }
        map = Map<String, dynamic>.from(decoded);
      } else if (data is Uint8List) {
        final decoded = jsonDecode(utf8.decode(data));
        map = Map<String, dynamic>.from(decoded as Map);
      } else {
        throw Exception('Empty response returned from import-assessment-sheet.');
      }

      if (map['error'] != null && map['error'].toString().trim().isNotEmpty) {
        throw Exception(map['error'].toString().trim());
      }
      return BackendExcelImportSummary.fromJson(map);
    } on FunctionException catch (e) {
      throw Exception(_extractFunctionError(e));
    }
  }

  String _extractFunctionError(FunctionException e) {
    final details = e.details;
    if (details is Map && details['error'] != null) {
      return details['error'].toString();
    }
    if (details is String && details.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(details);
        if (decoded is Map && decoded['error'] != null) {
          return decoded['error'].toString();
        }
      } catch (_) {}
      return details.trim();
    }
    return e.reasonPhrase ?? 'Backend Excel service error (HTTP ${e.status}).';
  }
}
