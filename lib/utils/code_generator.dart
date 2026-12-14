import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RecordMap = Map<String, dynamic>;

String formatRm(num? value) {
  final num safeVal = value ?? 0;
  final formatted = NumberFormat('#,##0.00', 'en_US').format(safeVal);
  return 'RM $formatted';
}

class CodeGenerator {
  static final _supabase = Supabase.instance.client;

  static Future<String> _fetchNext({
    required String rpcName,
    required String table,
    required String column,
    required String prefix,
  }) async {
    final year = DateTime.now().year.toString();
    try {
      final res = await _supabase.rpc(rpcName);
      if (res != null && res.toString().trim().isNotEmpty) {
        return res.toString().trim();
      }
    } catch (_) {}

    try {
      final rows = await _supabase.from(table).select(column);
      final regex = RegExp('^$prefix-$year-([0-9]{1,4})\$');
      int maxNum = 0;
      for (final row in rows) {
        final val = (row[column] ?? '').toString().trim();
        final match = regex.firstMatch(val);
        if (match != null) {
          final parsed = int.tryParse(match.group(1) ?? '0') ?? 0;
          if (parsed > maxNum) maxNum = parsed;
        }
      }
      return '$prefix-$year-${(maxNum + 1).toString().padLeft(3, '0')}';
    } catch (_) {
      return '$prefix-$year-001';
    }
  }

  static Future<String> nextProjectCode() => _fetchNext(
        rpcName: 'generate_project_code',
        table: 'projects',
        column: 'project_code',
        prefix: 'PRJ',
      );

  static Future<String> nextReqNumber() => _fetchNext(
        rpcName: 'generate_req_number',
        table: 'payments',
        column: 'payment_ref',
        prefix: 'REQ',
      );

  static Future<String> nextPoNumber() => _fetchNext(
        rpcName: 'generate_po_number',
        table: 'payments',
        column: 'po_number',
        prefix: 'PO',
      );

  static Future<String> nextPvNumber() => _fetchNext(
        rpcName: 'generate_pv_number',
        table: 'payments',
        column: 'pv_number',
        prefix: 'PV',
      );

  static String sanitizeFileName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'document.pdf' : cleaned;
  }
}