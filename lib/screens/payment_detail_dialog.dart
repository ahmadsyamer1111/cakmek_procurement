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

  double _projectBudget = 0.0;
  double _projectCommittedExcludingCurrent = 0.0;
  bool _isLoadingBudget = true;
  bool _budgetOverrideConfirmed = false;

  String _selectedDocType = 'Quotation';
  bool _isUploading = false;
  bool _isProcessing = false;
  bool _isLoadingLogs = true;
  String? _dialogError;

  final _controlRemarksCtrl = TextEditingController();
  final _transactionIdCtrl = TextEditingController();
  bool _matchPo = false;
  bool _matchDo = false;
  bool _matchInvoice = false;

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  bool get _isManager => _userRole == 'manager' || _userRole == 'boss';
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName =>
      (widget.currentUserProfile['full_name'] ?? 'Staff').toString();

  double get _currentAmount =>
      (_payment['invoice_amount'] as num?)?.toDouble() ?? 0.0;

  double get _projectedTotalSpend =>
      _projectCommittedExcludingCurrent + _currentAmount;

  double get _remainingBeforeThis =>
      _projectBudget - _projectCommittedExcludingCurrent;

  double get _overBudgetAmount => _projectedTotalSpend - _projectBudget;

  bool get _isOverBudget =>
      _projectBudget > 0 && _projectedTotalSpend > _projectBudget;

  bool get _isHighBudgetUtilization =>
      _projectBudget > 0 &&
      !_isOverBudget &&
      _projectedUtilizationPct >= 80.0;

  double get _projectedUtilizationPct =>
      _projectBudget > 0 ? (_projectedTotalSpend / _projectBudget) * 100 : 0.0;

  bool _hasDocType(String docType) {
    return _documents.any(
      (d) => (d['doc_type'] ?? '').toString().toLowerCase() ==
          docType.toLowerCase(),
    );
  }

  List<RecordMap> _docsByType(String docType) {
    return _documents
        .where(
          (d) => (d['doc_type'] ?? '').toString().toLowerCase() ==
              docType.toLowerCase(),
        )
        .toList();
  }

  /// Kawal jenis dokumen yang dibenarkan ikut peringkat status:
  /// - Proof of Payment & Official Receipt HANYA dibuka selepas Manager luluskan PV ('PV Approved').
  /// - Payment Voucher (PV) dibuka untuk Accountant semasa 'Pending Accountant Verification'.
  List<String> _availableDocTypes(String status) {
    if (_userRole == 'pic') {
      return [
        'Quotation',
        'Purchase Requisition (PR)',
        'Purchase Order (PO)',
        'Delivery Order (DO)',
        'Invoice',
      ];
    }

    if (_userRole == 'accountant') {
      if (status == 'PV Approved') {
        return [
          'Proof of Payment',
          'Official Receipt',
          'Payment Voucher (PV)',
        ];
      }
      return [
        'Payment Voucher (PV)',
        'Quotation',
        'Purchase Requisition (PR)',
        'Purchase Order (PO)',
        'Delivery Order (DO)',
        'Invoice',
      ];
    }

    return [
      'Quotation',
      'Purchase Requisition (PR)',
      'Purchase Order (PO)',
      'Delivery Order (DO)',
      'Invoice',
      'Payment Voucher (PV)',
    ];
  }

  void _syncSelectedDocType(String status) {
    final options = _availableDocTypes(status);
    if (status == 'PO Approved' && options.contains('Delivery Order (DO)')) {
      _selectedDocType = 'Delivery Order (DO)';
    } else if (status == 'Pending Accountant Verification' &&
        options.contains('Payment Voucher (PV)')) {
      _selectedDocType = 'Payment Voucher (PV)';
    } else if (status == 'PV Approved' &&
        options.contains('Proof of Payment')) {
      _selectedDocType = 'Proof of Payment';
    } else if (!options.contains(_selectedDocType)) {
      _selectedDocType = options.first;
    }
  }

  @override
  void initState() {
    super.initState();
    _payment = RecordMap.from(widget.payment);
    _documents = List<RecordMap>.from(_payment['payment_documents'] ?? []);
    _matchPo = _payment['match_po'] == true;
    _matchDo = _payment['match_do'] == true;
    _matchInvoice = _payment['match_invoice'] == true;
    _transactionIdCtrl.text = (_payment['transaction_id'] ?? '').toString();

    final status = (_payment['status'] ?? 'Pending PO Approval').toString();
    _syncSelectedDocType(status);
    _fetchDetailsAndLogs();
  }

  @override
  void dispose() {
    _controlRemarksCtrl.dispose();
    _transactionIdCtrl.dispose();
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

        for (final row in projPaymentsRes) {
          final rowId = row['id']?.toString();
          final rowStatus = (row['status'] ?? '').toString();
          if (rowId == _payment['id'].toString()) continue;
          if (rowStatus == 'PO Rejected' || rowStatus == 'Rejected') continue;
          committedOther += (row['invoice_amount'] as num?)?.toDouble() ?? 0.0;
        }
      }

      final logsRes = await _supabase
          .from('audit_logs')
          .select()
          .eq('payment_id', _payment['id'])
          .order('created_at', ascending: false);

      if (mounted) {
        final updatedStatus =
            (freshPayment['status'] ?? 'Pending PO Approval').toString();
        setState(() {
          _payment = RecordMap.from(freshPayment);
          _documents =
              List<RecordMap>.from(freshPayment['payment_documents'] ?? []);
          _auditLogs = List<RecordMap>.from(logsRes);
          _matchPo = _payment['match_po'] == true || _matchPo;
          _matchDo = _payment['match_do'] == true || _matchDo;
          _matchInvoice = _payment['match_invoice'] == true || _matchInvoice;
          _projectBudget = projBudget;
          _projectCommittedExcludingCurrent = committedOther;
          _isLoadingBudget = false;
          _isLoadingLogs = false;
          _syncSelectedDocType(updatedStatus);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingBudget = false;
          _isLoadingLogs = false;
          _dialogError = 'Failed to load full record details: $e';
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
    final docTypeToUpload = overrideDocType ?? _selectedDocType;
    final currentStatus =
        (_payment['status'] ?? 'Pending PO Approval').toString();

    if ((docTypeToUpload == 'Proof of Payment' ||
            docTypeToUpload == 'Official Receipt') &&
        currentStatus != 'PV Approved') {
      _showSnack(
        'Control Block: Proof of Payment can only be uploaded AFTER Manager approves the Payment Voucher (PV).',
        isError: true,
      );
      return;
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
        docTypeToUpload.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');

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
        'doc_type': docTypeToUpload,
        'file_name': originalName,
        'file_url': publicUrl,
        'uploaded_by': _userId,
      });

      await _logAudit(
        'DOC_UPLOADED',
        'Uploaded $docTypeToUpload ($originalName)',
      );

      _showSnack('$docTypeToUpload uploaded successfully!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Upload failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _managerApprovePo() async {
    final remarks = _controlRemarksCtrl.text.trim();

    if (_isOverBudget && !_budgetOverrideConfirmed) {
      _showSnack(
        'Budget Control Block: Please tick the Budget Override acknowledgment checkbox before approving an over-budget PO.',
        isError: true,
      );
      return;
    }

    if (_isOverBudget && remarks.isEmpty) {
      _showSnack(
        'Budget Control Block: Manager justification remarks are required when approving an over-budget PO.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });

    try {
      final poNumber = (_payment['po_number'] ?? '').toString().trim().isNotEmpty
          ? _payment['po_number'].toString()
          : await CodeGenerator.nextPoNumber();

      final String overrideNote = _isOverBudget
          ? '[BUDGET OVERRIDE +${_currencyFormat.format(_overBudgetAmount)}] '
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
    if (!_hasDocType('Delivery Order (DO)') || !_hasDocType('Invoice')) {
      _showSnack(
        'Control Block: You must upload BOTH "Delivery Order (DO)" and "Invoice" before submitting to Accountant.',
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

      _showSnack('Submitted to Accountant for 3-Way Match & PV Upload!');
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

  Future<void> _accountantSubmitPvForManagerApproval() async {
    if (!_matchPo || !_matchDo || !_matchInvoice) {
      _showSnack(
        'Control Block: All 3-Way Matching checkboxes (PO, DO, Invoice) must be verified before submitting PV.',
        isError: true,
      );
      return;
    }

    if (!_hasDocType('Payment Voucher (PV)')) {
      _showSnack(
        'Control Block: You must upload the "Payment Voucher (PV)" document before submitting to Manager for approval.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
    try {
      final pvNumber = (_payment['pv_number'] ?? '').toString().trim().isNotEmpty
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
        'Accountant ($_userName) completed 3-Way Match, uploaded PV document, generated $pvNumber, and routed to Manager for PV Approval.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('$pvNumber submitted to Manager for PV approval!');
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
        'PV Approved! Accountant may now proceed to pay and upload Proof of Payment.',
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
    final hasProof = _hasDocType('Proof of Payment') ||
        _hasDocType('Official Receipt');

    if (!hasProof) {
      _showSnack(
        'Control Block: You must upload "Proof of Payment" (or Official Receipt) before completing payment.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _dialogError = null;
    });
    try {
      final txId = _transactionIdCtrl.text.trim();
      final remarks = _controlRemarksCtrl.text.trim();
      final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

      await _supabase.from('payments').update({
        'status': 'Paid & Completed',
        'actual_payment_date': todayStr,
        'paid_amount': _currentAmount,
        'paid_by_id': _userId,
        if (txId.isNotEmpty) 'transaction_id': txId,
        if (remarks.isNotEmpty) 'remarks': remarks,
      }).eq('id', _payment['id']);

      await _logAudit(
        'PAYMENT_COMPLETED',
        'Accountant ($_userName) uploaded Proof of Payment and completed disbursement${txId.isNotEmpty ? " (Ref: $txId)" : ""}. Record locked.',
      );

      _controlRemarksCtrl.clear();
      _showSnack('Payment completed and record is now locked!');
      await _fetchDetailsAndLogs();
      widget.onUpdated();
    } catch (e) {
      _showSnack('Failed to complete payment: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _previewDocument(RecordMap doc) {
    final url = (doc['file_url'] ?? '').toString();
    final name = (doc['file_name'] ?? 'Document').toString();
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

  Widget _buildBudgetWarningCard() {
    if (_isLoadingBudget) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: LinearProgressIndicator(),
      );
    }

    if (_projectBudget <= 0) {
      return const SizedBox.shrink();
    }

    final Color borderColor = _isOverBudget
        ? Colors.red.shade700
        : (_isHighBudgetUtilization
            ? Colors.orange.shade700
            : Colors.green.shade600);
    final Color bgColor = _isOverBudget
        ? Colors.red.shade50
        : (_isHighBudgetUtilization
            ? Colors.orange.shade50
            : Colors.green.shade50);
    final IconData icon = _isOverBudget
        ? Icons.error_outline
        : (_isHighBudgetUtilization
            ? Icons.warning_amber_rounded
            : Icons.check_circle_outline);
    final String title = _isOverBudget
        ? 'OVER-BUDGET WARNING! (${_projectedUtilizationPct.toStringAsFixed(1)}% of Project Budget)'
        : (_isHighBudgetUtilization
            ? 'HIGH BUDGET UTILIZATION WARNING (${_projectedUtilizationPct.toStringAsFixed(1)}%)'
            : 'Budget Impact Check — Within Budget (${_projectedUtilizationPct.toStringAsFixed(1)}%)');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: _isOverBudget ? 1.8 : 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: borderColor, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: borderColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _miniMetric('Project Budget', _currencyFormat.format(_projectBudget)),
              _miniMetric(
                'Existing Committed',
                _currencyFormat.format(_projectCommittedExcludingCurrent),
              ),
              _miniMetric('This PO Request', _currencyFormat.format(_currentAmount)),
              _miniMetric(
                'Projected Total',
                _currencyFormat.format(_projectedTotalSpend),
                valueColor: borderColor,
              ),
              _miniMetric(
                _isOverBudget ? 'Exceeds Budget By' : 'Remaining After PO',
                _currencyFormat.format(
                  _isOverBudget
                      ? _overBudgetAmount
                      : (_projectBudget - _projectedTotalSpend),
                ),
                valueColor: borderColor,
              ),
            ],
          ),
          if (_isOverBudget) ...[
            const Divider(height: 16),
            Text(
              'Approving this PO will exceed the allocated project budget by ${_currencyFormat.format(_overBudgetAmount)} (remaining before this PO: ${_currencyFormat.format(_remainingBeforeThis)}).',
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.red.shade900,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeColor: Colors.red.shade700,
              title: Text(
                'I acknowledge this project will be OVER BUDGET and authorize a Budget Override (justification remarks required below).',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.red.shade900,
                ),
              ),
              value: _budgetOverrideConfirmed,
              onChanged: (v) =>
                  setState(() => _budgetOverrideConfirmed = v ?? false),
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniMetric(String label, String value, {Color? valueColor}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: valueColor ?? Colors.black87,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = (_payment['status'] ?? 'Pending PO Approval').toString();
    final amount = _currentAmount;
    final projectLabel = _payment['projects'] != null
        ? '${_payment['projects']['project_code']} - ${_payment['projects']['project_name']}'
        : (_payment['project_ref'] ?? '-').toString();
    final isLocked = status == 'Paid & Completed' ||
        status == 'PV Issued / Paid' ||
        status == 'PO Rejected' ||
        status == 'Rejected';

    final docTypeOptions = _availableDocTypes(status);
    final safeSelectedDocType = docTypeOptions.contains(_selectedDocType)
        ? _selectedDocType
        : docTypeOptions.first;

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
        width: 740,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_dialogError != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade400),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error, color: Colors.red.shade700, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _dialogError!,
                          style: TextStyle(
                            color: Colors.red.shade900,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
                        _infoItem(
                            'Due Date', (_payment['due_date'] ?? '-').toString()),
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
                        if ((_payment['transaction_id'] ?? '')
                            .toString()
                            .isNotEmpty)
                          _infoItem(
                            'Bank Transaction ID',
                            _payment['transaction_id'].toString(),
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
                        'Accountant Remarks: ${_payment['remarks']}',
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
                        key: ValueKey('$status-$safeSelectedDocType'),
                        initialValue: safeSelectedDocType,
                        decoration: const InputDecoration(
                          labelText: 'Document Type',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        items: docTypeOptions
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
                      onPressed:
                          _isUploading ? null : () => _pickAndUploadDocument(),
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
                        title: Text((log['description'] ?? '').toString(),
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
    // 1. MANAGER — PO APPROVAL (+ OVER-BUDGET WARNING)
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
            _buildBudgetWarningCard(),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: InputDecoration(
                labelText: _isOverBudget
                    ? 'Manager Remarks (REQUIRED for Over-Budget Override or Rejection)'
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
                  onPressed: _isProcessing ? null : _managerApprovePo,
                  icon: Icon(_isOverBudget
                      ? Icons.warning_amber
                      : Icons.check_circle),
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

    // 2. PIC — DO & INVOICE SUBMISSION
    if (_userRole == 'pic' &&
        (status == 'PO Approved' || status == 'Needs Clarification')) {
      final hasDo = _hasDocType('Delivery Order (DO)');
      final hasInv = _hasDocType('Invoice');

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
              'Upload both Delivery Order (DO) and Supplier Invoice, then submit to Accountant for 3-Way Match & Payment Voucher preparation.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _requirementChip('Delivery Order (DO)', hasDo),
                _requirementChip('Invoice', hasInv),
              ],
            ),
            const SizedBox(height: 12),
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

    // 3. ACCOUNTANT — 3-WAY MATCHING & MANDATORY PV UPLOAD
    if (_userRole == 'accountant' &&
        status == 'Pending Accountant Verification') {
      final pvDocs = _docsByType('Payment Voucher (PV)');
      final hasPv = pvDocs.isNotEmpty;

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
              'Accountant 3-Way Matching & Payment Voucher (PV) Upload',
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
            const Divider(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: hasPv ? Colors.green.shade50 : Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: hasPv ? Colors.green.shade400 : Colors.amber.shade600,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    hasPv ? Icons.check_circle : Icons.upload_file,
                    color: hasPv ? Colors.green.shade700 : Colors.amber.shade900,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasPv
                              ? 'Payment Voucher (PV) Attached (${pvDocs.length} file)'
                              : 'Payment Voucher (PV) Upload — REQUIRED',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: hasPv
                                ? Colors.green.shade900
                                : Colors.amber.shade900,
                          ),
                        ),
                        Text(
                          hasPv
                              ? 'Latest: ${pvDocs.last['file_name']}'
                              : 'Upload the prepared PV document (PDF/Image) before submitting to Manager.',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isUploading
                        ? null
                        : () => _pickAndUploadDocument(
                              overrideDocType: 'Payment Voucher (PV)',
                            ),
                    icon: const Icon(Icons.upload, size: 18),
                    label: Text(hasPv ? 'Upload New PV' : 'Upload PV'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Accountant Control Remarks (Required if flagging clarification)',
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
                      : _accountantSubmitPvForManagerApproval,
                  icon: const Icon(Icons.verified),
                  label: const Text('Submit 3-Way Match & PV to Manager'),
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

    // 4. MANAGER — PV APPROVAL
    if (_isManager && status == 'Pending PV Approval') {
      final pvDocs = _docsByType('Payment Voucher (PV)');

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.deepPurple.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.deepPurple.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Manager Payment Voucher (PV) Approval — ${_payment['pv_number'] ?? ''}',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: Colors.deepPurple.shade800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '3-Way Match verified by ${_payment['verified_by_accountant_name'] ?? 'Accountant'}. Review the uploaded Payment Voucher below before authorizing disbursement.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _requirementChip('PO Matched', _payment['match_po'] == true),
                _requirementChip('DO Matched', _payment['match_do'] == true),
                _requirementChip(
                    'Invoice Matched', _payment['match_invoice'] == true),
              ],
            ),
            if (pvDocs.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: pvDocs.map((doc) {
                  return ActionChip(
                    backgroundColor: Colors.white,
                    avatar: const Icon(Icons.receipt_long,
                        size: 16, color: Colors.deepPurple),
                    label: Text('Inspect PV: ${doc['file_name']}'),
                    onPressed: () => _previewDocument(doc),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Manager PV Remarks (Required if returning to Accountant)',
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
                  icon: const Icon(Icons.thumb_up_alt_outlined),
                  label: const Text('Approve PV'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.deepPurple.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // 5. ACCOUNTANT — PROOF OF PAYMENT & COMPLETE PAYMENT (HANYA SELEPAS PV APPROVED)
    if (_userRole == 'accountant' && status == 'PV Approved') {
      final proofDocs = [
        ..._docsByType('Proof of Payment'),
        ..._docsByType('Official Receipt'),
      ];
      final hasProof = proofDocs.isNotEmpty;

      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.green.shade400),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Final Disbursement & Proof of Payment (${_payment['pv_number'] ?? ''})',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: Colors.green.shade900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'PV Approved by ${_payment['pv_approved_by_name'] ?? 'Manager'}. Execute bank transfer, upload Proof of Payment below, and complete the record.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: hasProof ? Colors.white : Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: hasProof ? Colors.green.shade500 : Colors.amber.shade600,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    hasProof ? Icons.check_circle : Icons.receipt,
                    color:
                        hasProof ? Colors.green.shade700 : Colors.amber.shade900,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasProof
                              ? 'Proof of Payment Attached (${proofDocs.length} file)'
                              : 'Proof of Payment Upload — REQUIRED',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: hasProof
                                ? Colors.green.shade900
                                : Colors.amber.shade900,
                          ),
                        ),
                        Text(
                          hasProof
                              ? 'Latest: ${proofDocs.last['file_name']}'
                              : 'Upload bank transfer slip / official receipt to unlock Complete Payment.',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isUploading
                        ? null
                        : () => _pickAndUploadDocument(
                              overrideDocType: 'Proof of Payment',
                            ),
                    icon: const Icon(Icons.upload, size: 18),
                    label: Text(hasProof ? 'Upload Another' : 'Upload Proof'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _transactionIdCtrl,
              decoration: const InputDecoration(
                labelText: 'Bank Transaction ID / Reference (Recommended)',
                border: OutlineInputBorder(),
                fillColor: Colors.white,
                filled: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controlRemarksCtrl,
              decoration: const InputDecoration(
                labelText: 'Payment Settlement Remarks (Optional)',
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
                label: const Text('Complete Payment & Lock Record'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade800,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 6. STATUS MENUNGGU / DIKUNCI
    final bool isDone =
        status == 'Paid & Completed' || status == 'PV Issued / Paid';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDone ? Colors.green.shade50 : Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDone ? Colors.green.shade300 : Colors.grey.shade400,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isDone ? Icons.lock : Icons.hourglass_bottom,
            size: 18,
            color: isDone ? Colors.green.shade800 : Colors.black54,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isDone
                  ? 'Paid & Completed (Record Locked). Voucher ${_payment['pv_number'] ?? ''} approved by ${_payment['pv_approved_by_name'] ?? 'Manager'}.'
                  : 'Current Stage: $status. Waiting for the assigned role to complete the next control step.',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _requirementChip(String label, bool completed) {
    return Chip(
      visualDensity: VisualDensity.compact,
      backgroundColor: completed ? Colors.green.shade100 : Colors.red.shade50,
      avatar: Icon(
        completed ? Icons.check_circle : Icons.cancel,
        size: 16,
        color: completed ? Colors.green.shade800 : Colors.red.shade700,
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: completed ? Colors.green.shade900 : Colors.red.shade900,
        ),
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