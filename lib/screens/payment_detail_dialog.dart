import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RecordMap = Map<String, dynamic>;

class PaymentDetailDialog extends StatefulWidget {
  final RecordMap payment;
  final RecordMap currentUserProfile;
  final VoidCallback onUpdated;

  const PaymentDetailDialog({
    super.key,
    required this.payment,
    required this.currentUserProfile,
    required this.onUpdated,
  });

  @override
  State<PaymentDetailDialog> createState() => _PaymentDetailDialogState();
}

class _PaymentDetailDialogState extends State<PaymentDetailDialog> {
  final _supabase = Supabase.instance.client;
  final _currencyFormat = NumberFormat.currency(locale: 'en_MY', symbol: 'RM ');

  late RecordMap _payment;
  List<RecordMap> _documents = [];
  List<RecordMap> _auditLogs = [];

  String _selectedDocType = 'Quotation';
  bool _isUploading = false;
  bool _isProcessing = false;
  bool _isLoadingLogs = true;

  final _controlRemarksCtrl = TextEditingController();
  bool _matchPo = false;
  bool _matchDo = false;
  bool _matchInvoice = false;

  final List<String> _docTypes = [
    'Quotation',
    'Purchase Order (PO)',
    'Delivery Order (DO)',
    'Invoice',
    'Official Receipt',
    'Proof of Payment',
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => widget.currentUserProfile['id'] ?? '';
  String get _userName => widget.currentUserProfile['full_name'] ?? 'Staff';

  @override
  void initState() {
    super.initState();
    _payment = RecordMap.from(widget.payment);
    _documents = List<RecordMap>.from(_payment['payment_documents'] ?? []);
    _matchPo = _payment['match_po'] == true;
    _matchDo = _payment['match_do'] == true;
    _matchInvoice = _payment['match_invoice'] == true;

    final status = _payment['status'] ?? 'Pending PO Approval';
    if (status == 'PO Approved') {
      _selectedDocType = 'Delivery Order (DO)';
    } else if (status == 'Pending Accountant Verification') {
      _selectedDocType = 'Proof of Payment';
    }

    _fetchDetailsAndLogs();
  }

  @override
  void dispose() {
    _controlRemarksCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchDetailsAndLogs() async {
    try {
      final freshPayment = await _supabase
          .from('payments')
          .select(
              '*, projects(id, project_code, project_name), payment_documents(id, doc_type, file_name, file_url, uploaded_at)')
          .eq('id', _payment['id'])
          .single();

      final logsRes = await _supabase
          .from('audit_logs')
          .select()
          .eq('payment_id', _payment['id'])
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _payment = RecordMap.from(freshPayment);
          _documents =
              List<RecordMap>.from(freshPayment['payment_documents'] ?? []);
          _auditLogs = List<RecordMap>.from(logsRes);
          _isLoadingLogs = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingLogs = false);
    }
  }

  Future<void> _logAudit(String actionType, String description) async {
    await _supabase.from('audit_logs').insert({
      'payment_id': _payment['id'],
      'action_type': actionType,
      'description': description,
      'performed_by': _userId,
      'performed_by_name': _userName,
    });
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  Future<void> _pickAndUploadDocument() async {
    const typeGroup = XTypeGroup(
      label: 'Documents & Images',
      extensions: ['pdf', 'png', 'jpg', 'jpeg'],
    );
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;

    final Uint8List fileBytes = await file.readAsBytes();
    final String fileName = file.name;

    setState(() => _isUploading = true);

    try {
      final storagePath =
          '${_payment['id']}/${DateTime.now().millisecondsSinceEpoch}_$fileName';

      await _supabase.storage
          .from('payment-docs')
          .uploadBinary(storagePath, fileBytes);

      final publicUrl =
          _supabase.storage.from('payment-docs').getPublicUrl(storagePath);

      await _supabase.from('payment_documents').insert({
        'payment_id': _payment['id'],
        'doc_type': _selectedDocType,
        'file_name': fileName,
        'file_url': publicUrl,
        'uploaded_by': _userId,
      });

      await _logAudit(
        'DOC_UPLOADED',
        'Uploaded $_selectedDocType ($fileName)',
      );

      _showSnack('$_selectedDocType uploaded successfully!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Upload failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _bossApprovePo() async {
    setState(() => _isProcessing = true);
    try {
      String poNumber;
      try {
        final rpcRes = await _supabase.rpc('generate_po_number');
        poNumber = rpcRes.toString();
      } catch (_) {
        poNumber =
            'PO-${DateTime.now().year}-${DateTime.now().millisecondsSinceEpoch.toString().substring(9)}';
      }

      final remarks = _controlRemarksCtrl.text.trim();

      await _supabase.from('payments').update({
        'status': 'PO Approved',
        'po_number': poNumber,
        'approved_by_boss_id': _userId,
        'approved_by_boss_name': _userName,
        'boss_approved_at': DateTime.now().toIso8601String(),
        if (remarks.isNotEmpty) 'boss_remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PO_APPROVED',
        'Boss ($_userName) approved PO and generated $poNumber${remarks.isNotEmpty ? " — Remarks: $remarks" : ""}',
      );

      _controlRemarksCtrl.clear();
      _showSnack('PO Approved! Official PO Number: $poNumber');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Failed to approve PO: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _bossRejectPo() async {
    final remarks = _controlRemarksCtrl.text.trim();
    if (remarks.isEmpty) {
      _showSnack('Please enter rejection reason in remarks first.',
          isError: true);
      return;
    }

    setState(() => _isProcessing = true);
    try {
      await _supabase.from('payments').update({
        'status': 'PO Rejected',
        'boss_remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PO_REJECTED',
        'Boss ($_userName) rejected PO request — Reason: $remarks',
      );

      _controlRemarksCtrl.clear();
      _showSnack('PO Request has been rejected.');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error rejecting PO: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _picSubmitForAccountantVerification() async {
    final uploadedTypes =
        _documents.map((d) => d['doc_type'].toString()).toSet();

    if (!uploadedTypes.contains('Delivery Order (DO)') ||
        !uploadedTypes.contains('Invoice')) {
      _showSnack(
        'Control Block: You must upload BOTH "Delivery Order (DO)" and "Invoice" before submitting to Accountant.',
        isError: true,
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      await _supabase.from('payments').update({
        'status': 'Pending Accountant Verification',
      }).eq('id', _payment['id']);

      await _logAudit(
        'SUBMITTED_FOR_VERIFICATION',
        'PIC ($_userName) uploaded DO & Invoice and submitted for Accountant 3-Way Match.',
      );

      _showSnack('Submitted to Accountant for 3-Way Match & PV Issuance!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Submission error: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _accountantFlagClarification() async {
    final remarks = _controlRemarksCtrl.text.trim();
    if (remarks.isEmpty) {
      _showSnack('Please state what needs clarification in the remarks box.',
          isError: true);
      return;
    }

    setState(() => _isProcessing = true);
    try {
      await _supabase.from('payments').update({
        'status': 'Needs Clarification',
        'remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'NEEDS_CLARIFICATION',
        'Accountant ($_userName) flagged for clarification: $remarks',
      );

      _controlRemarksCtrl.clear();
      _showSnack('Flagged as Needs Clarification and returned to PIC.');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error updating status: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _accountantIssuePvAndVerify() async {
    if (!_matchPo || !_matchDo || !_matchInvoice) {
      _showSnack(
        'Control Block: All 3-Way Matching checkboxes (PO, DO, Invoice) must be verified before issuing PV.',
        isError: true,
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      String pvNumber;
      try {
        final rpcRes = await _supabase.rpc('generate_pv_number');
        pvNumber = rpcRes.toString();
      } catch (_) {
        pvNumber =
            'PV-${DateTime.now().year}-${DateTime.now().millisecondsSinceEpoch.toString().substring(9)}';
      }

      final remarks = _controlRemarksCtrl.text.trim();

      await _supabase.from('payments').update({
        'status': 'PV Issued / Paid',
        'pv_number': pvNumber,
        'match_po': true,
        'match_do': true,
        'match_invoice': true,
        'verified_by_accountant_id': _userId,
        'verified_by_accountant_name': _userName,
        'accountant_verified_at': DateTime.now().toIso8601String(),
        if (remarks.isNotEmpty) 'remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PV_ISSUED',
        'Accountant ($_userName) completed 3-Way Match, issued $pvNumber, and verified payment.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('3-Way Match Verified! Official Payment Voucher: $pvNumber');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error issuing PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _previewDocument(RecordMap doc) {
    final url = doc['file_url'] ?? '';
    final name = doc['file_name'] ?? 'Document';
    final isImage = name.toLowerCase().endsWith('.png') ||
        name.toLowerCase().endsWith('.jpg') ||
        name.toLowerCase().endsWith('.jpeg');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${doc['doc_type']} — $name'),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isImage && url.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: Image.network(url, fit: BoxFit.contain),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Icon(Icons.picture_as_pdf, size: 54, color: Colors.red),
                      SizedBox(height: 8),
                      Text(
                        'PDF Document stored in Supabase Cloud. Copy the link below to open in a browser tab.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              SelectableText(
                url,
                style: const TextStyle(fontSize: 11, color: Colors.blue),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy Link'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              _showSnack('Document link copied to clipboard!');
            },
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _payment['status'] ?? 'Pending PO Approval';
    final amount = (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-');
    final isLocked = status == 'PV Issued / Paid' || status == 'PO Rejected';

    return AlertDialog(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              '${_payment['supplier_name']} (${_payment['payment_ref']})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 20,
                      runSpacing: 8,
                      children: [
                        _infoItem('Project', projectLabel),
                        _infoItem('Amount', _currencyFormat.format(amount)),
                        _infoItem('Due Date', _payment['due_date'] ?? '-'),
                        _infoItem('Current Stage', status),
                        _infoItem(
                          'Official PO No.',
                          _payment['po_number'] ?? 'Pending Boss Approval',
                        ),
                        _infoItem(
                          'Official PV No.',
                          _payment['pv_number'] ?? 'Pending Accountant PV',
                        ),
                      ],
                    ),
                    if ((_payment['description'] ?? '')
                        .toString()
                        .isNotEmpty) ...[
                      const Divider(height: 16),
                      Text('Scope: ${_payment['description']}',
                          style: const TextStyle(fontSize: 13)),
                    ],
                    if ((_payment['boss_remarks'] ?? '')
                        .toString()
                        .isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Boss Remarks: ${_payment['boss_remarks']}',
                        style: TextStyle(
                            fontSize: 13,
                            color: Colors.purple.shade800,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                    if ((_payment['remarks'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Remarks: ${_payment['remarks']}',
                        style: TextStyle(
                            fontSize: 13, color: Colors.orange.shade900),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Supporting Control Documents',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 8),
              if (!isLocked && (_userRole == 'pic' || _userRole == 'accountant'))
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _selectedDocType,
                        decoration: const InputDecoration(
                          labelText: 'Document Type',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        items: _docTypes
                            .map((t) =>
                                DropdownMenuItem(value: t, child: Text(t)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedDocType = val);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: _isUploading ? null : _pickAndUploadDocument,
                      icon: _isUploading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.upload_file),
                      label:
                          Text(_isUploading ? 'Uploading...' : 'Upload File'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E3A8A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 16),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              if (_documents.isEmpty)
                const Text(
                  'No documents uploaded yet.',
                  style: TextStyle(color: Colors.grey, fontSize: 13),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _documents.map((doc) {
                    return ActionChip(
                      avatar: const Icon(Icons.description, size: 16),
                      label: Text('${doc['doc_type']}: ${doc['file_name']}'),
                      onPressed: () => _previewDocument(doc),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 18),
              _buildRoleControlPanel(status),
              const SizedBox(height: 18),
              const Text(
                'Control Audit Trail',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 8),
              if (_isLoadingLogs)
                const Center(child: CircularProgressIndicator())
              else if (_auditLogs.isEmpty)
                const Text('No audit entries yet.',
                    style: TextStyle(color: Colors.grey, fontSize: 12))
              else
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _auditLogs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final log = _auditLogs[i];
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.history, size: 18),
                        title: Text(log['description'] ?? '',
                            style: const TextStyle(fontSize: 12)),
                        subtitle: Text(
                          'By ${log['performed_by_name']} • ${log['created_at']?.toString().substring(0, 16) ?? ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRoleControlPanel(String status) {
    if (_userRole == 'boss' && status == 'Pending PO Approval') {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.purple.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.purple.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Boss PO Approval Control',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.purple),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Boss Remarks (Required if rejecting)',
                border: OutlineInputBorder(),
                fillColor: Colors.white,
                filled: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _bossRejectPo,
                  icon: const Icon(Icons.cancel, color: Colors.red),
                  label: const Text('Reject PO',
                      style: TextStyle(color: Colors.red)),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _bossApprovePo,
                  icon: const Icon(Icons.check_circle),
                  label: const Text('Approve PO & Generate PO No.'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.purple.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_userRole == 'pic' &&
        (status == 'PO Approved' || status == 'Needs Clarification')) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.blue.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.blue.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PIC Delivery & Invoice Submission',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Color(0xFF1E3A8A)),
            ),
            const SizedBox(height: 6),
            const Text(
              'Upload both Delivery Order (DO) and Supplier Invoice above, then submit to Accountant for 3-Way Match & Payment Voucher issuance.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed:
                    _isProcessing ? null : _picSubmitForAccountantVerification,
                icon: const Icon(Icons.send),
                label: const Text('Submit DO & Invoice to Accountant'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E3A8A),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_userRole == 'accountant' &&
        (status == 'Pending Accountant Verification' ||
            status == 'PO Approved' ||
            status == 'Needs Clarification')) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.teal.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.teal.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Accountant 3-Way Matching & PV Issuance',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.teal),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                  '1. PO Match (${_payment['po_number'] ?? 'No PO'} approved by Boss)'),
              value: _matchPo,
              onChanged: (v) => setState(() => _matchPo = v ?? false),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                  '2. Delivery Order (DO) Match (Goods/Work confirmed received)'),
              value: _matchDo,
              onChanged: (v) => setState(() => _matchDo = v ?? false),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                  '3. Supplier Invoice Match (Quantities & RM amount tally)'),
              value: _matchInvoice,
              onChanged: (v) => setState(() => _matchInvoice = v ?? false),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Accountant Control Remarks / Payment Ref',
                border: OutlineInputBorder(),
                fillColor: Colors.white,
                filled: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      _isProcessing ? null : _accountantFlagClarification,
                  icon: const Icon(Icons.warning_amber, color: Colors.orange),
                  label: const Text('Needs Clarification',
                      style: TextStyle(color: Colors.orange)),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed:
                      _isProcessing ? null : _accountantIssuePvAndVerify,
                  icon: const Icon(Icons.verified),
                  label: const Text('Approve 3-Way Match & Issue PV'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            status == 'PV Issued / Paid' ? Icons.lock : Icons.hourglass_bottom,
            size: 18,
            color: Colors.black54,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              status == 'PV Issued / Paid'
                  ? 'Record Verified & Locked. Official Voucher ${_payment['pv_number'] ?? ''} issued by ${_payment['verified_by_accountant_name'] ?? 'Accountant'}.'
                  : 'Current Stage: $status. Waiting for the assigned role to complete the next control step.',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoItem(String label, String value) {
    return SizedBox(
      width: 210,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          const SizedBox(height: 2),
          Text(value,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        ],
      ),
    );
  }
}
// Pastikan pakai uploadBinary supaya 100% jalan di Chrome & Netlify Web
Future<void> completePaymentWithReceipt({
  required SupabaseClient supabase,
  required String paymentId,
  required String fileName,
  required Uint8List fileBytes,
}) async {
  final path = '$paymentId/receipt_${DateTime.now().millisecondsSinceEpoch}_$fileName';

  await supabase.storage.from('payment-docs').uploadBinary(
        path,
        fileBytes,
        fileOptions: const FileOptions(upsert: true),
      );

  final publicUrl = supabase.storage.from('payment-docs').getPublicUrl(path);

  await supabase.from('payment_documents').insert({
    'payment_id': paymentId,
    'doc_type': 'Payment Receipt',
    'file_name': fileName,
    'file_url': publicUrl,
    'uploaded_by': supabase.auth.currentUser?.id,
  });

  await supabase.from('payments').update({
    'status': 'Paid & Completed',
  }).eq('id', paymentId);
}