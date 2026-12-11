import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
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
    'Purchase Requisition (PR)',
    'Purchase Order (PO)',
    'Delivery Order (DO)',
    'Invoice',
    'Official Receipt',
    'Proof of Payment',
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  bool get _isManager => _userRole == 'manager' || _userRole == 'boss';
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
    } else if (status == 'PV Approved') {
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

  // =========================================================================
  // DOCUMENT UPLOAD & PREVIEW
  // =========================================================================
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

  // =========================================================================
  // OFFICIAL OUTPUT TEMPLATES (PO SLIP & PAYMENT VOUCHER)
  // =========================================================================
  void _showOfficialPoSlip() {
    final amount = (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'HAMZA ENGINEERING SDN. BHD.',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Color(0xFF1E3A8A)),
                        ),
                        Text('Procurement & Project Control Division',
                            style: TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.indigo.shade50,
                        border: Border.all(color: Colors.indigo),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'PURCHASE ORDER',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.indigo,
                            fontSize: 13),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24, thickness: 1.5),
                _slipRow('Official PO No.:', _payment['po_number'] ?? '-'),
                _slipRow('Request Ref:', _payment['payment_ref'] ?? '-'),
                _slipRow('Project:', projectLabel),
                _slipRow('Supplier:', _payment['supplier_name'] ?? '-'),
                _slipRow('Quotation Ref:', _payment['invoice_number'] ?? '-'),
                _slipRow('Requested By (PIC):', _payment['pic_name'] ?? '-'),
                _slipRow('Payment Due Date:', _payment['due_date'] ?? '-'),
                if ((_payment['description'] ?? '').toString().isNotEmpty)
                  _slipRow('Scope of Work:', _payment['description']),
                const Divider(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('AUTHORIZED PO AMOUNT:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    Text(
                      _currencyFormat.format(amount),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Color(0xFF1E3A8A)),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'DIGITALLY APPROVED BY MANAGER',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: Colors.green.shade800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Approver: ${_payment['approved_by_boss_name'] ?? 'Manager'}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (_payment['boss_approved_at'] != null)
                        Text(
                          'Timestamp: ${_payment['boss_approved_at'].toString().substring(0, 19).replaceAll('T', ' ')}',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.black54),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close Slip'),
          ),
        ],
      ),
    );
  }

  void _showOfficialPvVoucher() {
    final amount = (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-');
    final isPvApproved = _payment['status'] == 'PV Approved' ||
        _payment['status'] == 'Paid & Completed' ||
        _payment['status'] == 'PV Issued / Paid';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'HAMZA ENGINEERING SDN. BHD.',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Color(0xFF1E3A8A)),
                        ),
                        Text('Finance & Internal Control Department',
                            style: TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.purple.shade50,
                        border: Border.all(color: Colors.purple),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'PAYMENT VOUCHER',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.purple,
                            fontSize: 13),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24, thickness: 1.5),
                _slipRow('Voucher No. (PV):', _payment['pv_number'] ?? '-'),
                _slipRow('Linked PO No.:', _payment['po_number'] ?? '-'),
                _slipRow('Project:', projectLabel),
                _slipRow('Payee / Supplier:', _payment['supplier_name'] ?? '-'),
                _slipRow('Invoice / Ref No.:', _payment['invoice_number'] ?? '-'),
                _slipRow('Payment Status:', _payment['status'] ?? '-'),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.verified, size: 18, color: Colors.teal),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '3-Way Match Control Passed: Purchase Order (PO), Delivery Order (DO), and Supplier Invoice Verified.',
                          style: TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('NET PAYABLE AMOUNT:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    Text(
                      _currencyFormat.format(amount),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.teal),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('PREPARED & VERIFIED BY:',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.grey)),
                            const SizedBox(height: 4),
                            Text(
                              _payment['verified_by_accountant_name'] ??
                                  'Accountant',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                            const Text('Role: Accountant',
                                style: TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isPvApproved
                              ? Colors.green.shade50
                              : Colors.orange.shade50,
                          border: Border.all(
                              color: isPvApproved
                                  ? Colors.green.shade300
                                  : Colors.orange.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isPvApproved
                                  ? 'PV APPROVED BY MANAGER:'
                                  : 'AWAITING MANAGER APPROVAL:',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isPvApproved
                                      ? Colors.green.shade800
                                      : Colors.orange.shade900),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isPvApproved
                                  ? (_payment['pv_approved_by_name'] ??
                                      _payment['approved_by_boss_name'] ??
                                      'Manager')
                                  : 'Pending Authorization',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                            const Text('Role: Manager / Approver',
                                style: TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close Voucher'),
          ),
        ],
      ),
    );
  }

  Widget _slipRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label,
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700)),
          ),
          Expanded(
            child: Text(value,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // WORKFLOW CONTROL ACTIONS (SEGREGATION OF DUTIES)
  // =========================================================================

  // 1. MANAGER: Approve PO Request
  Future<void> _managerApprovePo() async {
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
        'Manager ($_userName) approved PO and generated $poNumber${remarks.isNotEmpty ? " — Remarks: $remarks" : ""}',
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

  // 2. MANAGER: Reject PO Request
  Future<void> _managerRejectPo() async {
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
        'Manager ($_userName) rejected PO request — Reason: $remarks',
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

  // 3. PIC: Submit DO & Invoice for Accountant 3-Way Match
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

      _showSnack('Submitted to Accountant for 3-Way Match!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Submission error: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 4. ACCOUNTANT: Flag Discrepancy / Needs Clarification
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

  // 5. ACCOUNTANT: Verify 3-Way Match & Route PV to Manager (Cannot self-approve/pay)
  Future<void> _accountantIssuePvForManagerApproval() async {
    if (!_matchPo || !_matchDo || !_matchInvoice) {
      _showSnack(
        'Control Block: All 3-Way Matching checkboxes (PO, DO, Invoice) must be verified before generating PV.',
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
        'status': 'Pending PV Approval',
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
        'PV_SUBMITTED_FOR_APPROVAL',
        'Accountant ($_userName) verified 3-Way Match, generated $pvNumber, and routed to Manager for PV Approval.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('$pvNumber generated and sent to Manager for PV Approval!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error submitting PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 6. MANAGER: Approve Payment Voucher (PV)
  Future<void> _managerApprovePv() async {
    setState(() => _isProcessing = true);
    try {
      final remarks = _controlRemarksCtrl.text.trim();

      await _supabase.from('payments').update({
        'status': 'PV Approved',
        'pv_approved_by_id': _userId,
        'pv_approved_by_name': _userName,
        'pv_approved_at': DateTime.now().toIso8601String(),
        if (remarks.isNotEmpty) 'boss_remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PV_APPROVED',
        'Manager ($_userName) approved Payment Voucher ${_payment['pv_number'] ?? ''}${remarks.isNotEmpty ? " — Remarks: $remarks" : ""}',
      );

      _controlRemarksCtrl.clear();
      _showSnack(
          'Payment Voucher Approved! Accountant may now disburse payment.');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Failed to approve PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 7. MANAGER: Return PV to Accountant for Review
  Future<void> _managerReturnPv() async {
    final remarks = _controlRemarksCtrl.text.trim();
    if (remarks.isEmpty) {
      _showSnack('Please enter reason for returning PV in remarks first.',
          isError: true);
      return;
    }

    setState(() => _isProcessing = true);
    try {
      await _supabase.from('payments').update({
        'status': 'Pending Accountant Verification',
        'boss_remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PV_RETURNED',
        'Manager ($_userName) returned ${_payment['pv_number'] ?? 'PV'} to Accountant — Reason: $remarks',
      );

      _controlRemarksCtrl.clear();
      _showSnack('PV returned to Accountant for review.');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error returning PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 8. ACCOUNTANT: Complete Payment & Upload Proof (Only after 'PV Approved')
  Future<void> _accountantCompletePayment() async {
    final uploadedTypes =
        _documents.map((d) => d['doc_type'].toString()).toSet();

    if (!uploadedTypes.contains('Proof of Payment') &&
        !uploadedTypes.contains('Official Receipt')) {
      _showSnack(
        'Control Block: Upload "Proof of Payment" or "Official Receipt" above before marking as Paid & Completed.',
        isError: true,
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final remarks = _controlRemarksCtrl.text.trim();

      await _supabase.from('payments').update({
        'status': 'Paid & Completed',
        if (remarks.isNotEmpty) 'remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PAYMENT_COMPLETED',
        'Accountant ($_userName) uploaded proof of payment and completed ${_payment['pv_number'] ?? ''}.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('Payment Completed & Record Locked!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error completing payment: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // =========================================================================
  // MAIN DIALOG UI
  // =========================================================================
  @override
  Widget build(BuildContext context) {
    final status = _payment['status'] ?? 'Pending PO Approval';
    final amount = (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-');
    final isLocked = status == 'Paid & Completed' ||
        status == 'PV Issued / Paid' ||
        status == 'PO Rejected';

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
                          _payment['po_number'] ?? 'Pending Manager Approval',
                        ),
                        _infoItem(
                          'Official PV No.',
                          _payment['pv_number'] ?? 'Pending Accountant PV',
                        ),
                      ],
                    ),
                    if (_payment['po_number'] != null ||
                        _payment['pv_number'] != null) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (_payment['po_number'] != null)
                            OutlinedButton.icon(
                              onPressed: _showOfficialPoSlip,
                              icon: const Icon(Icons.receipt_long, size: 16),
                              label: Text(
                                  'View Official PO (${_payment['po_number']})'),
                            ),
                          if (_payment['pv_number'] != null)
                            OutlinedButton.icon(
                              onPressed: _showOfficialPvVoucher,
                              icon:
                                  const Icon(Icons.request_page, size: 16),
                              label: Text(
                                  'View Payment Voucher (${_payment['pv_number']})'),
                            ),
                        ],
                      ),
                    ],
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
                        'Manager Remarks: ${_payment['boss_remarks']}',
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
                        initialValue: _selectedDocType,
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
                    separatorBuilder: (_, _) => const Divider(height: 1),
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
    // 1. MANAGER PO APPROVAL
    if (_isManager && status == 'Pending PO Approval') {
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
              'Manager PO Approval Control',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.purple),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Manager Remarks (Required if rejecting)',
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
                  onPressed: _isProcessing ? null : _managerRejectPo,
                  icon: const Icon(Icons.cancel, color: Colors.red),
                  label: const Text('Reject PO',
                      style: TextStyle(color: Colors.red)),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _managerApprovePo,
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

    // 2. PIC DELIVERY & INVOICE SUBMISSION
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
              'Upload both Delivery Order (DO) and Supplier Invoice above, then submit to Accountant for 3-Way Match.',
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

    // 3. ACCOUNTANT 3-WAY MATCH & PV GENERATION (ROUTES TO MANAGER FOR APPROVAL)
    if (_userRole == 'accountant' &&
        (status == 'Pending Accountant Verification' ||
            status == 'Pending 3-Way Match' ||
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
              'Accountant 3-Way Matching & PV Preparation',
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
                  '1. PO Match (${_payment['po_number'] ?? 'No PO'} approved by Manager)'),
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
                labelText: 'Accountant Control Remarks',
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
                  onPressed: _isProcessing
                      ? null
                      : _accountantIssuePvForManagerApproval,
                  icon: const Icon(Icons.verified),
                  label: const Text('Verify 3-Way Match & Submit PV'),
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

    // 4. MANAGER PV APPROVAL CONTROL
    if (_isManager && status == 'Pending PV Approval') {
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
            Text(
              'Manager PV Approval Control (${_payment['pv_number'] ?? ''})',
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.purple),
            ),
            const SizedBox(height: 6),
            const Text(
              'Accountant has verified the 3-Way Match (PO, DO, Invoice). Approve this Payment Voucher before funds can be disbursed.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Manager Remarks (Required if returning PV)',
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
                  onPressed: _isProcessing ? null : _managerReturnPv,
                  icon: const Icon(Icons.undo, color: Colors.orange),
                  label: const Text('Return to Accountant',
                      style: TextStyle(color: Colors.orange)),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _managerApprovePv,
                  icon: const Icon(Icons.approval),
                  label: const Text('Approve PV'),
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

    // 5. ACCOUNTANT FINAL PAYMENT DISBURSEMENT (ONLY AFTER 'PV Approved')
    if (_userRole == 'accountant' && status == 'PV Approved') {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.green.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Final Payment Disbursement (${_payment['pv_number'] ?? ''})',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.green.shade800),
            ),
            const SizedBox(height: 6),
            Text(
              'PV approved by Manager (${_payment['pv_approved_by_name'] ?? 'Manager'}). Upload "Proof of Payment" or "Official Receipt" above, then complete payment.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Bank Transfer Ref / Payment Notes (Optional)',
                border: OutlineInputBorder(),
                fillColor: Colors.white,
                filled: true,
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: _isProcessing ? null : _accountantCompletePayment,
                icon: const Icon(Icons.paid),
                label: const Text('Complete Payment & Upload Proof'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 6. LOCKED / WAITING STATE
    final isCompleted =
        status == 'Paid & Completed' || status == 'PV Issued / Paid';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            isCompleted ? Icons.lock : Icons.hourglass_bottom,
            size: 18,
            color: Colors.black54,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isCompleted
                  ? 'Record Paid & Locked. Official Voucher ${_payment['pv_number'] ?? ''} verified by ${_payment['verified_by_accountant_name'] ?? 'Accountant'}.'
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