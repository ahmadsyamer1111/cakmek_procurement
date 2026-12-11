import 'dart:typed_data';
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
  final _currencyFormat = NumberFormat.currency(locale: 'en_MY', symbol: 'RM ');

  late RecordMap _payment;
  List<RecordMap> _documents = [];
  List<RecordMap> _auditLogs = [];

  String _selectedDocType = 'Quotation';
  bool _isUploading = false;
  bool _isProcessing = false;
  bool _isLoadingLogs = true;

  // Budget Impact State (untuk Manager semasa PO Approval)
  double _projectBudget = 0.0;
  double _existingCommitted = 0.0;
  bool _isLoadingBudget = true;
  bool _budgetOverrideConfirmed = false;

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
    'Official Receipt',
    'Proof of Payment',
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  bool get _isManager => _userRole == 'manager' || _userRole == 'boss';
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName =>
      (widget.currentUserProfile['full_name'] ?? 'Staff').toString();

  double get _thisPoAmount =>
      (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;
  double get _projectedTotal => _existingCommitted + _thisPoAmount;
  bool get _isOverBudget =>
      _projectBudget > 0 && _projectedTotal > _projectBudget;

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
    } else if (status == 'PV Approved' ||
        status == 'Pending Accountant Verification') {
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
              '*, projects(id, project_code, project_name, budget), payment_documents(id, doc_type, file_name, file_url, uploaded_at)')
          .eq('id', _payment['id'])
          .single();

      final logsRes = await _supabase
          .from('audit_logs')
          .select()
          .eq('payment_id', _payment['id'])
          .order('created_at', ascending: false);

      // Kira Impak Bajet Projek (semua PO kecuali PO Rejected & rekod semasa)
      double budget = 0.0;
      double existingSpent = 0.0;
      final projectId = freshPayment['project_id']?.toString();
      if (freshPayment['projects'] != null) {
        budget = (freshPayment['projects']['budget'] as num?)?.toDouble() ?? 0.0;
      }
      if (projectId != null && projectId.isNotEmpty) {
        final projPayments = await _supabase
            .from('payments')
            .select('id, invoice_amount, status')
            .eq('project_id', projectId);

        for (final row in projPayments) {
          final rowId = row['id'].toString();
          final rowStatus = (row['status'] ?? '').toString();
          if (rowId == _payment['id'].toString()) continue;
          if (rowStatus == 'PO Rejected') continue;
          existingSpent += (row['invoice_amount'] as num?)?.toDouble() ?? 0.0;
        }
      }

      if (mounted) {
        setState(() {
          _payment = RecordMap.from(freshPayment);
          _documents =
              List<RecordMap>.from(freshPayment['payment_documents'] ?? []);
          _auditLogs = List<RecordMap>.from(logsRes);
          _projectBudget = budget;
          _existingCommitted = existingSpent;
          _isLoadingLogs = false;
          _isLoadingBudget = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingLogs = false;
          _isLoadingBudget = false;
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
    final String safeName = CodeGenerator.sanitizeFileName(file.name);

    setState(() => _isUploading = true);

    try {
      final storagePath =
          '${_payment['id']}/${DateTime.now().millisecondsSinceEpoch}_$safeName';

      await _supabase.storage.from('payment-docs').uploadBinary(
            storagePath,
            fileBytes,
            fileOptions: const FileOptions(upsert: true),
          );

      final publicUrl =
          _supabase.storage.from('payment-docs').getPublicUrl(storagePath);

      await _supabase.from('payment_documents').insert({
        'payment_id': _payment['id'],
        'doc_type': _selectedDocType,
        'file_name': file.name,
        'file_url': publicUrl,
        'uploaded_by': _userId,
      });

      await _logAudit(
        'DOC_UPLOADED',
        'Uploaded $_selectedDocType (${file.name})',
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

  // 1. MANAGER: Luluskan PO (dengan kawalan Over-Budget Override)
  Future<void> _managerApprovePo() async {
    final remarks = _controlRemarksCtrl.text.trim();

    if (_isOverBudget) {
      if (!_budgetOverrideConfirmed) {
        _showSnack(
          'Control Block: Tick the Over-Budget Override confirmation checkbox first.',
          isError: true,
        );
        return;
      }
      if (remarks.isEmpty) {
        _showSnack(
          'Control Block: Mandatory justification remarks required for Over-Budget approval.',
          isError: true,
        );
        return;
      }
    }

    setState(() => _isProcessing = true);
    try {
      final poNumber = await CodeGenerator.nextPoNumber();

      await _supabase.from('payments').update({
        'status': 'PO Approved',
        'po_number': poNumber,
        'approved_by_boss_id': _userId,
        'approved_by_boss_name': _userName,
        'boss_approved_at': DateTime.now().toIso8601String(),
        if (remarks.isNotEmpty) 'boss_remarks': remarks,
      }).eq('id', _payment['id']);

      final overAmount = _projectedTotal - _projectBudget;
      await _logAudit(
        _isOverBudget ? 'PO_APPROVED_OVER_BUDGET' : 'PO_APPROVED',
        _isOverBudget
            ? 'Manager ($_userName) approved OVER-BUDGET PO $poNumber (+${_currencyFormat.format(overAmount)} over budget) — Override Justification: $remarks'
            : 'Manager ($_userName) approved PO and generated $poNumber${remarks.isNotEmpty ? " — Remarks: $remarks" : ""}',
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

  // 2. MANAGER: Tolak PO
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

  // 3. PIC: Hantar DO & Invoice ke Accountant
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

      _showSnack('Submitted to Accountant for 3-Way Match & PV Preparation!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Submission error: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 4. ACCOUNTANT: Pulangkan ke PIC jika perlu penjelasan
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

  // 5. ACCOUNTANT: Sahkan 3-Way Match & Jana PV untuk Kelulusan Manager
  Future<void> _accountantIssuePvForManagerApproval() async {
    if (!_matchPo || !_matchDo || !_matchInvoice) {
      _showSnack(
        'Control Block: All 3-Way Matching checkboxes (PO, DO, Invoice) must be verified before submitting PV.',
        isError: true,
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final pvNumber = (_payment['pv_number'] != null &&
              _payment['pv_number'].toString().trim().isNotEmpty)
          ? _payment['pv_number'].toString()
          : await CodeGenerator.nextPvNumber();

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
      _showSnack('$pvNumber generated and sent to Manager for approval!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Error submitting PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 6. MANAGER: Luluskan PV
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
          'PV Approved! Accountant may now upload Proof of Payment and complete.');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Failed to approve PV: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // 7. MANAGER: Pulangkan PV ke Accountant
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

  // 8. ACCOUNTANT: Rekod Bayaran & Kunci Rekod (selepas PV Approved)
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

  Widget _buildBudgetImpactCard() {
    if (_isLoadingBudget) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: LinearProgressIndicator(),
      );
    }

    final double pct =
        _projectBudget > 0 ? (_projectedTotal / _projectBudget) * 100 : 0.0;
    final double overBy = _projectedTotal - _projectBudget;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _isOverBudget ? Colors.red.shade50 : Colors.green.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _isOverBudget ? Colors.red.shade400 : Colors.green.shade300,
          width: _isOverBudget ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _isOverBudget
                    ? Icons.warning_amber_rounded
                    : Icons.account_balance_wallet_outlined,
                color:
                    _isOverBudget ? Colors.red.shade800 : Colors.green.shade800,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _isOverBudget
                      ? 'OVER-BUDGET ALERT: Exceeds Project Budget by ${_currencyFormat.format(overBy)} (${pct.toStringAsFixed(1)}%)'
                      : 'Budget Impact Check: Within Budget (${pct.toStringAsFixed(1)}% Projected Utilization)',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: _isOverBudget
                        ? Colors.red.shade900
                        : Colors.green.shade900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 4,
            children: [
              Text('Project Budget: ${_currencyFormat.format(_projectBudget)}',
                  style: const TextStyle(fontSize: 12)),
              Text(
                  'Existing Committed: ${_currencyFormat.format(_existingCommitted)}',
                  style: const TextStyle(fontSize: 12)),
              Text('This PO: ${_currencyFormat.format(_thisPoAmount)}',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.bold)),
              Text(
                  'Projected Total: ${_currencyFormat.format(_projectedTotal)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: _isOverBudget
                        ? Colors.red.shade900
                        : Colors.green.shade900,
                  )),
            ],
          ),
          if (_isOverBudget) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: Colors.red.shade700,
              title: Text(
                'Confirm Executive Budget Override (Justification remarks required below)',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.red.shade900,
                ),
              ),
              value: _budgetOverrideConfirmed,
              onChanged: (val) =>
                  setState(() => _budgetOverrideConfirmed = val ?? false),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = (_payment['status'] ?? 'Pending PO Approval').toString();
    final amount = _thisPoAmount;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-').toString();
    final isLocked = status == 'Paid & Completed' || status == 'PO Rejected';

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
                        _infoItem('Due Date',
                            (_payment['due_date'] ?? '-').toString()),
                        _infoItem('Current Stage', status),
                        _infoItem(
                          'Official PO No.',
                          (_payment['po_number'] ?? 'Pending Manager Approval')
                              .toString(),
                        ),
                        _infoItem(
                          'Official PV No.',
                          (_payment['pv_number'] ?? 'Pending Accountant PV')
                              .toString(),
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
                        key: ValueKey(_selectedDocType),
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
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final log = _auditLogs[i];
                      final created = (log['created_at'] ?? '').toString();
                      final shortTime =
                          created.length >= 16 ? created.substring(0, 16) : created;
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.history, size: 18),
                        title: Text((log['description'] ?? '').toString(),
                            style: const TextStyle(fontSize: 12)),
                        subtitle: Text(
                          'By ${log['performed_by_name'] ?? 'Staff'} • $shortTime',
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
    // PANEL 1: MANAGER PO APPROVAL + OVER-BUDGET GUARD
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
            const SizedBox(height: 10),
            _buildBudgetImpactCard(),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: InputDecoration(
                labelText: _isOverBudget
                    ? 'Over-Budget Justification Remarks (Mandatory) *'
                    : 'Manager Remarks (Required if rejecting)',
                border: const OutlineInputBorder(),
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
                  onPressed: (_isProcessing ||
                          (_isOverBudget && !_budgetOverrideConfirmed))
                      ? null
                      : _managerApprovePo,
                  icon: const Icon(Icons.check_circle),
                  label: Text(_isOverBudget
                      ? 'Approve Over-Budget PO'
                      : 'Approve PO & Generate PO No.'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isOverBudget
                        ? Colors.red.shade700
                        : Colors.purple.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // PANEL 2: PIC UPLOAD DO & INVOICE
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
              'Upload both Delivery Order (DO) and Supplier Invoice above, then submit to Accountant for 3-Way Match & Payment Voucher preparation.',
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

    // PANEL 3: ACCOUNTANT 3-WAY MATCH & ROUTE PV TO MANAGER
    if (_userRole == 'accountant' &&
        (status == 'Pending Accountant Verification' ||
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
                labelText: 'Accountant Remarks / Clarification Note',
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
                  icon: const Icon(Icons.send),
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

    // PANEL 4: MANAGER PV APPROVAL
    if (_isManager && status == 'Pending PV Approval') {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.indigo.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.indigo.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Manager Payment Voucher Approval (${_payment['pv_number'] ?? 'PV'})',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.indigo.shade800),
            ),
            const SizedBox(height: 6),
            Text(
              '3-Way Match verified by ${_payment['verified_by_accountant_name'] ?? 'Accountant'}. Authorize this PV so Accountant can release bank payment.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Manager PV Remarks (Required if returning)',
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
                  icon: const Icon(Icons.verified),
                  label: const Text('Approve PV'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.indigo.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // PANEL 5: ACCOUNTANT COMPLETE PAYMENT (ONLY AFTER PV APPROVED)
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
              'Final Payment Disbursement (${_payment['pv_number'] ?? 'PV'} Approved)',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Colors.green.shade800),
            ),
            const SizedBox(height: 6),
            Text(
              'PV authorized by ${_payment['pv_approved_by_name'] ?? 'Manager'}. Upload Proof of Payment / Official Receipt above, then lock this record as Paid & Completed.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Bank Transfer Reference / Payment Remarks',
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
                icon: const Icon(Icons.lock_outline),
                label: const Text('Complete Payment & Lock'),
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

    // DEFAULT STATUS BANNER
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            status == 'Paid & Completed' ? Icons.lock : Icons.hourglass_bottom,
            size: 18,
            color: Colors.black54,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              status == 'Paid & Completed'
                  ? 'Record Verified & Locked. Official Voucher ${_payment['pv_number'] ?? ''} approved by ${_payment['pv_approved_by_name'] ?? 'Manager'} and paid by ${_payment['verified_by_accountant_name'] ?? 'Accountant'}.'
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