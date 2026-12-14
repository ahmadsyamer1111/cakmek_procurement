import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/code_generator.dart';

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

  late RecordMap _payment;
  List<RecordMap> _documents = [];
  List<RecordMap> _auditLogs = [];

  double _projectBudget = 0.0;
  double _projectCommittedExcludingCurrent = 0.0;
  bool _budgetOverrideConfirmed = false;

  String _selectedDocType = 'Quotation';
  bool _isUploading = false;
  bool _isProcessing = false;
  bool _isLoadingLogs = true;
  String? _dialogError;

  final _controlRemarksCtrl = TextEditingController();
  bool _matchPo = false;
  bool _matchDo = false;
  bool _matchInvoice = false;

  final List<String> _docTypes = const [
    'Quotation',
    'Purchase Requisition (PR)',
    'Purchase Order (PO)',
    'Delivery Order (DO)',
    'Invoice',
    'Payment Voucher (PV)',
    'Official Receipt',
    'Proof of Payment',
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  bool get _isManager => _userRole == 'manager' || _userRole == 'boss';
  bool get _isAccountant => _userRole == 'accountant';
  bool get _isPic => _userRole == 'pic';
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName =>
      (widget.currentUserProfile['full_name'] ?? 'Staff').toString();

  double get _currentAmount =>
      (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
  double get _projectedTotalSpend =>
      _projectCommittedExcludingCurrent + _currentAmount;
  double get _overBudgetAmount => _projectedTotalSpend - _projectBudget;
  bool get _isOverBudget =>
      _projectBudget > 0 && _projectedTotalSpend > _projectBudget;

  @override
  void initState() {
    super.initState();
    _payment = RecordMap.from(widget.payment);
    _documents = List<RecordMap>.from(_payment['payment_documents'] ?? []);
    _matchPo = _payment['match_po'] == true;
    _matchDo = _payment['match_do'] == true;
    _matchInvoice = _payment['match_invoice'] == true;

    final status = (_payment['status'] ?? 'Pending PO Approval').toString();
    if (status == 'PO Approved' || status == 'Needs Clarification') {
      _selectedDocType = 'Delivery Order (DO)';
    } else if (status == 'Pending Accountant Verification') {
      _selectedDocType = 'Payment Voucher (PV)';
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
            '*, projects(id, project_code, project_name, budget), payment_documents(id, doc_type, file_name, file_url, uploaded_at)',
          )
          .eq('id', _payment['id'])
          .single();

      double projBudget = 0.0;
      double committedOther = 0.0;

      if (freshPayment['projects'] != null) {
        projBudget =
            (freshPayment['projects']['budget'] as num?)?.toDouble() ?? 0.0;
      }

      final projectId = freshPayment['project_id'];
      if (projectId != null) {
        final projPaymentsRes = await _supabase
            .from('payments')
            .select('id, invoice_amount, status')
            .eq('project_id', projectId);

        for (final row in List<RecordMap>.from(projPaymentsRes)) {
          if (row['id']?.toString() == _payment['id'].toString()) continue;
          if ((row['status'] ?? '') == 'PO Rejected') continue;
          committedOther += (row['invoice_amount'] as num?)?.toDouble() ?? 0.0;
        }
      }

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
          _projectBudget = projBudget;
          _projectCommittedExcludingCurrent = committedOther;
          _matchPo = _payment['match_po'] == true;
          _matchDo = _payment['match_do'] == true;
          _matchInvoice = _payment['match_invoice'] == true;
          _isLoadingLogs = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingLogs = false;
          _dialogError = 'Failed to load details: $e';
        });
      }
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
    setState(() => _dialogError = isError ? msg : null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  Future<void> _pickAndUploadDocument({String? overrideDocType}) async {
    final targetDocType = overrideDocType ?? _selectedDocType;
    if (overrideDocType != null) {
      setState(() => _selectedDocType = overrideDocType);
    }

    const typeGroup = XTypeGroup(
      label: 'Documents & Images',
      extensions: ['pdf', 'png', 'jpg', 'jpeg'],
    );
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;

    final Uint8List fileBytes = await file.readAsBytes();
    final String originalName = file.name;
    final String safeName = CodeGenerator.sanitizeFileName(originalName);
    final String safePrefix =
        targetDocType.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');

    setState(() {
      _isUploading = true;
      _dialogError = null;
    });

    try {
      final storagePath =
          '${_payment['id']}/${DateTime.now().millisecondsSinceEpoch}_${safePrefix}_$safeName';

      await _supabase.storage.from('payment-docs').uploadBinary(
            storagePath,
            fileBytes,
            fileOptions: const FileOptions(upsert: true),
          );

      final publicUrl =
          _supabase.storage.from('payment-docs').getPublicUrl(storagePath);

      await _supabase.from('payment_documents').insert({
        'payment_id': _payment['id'],
        'doc_type': targetDocType,
        'file_name': originalName,
        'file_url': publicUrl,
        'uploaded_by': _userId,
      });

      await _logAudit(
        'DOC_UPLOADED',
        'Uploaded $targetDocType ($originalName)',
      );

      _showSnack('$targetDocType uploaded successfully!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Upload failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _previewDocument(RecordMap doc) {
    final url = (doc['file_url'] ?? '').toString();
    final name = (doc['file_name'] ?? 'Document').toString();
    final lower = name.toLowerCase();
    final isImage = lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${doc['doc_type'] ?? 'Document'}: $name'),
        content: SizedBox(
          width: 520,
          child: isImage
              ? InteractiveViewer(
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Text(
                      'Could not load image preview. Copy the URL below to open in a browser tab.',
                    ),
                  ),
                )
              : SelectableText(
                  'File URL:\n$url\n\nCopy and paste this link in a new browser tab to view or download the PDF.',
                ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy Link'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              Navigator.pop(ctx);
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

  Future<void> _managerApprovePo() async {
    final remarks = _controlRemarksCtrl.text.trim();

    if (_isOverBudget && !_budgetOverrideConfirmed) {
      _showSnack(
        'Budget Control Block: Tick the Budget Override checkbox first.',
        isError: true,
      );
      return;
    }
    if (_isOverBudget && remarks.isEmpty) {
      _showSnack(
        'Budget Control Block: Manager remarks are required for an over-budget PO.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
    try {
      final poNumber = await CodeGenerator.nextPoNumber();
      final overrideNote = _isOverBudget
          ? '[BUDGET OVERRIDE +${formatRm(_overBudgetAmount)}] '
          : '';

      await _supabase.from('payments').update({
        'status': 'PO Approved',
        'po_number': poNumber,
        'approved_by_boss_id': _userId,
        'approved_by_boss_name': _userName,
        'boss_approved_at': DateTime.now().toIso8601String(),
        if (remarks.isNotEmpty || _isOverBudget)
          'boss_remarks': '$overrideNote$remarks'.trim(),
      }).eq('id', _payment['id']);

      await _logAudit(
        _isOverBudget ? 'PO_APPROVED_OVER_BUDGET' : 'PO_APPROVED',
        'Manager ($_userName) approved PO and generated $poNumber$overrideNote${remarks.isNotEmpty ? " — Remarks: $remarks" : ""}',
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

  Future<void> _managerRejectPo() async {
    final remarks = _controlRemarksCtrl.text.trim();
    if (remarks.isEmpty) {
      _showSnack('Please enter rejection reason in remarks first.',
          isError: true);
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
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
      _showSnack('PO Request rejected.');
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
        _documents.map((d) => (d['doc_type'] ?? '').toString()).toSet();

    if (!uploadedTypes.contains('Delivery Order (DO)') ||
        !uploadedTypes.contains('Invoice')) {
      _showSnack(
        'Control Block: Upload BOTH "Delivery Order (DO)" and "Invoice" before submitting to Accountant.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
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
      _showSnack('Please state what needs clarification in remarks.',
          isError: true);
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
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

  Future<void> _accountantIssuePvForManagerApproval() async {
    final uploadedTypes =
        _documents.map((d) => (d['doc_type'] ?? '').toString()).toSet();

    if (!uploadedTypes.contains('Payment Voucher (PV)')) {
      _showSnack(
        'Control Block: Please upload the "Payment Voucher (PV)" document before sending to Manager.',
        isError: true,
      );
      return;
    }

    if (!_matchPo || !_matchDo || !_matchInvoice) {
      _showSnack(
        'Control Block: All 3-Way Matching checkboxes (PO, DO, Invoice) must be ticked first.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
    try {
      final pvNumber = await CodeGenerator.nextPvNumber();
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
        'Accountant ($_userName) verified 3-Way Match, uploaded PV, generated $pvNumber, and routed to Manager for PV Approval.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('$pvNumber generated and sent to Manager for approval!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error submitting PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _managerApprovePv() async {
    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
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
        'PV Approved! Accountant may now upload Proof of Payment and complete disbursement.',
      );
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Failed to approve PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _managerReturnPv() async {
    final remarks = _controlRemarksCtrl.text.trim();
    if (remarks.isEmpty) {
      _showSnack('Please enter reason for returning PV in remarks first.',
          isError: true);
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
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

  Future<void> _accountantCompletePayment() async {
    final uploadedTypes =
        _documents.map((d) => (d['doc_type'] ?? '').toString()).toSet();

    if (!uploadedTypes.contains('Proof of Payment') &&
        !uploadedTypes.contains('Official Receipt')) {
      _showSnack(
        'Control Block: Upload "Proof of Payment" or "Official Receipt" before completing payment.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
    try {
      final remarks = _controlRemarksCtrl.text.trim();

      await _supabase.from('payments').update({
        'status': 'Paid & Completed',
        'actual_payment_date': DateFormat('yyyy-MM-dd').format(DateTime.now()),
        'paid_amount': _currentAmount,
        'paid_by_id': _userId,
        if (remarks.isNotEmpty) 'remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PAYMENT_COMPLETED',
        'Accountant ($_userName) completed disbursement (${formatRm(_currentAmount)}) and locked record.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('Payment completed and locked!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error completing payment: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = (_payment['status'] ?? 'Pending PO Approval').toString();
    final isLocked = status == 'Paid & Completed' || status == 'PO Rejected';
    final proj = _payment['projects'];
    final projLabel = proj != null
        ? '${proj['project_code']} - ${proj['project_name']}'
        : (_payment['project_ref'] ?? '-').toString();

    final hasPvDoc = _documents.any(
      (d) => (d['doc_type'] ?? '').toString() == 'Payment Voucher (PV)',
    );
    final hasReceiptDoc = _documents.any((d) {
      final t = (d['doc_type'] ?? '').toString();
      return t == 'Proof of Payment' || t == 'Official Receipt';
    });

    return AlertDialog(
      title: Row(
        children: [
          Expanded(
            child: Text(
              '${_payment['supplier_name'] ?? 'Supplier'} (${formatRm(_currentAmount)})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_dialogError != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade300),
                  ),
                  child: Text(
                    _dialogError!,
                    style: TextStyle(color: Colors.red.shade800, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Status: $status',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Project: $projLabel'),
                    Text(
                      'Ref: ${_payment['payment_ref'] ?? '-'}  |  PO: ${_payment['po_number'] ?? '-'}  |  PV: ${_payment['pv_number'] ?? '-'}',
                    ),
                    Text(
                      'PIC: ${_payment['pic_name'] ?? '-'}  |  Due Date: ${_payment['due_date'] ?? '-'}',
                    ),
                    if ((_payment['boss_remarks'] ?? '').toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Manager Remarks: ${_payment['boss_remarks']}',
                          style: TextStyle(color: Colors.purple.shade800),
                        ),
                      ),
                    if ((_payment['remarks'] ?? '').toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Accountant Remarks: ${_payment['remarks']}',
                          style: TextStyle(color: Colors.orange.shade900),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // DOCUMENTS SECTION
              const Text(
                'Supporting Documents',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 8),
              if (!isLocked)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _selectedDocType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Document Type',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: _docTypes
                            .map((d) => DropdownMenuItem(
                                  value: d,
                                  child: Text(d,
                                      overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedDocType = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed:
                          _isUploading ? null : () => _pickAndUploadDocument(),
                      icon: _isUploading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.upload_file),
                      label: const Text('Upload File'),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              if (_documents.isEmpty)
                const Text(
                  'No documents attached yet.',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                )
              else
                ..._documents.map((doc) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.description_outlined,
                          color: Color(0xFF1E3A8A)),
                      title: Text((doc['doc_type'] ?? 'Document').toString(),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text((doc['file_name'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis),
                      trailing: TextButton(
                        onPressed: () => _previewDocument(doc),
                        child: const Text('View / Link'),
                      ),
                    ),
                  );
                }),

              const Divider(height: 28),

              // WORKFLOW ACTIONS SECTION
              const Text(
                'Workflow Control Actions',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 10),

              if (status == 'Pending PO Approval' && _isManager) ...[
                if (_isOverBudget) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OVER-BUDGET ALERT: Exceeds project budget by ${formatRm(_overBudgetAmount)}',
                          style: TextStyle(
                            color: Colors.red.shade900,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _budgetOverrideConfirmed,
                          onChanged: (v) => setState(
                              () => _budgetOverrideConfirmed = v == true),
                          title: const Text(
                            'I acknowledge and authorize this budget override.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: _controlRemarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Manager Remarks (Required for Reject/Override)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _isProcessing ? null : _managerApprovePo,
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Approve PO & Generate PO#'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red.shade700,
                      ),
                      onPressed: _isProcessing ? null : _managerRejectPo,
                      icon: const Icon(Icons.cancel_outlined),
                      label: const Text('Reject PO'),
                    ),
                  ],
                ),
              ] else if ((status == 'PO Approved' ||
                      status == 'Needs Clarification') &&
                  (_isPic || _isManager)) ...[
                const Text(
                  'Upload both Delivery Order (DO) and Invoice above, then submit to Accountant for 3-Way Match.',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E3A8A),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _isProcessing
                      ? null
                      : _picSubmitForAccountantVerification,
                  icon: const Icon(Icons.send),
                  label: const Text('Submit to Accountant'),
                ),
              ] else if (status == 'Pending Accountant Verification' &&
                  _isAccountant) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '3-Way Matching & PV Attachment',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Colors.teal,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: hasPvDoc
                            ? Colors.green.shade100
                            : Colors.orange.shade100,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        hasPvDoc ? 'PV Attached' : 'PV Required *',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: hasPvDoc
                              ? Colors.green.shade900
                              : Colors.orange.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _matchPo,
                  onChanged: (v) => setState(() => _matchPo = v == true),
                  title: const Text('1. Purchase Order (PO) Verified'),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _matchDo,
                  onChanged: (v) => setState(() => _matchDo = v == true),
                  title: const Text('2. Delivery Order (DO) Verified'),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _matchInvoice,
                  onChanged: (v) => setState(() => _matchInvoice = v == true),
                  title: const Text('3. Supplier Invoice Amount Matched'),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: (_isUploading || _isProcessing)
                        ? null
                        : () => _pickAndUploadDocument(
                              overrideDocType: 'Payment Voucher (PV)',
                            ),
                    icon: Icon(
                      hasPvDoc ? Icons.check_circle : Icons.upload_file,
                      color: hasPvDoc
                          ? Colors.green.shade700
                          : Colors.teal.shade800,
                    ),
                    label: Text(
                      hasPvDoc
                          ? 'Payment Voucher (PV) Uploaded (Click to Add/Replace)'
                          : 'Upload Payment Voucher (PV) (PDF / Image) *',
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: hasPvDoc
                            ? Colors.green.shade600
                            : Colors.teal.shade600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _controlRemarksCtrl,
                  decoration: const InputDecoration(
                    labelText:
                        'Accountant Remarks (Required if flagging clarification)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: (_isProcessing || !hasPvDoc)
                          ? null
                          : _accountantIssuePvForManagerApproval,
                      icon: const Icon(Icons.verified),
                      label: const Text('Verify 3-Way Match & Submit PV'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade800,
                      ),
                      onPressed:
                          _isProcessing ? null : _accountantFlagClarification,
                      icon: const Icon(Icons.warning_amber_rounded),
                      label: const Text('Needs Clarification'),
                    ),
                  ],
                ),
              ] else if (status == 'Pending PV Approval' && _isManager) ...[
                Text(
                  'Accountant has verified 3-Way Match and attached Payment Voucher (${_payment['pv_number'] ?? '-'}). Approve PV before payment release.',
                  style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _controlRemarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Manager Remarks (Required if returning PV)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.purple.shade700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _isProcessing ? null : _managerApprovePv,
                      icon: const Icon(Icons.approval),
                      label: const Text('Approve PV'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange.shade800,
                      ),
                      onPressed: _isProcessing ? null : _managerReturnPv,
                      icon: const Icon(Icons.undo),
                      label: const Text('Return to Accountant'),
                    ),
                  ],
                ),
              ] else if (status == 'PV Approved' && _isAccountant) ...[
                const Text(
                  'PV has been approved by Manager. Upload "Proof of Payment" or "Official Receipt" to complete and lock this record.',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: (_isUploading || _isProcessing)
                        ? null
                        : () => _pickAndUploadDocument(
                              overrideDocType: 'Proof of Payment',
                            ),
                    icon: Icon(
                      hasReceiptDoc ? Icons.check_circle : Icons.upload_file,
                      color: hasReceiptDoc
                          ? Colors.green.shade700
                          : const Color(0xFF1E3A8A),
                    ),
                    label: Text(
                      hasReceiptDoc
                          ? 'Proof of Payment / Receipt Attached'
                          : 'Upload Proof of Payment (PDF / Image) *',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _controlRemarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Payment / Bank Reference Notes (Optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: (_isProcessing || !hasReceiptDoc)
                      ? null
                      : _accountantCompletePayment,
                  icon: const Icon(Icons.paid),
                  label: const Text('Complete Payment & Lock'),
                ),
              ] else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isLocked
                        ? 'This record is locked ($status). No further modifications allowed.'
                        : 'Current stage: $status. Waiting for the assigned role to complete the next action.',
                    style:
                        const TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                ),
              ],

              const Divider(height: 28),

              // AUDIT TRAIL SECTION
              const Text(
                'Audit Trail',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 8),
              if (_isLoadingLogs)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (_auditLogs.isEmpty)
                const Text(
                  'No audit logs recorded yet.',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                )
              else
                ..._auditLogs.map((log) {
                  final rawTime = (log['created_at'] ?? '').toString();
                  final parsed = DateTime.tryParse(rawTime)?.toLocal();
                  final formattedTime = parsed != null
                      ? DateFormat('dd MMM yyyy, hh:mm a').format(parsed)
                      : rawTime;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.history,
                            size: 16, color: Color(0xFF1E3A8A)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (log['description'] ?? '').toString(),
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text(
                                '$formattedTime  •  ${log['performed_by_name'] ?? 'System'}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}