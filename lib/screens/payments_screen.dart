import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'payment_detail_dialog.dart';

typedef RecordMap = Map<String, dynamic>;

class PaymentsScreen extends StatefulWidget {
  final RecordMap currentUserProfile;

  const PaymentsScreen({super.key, required this.currentUserProfile});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  final _supabase = Supabase.instance.client;
  final _currencyFormat = NumberFormat.currency(locale: 'en_MY', symbol: 'RM ');

  List<RecordMap> _payments = [];
  List<RecordMap> _projects = [];
  List<RecordMap> _staffList = [];

  bool _isLoading = true;
  String _statusFilter = 'All';
  String? _projectFilterId;

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => widget.currentUserProfile['id'] ?? '';
  String get _userName => widget.currentUserProfile['full_name'] ?? 'Staff';

  final List<String> _filterOptions = [
    'All',
    'Pending PO Approval',
    'PO Approved',
    'Pending Accountant Verification',
    'Pending PV Approval',
    'PV Approved',
    'Needs Clarification',
    'Paid & Completed',
    'PO Rejected',
  ];

  @override
  void initState() {
    super.initState();
    _fetchInitialData();
  }

  Future<void> _fetchInitialData() async {
    setState(() => _isLoading = true);
    try {
      final paymentsRes = await _supabase
          .from('payments')
          .select(
              '*, projects(id, project_code, project_name), payment_documents(id, doc_type, file_name, file_url, uploaded_at)')
          .order('created_at', ascending: false);

      final projectsRes = await _supabase
          .from('projects')
          .select()
          .order('project_code', ascending: true);

      final staffRes = await _supabase
          .from('profiles')
          .select('id, full_name, role')
          .order('full_name', ascending: true);

      List<RecordMap> allProjects = List<RecordMap>.from(projectsRes);
      List<RecordMap> allPayments = List<RecordMap>.from(paymentsRes);

      if (_userRole == 'pic') {
        allProjects = allProjects.where((proj) {
          final assigned = List<String>.from(proj['assigned_pic_ids'] ?? []);
          return assigned.contains(_userId);
        }).toList();

        final allowedProjectIds = allProjects.map((p) => p['id']).toSet();
        allPayments = allPayments.where((pay) {
          return pay['pic_id'] == _userId ||
              allowedProjectIds.contains(pay['project_id']);
        }).toList();
      }

      if (mounted) {
        setState(() {
          _payments = allPayments;
          _projects = allProjects;
          _staffList = List<RecordMap>.from(staffRes);
          if (_projectFilterId != null &&
              !allProjects.any((p) => p['id'] == _projectFilterId)) {
            _projectFilterId = null;
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        _showSnack('Error loading records: $e', isError: true);
      }
    }
  }

  Future<void> _logAudit({
    required String paymentId,
    required String actionType,
    required String description,
  }) async {
    await _supabase.from('audit_logs').insert({
      'payment_id': paymentId,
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

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Paid & Completed':
      case 'PV Issued / Paid':
      case 'Verified':
        return Colors.green.shade700;
      case 'Pending PO Approval':
      case 'Pending PV Approval':
        return Colors.purple.shade700;
      case 'PO Approved':
      case 'PV Approved':
        return Colors.indigo.shade700;
      case 'Pending Accountant Verification':
      case 'Pending 3-Way Match':
      case 'Paid - Pending Verification':
        return Colors.blue.shade700;
      case 'Needs Clarification':
        return Colors.orange.shade800;
      case 'PO Rejected':
        return Colors.red.shade700;
      default:
        return Colors.grey.shade700;
    }
  }

  List<RecordMap> get _filteredPayments {
    return _payments.where((p) {
      final matchesProject =
          _projectFilterId == null || p['project_id'] == _projectFilterId;
      final status = p['status'] ?? 'Pending PO Approval';
      final matchesStatus =
          _statusFilter == 'All' || status == _statusFilter;
      return matchesProject && matchesStatus;
    }).toList();
  }

  void _openCreatePoRequestDialog() {
    final selectableProjects =
        _projects.where((p) => p['status'] == 'Active').toList();

    if (selectableProjects.isEmpty) {
      _showSnack(
        _userRole == 'pic'
            ? 'No active projects assigned to you. Ask Accountant or Manager to assign a project first.'
            : 'Please create an Active project in the Projects tab first.',
        isError: true,
      );
      return;
    }

    final refCtrl = TextEditingController(
      text:
          'REQ-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}',
    );
    final supplierCtrl = TextEditingController();
    final quoteNoCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final remarksCtrl = TextEditingController();

    String selectedProjectId = selectableProjects.first['id'];
    DateTime requestDate = DateTime.now();
    DateTime dueDate = DateTime.now().add(const Duration(days: 14));

    String? selectedPicId = _staffList.any((s) => s['id'] == _userId)
        ? _userId
        : (_staffList.isNotEmpty ? _staffList.first['id'] : null);

    final List<String> allDocOptions = [
      'Quotation',
      'Purchase Requisition (PR)',
      'Purchase Order (PO)',
      'Delivery Order (DO)',
      'Invoice',
      'Official Receipt',
      'Proof of Payment',
    ];
    final Set<String> selectedRequiredDocs = {
      'Quotation',
      'Purchase Requisition (PR)',
      'Purchase Order (PO)',
      'Delivery Order (DO)',
      'Invoice',
      'Proof of Payment',
    };

    XFile? selectedQuotationFile;
    XFile? selectedPrFile;
    XFile? selectedPoFile;
    bool isSaving = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final attachedCount = [
            selectedQuotationFile,
            selectedPrFile,
            selectedPoFile,
          ].where((f) => f != null).length;

          final allThreeDocsAttached = attachedCount == 3;

          Widget buildDocUploadTile({
            required String label,
            required XFile? file,
            required ValueChanged<XFile> onPicked,
          }) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton.icon(
                onPressed: isSaving
                    ? null
                    : () async {
                        const typeGroup = XTypeGroup(
                          label: 'Documents & Images',
                          extensions: ['pdf', 'png', 'jpg', 'jpeg'],
                        );
                        final picked =
                            await openFile(acceptedTypeGroups: [typeGroup]);
                        if (picked != null) {
                          setDialogState(() => onPicked(picked));
                        }
                      },
                icon: Icon(
                  file != null ? Icons.check_circle : Icons.upload_file,
                  color: file != null
                      ? Colors.green.shade700
                      : const Color(0xFF1E3A8A),
                ),
                label: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    file != null
                        ? '$label: ${file.name}'
                        : 'Upload $label (PDF / Image) *',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  alignment: Alignment.centerLeft,
                  side: BorderSide(
                    color: file != null
                        ? Colors.green.shade600
                        : Colors.grey.shade400,
                  ),
                ),
              ),
            );
          }

          return AlertDialog(
            title: const Text('New PO / Expense Request'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.purple.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.purple.shade200),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.info_outline,
                              size: 18, color: Colors.purple),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Control Rule: All 3 documents (Quotation, PR, and PO) are mandatory before submitting to Manager for authorization.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedProjectId,
                      decoration: const InputDecoration(
                        labelText: 'Select Authorized Project *',
                        border: OutlineInputBorder(),
                      ),
                      items: selectableProjects.map((proj) {
                        return DropdownMenuItem<String>(
                          value: proj['id'],
                          child: Text(
                            '${proj["project_code"]} - ${proj["project_name"]}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedProjectId = val);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: refCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Request Ref *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: quoteNoCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Quotation / Ref No. *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: supplierCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Supplier / Subcontractor Name *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Requested Amount (RM) *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.event_available, size: 16),
                            label: Text(
                              'Payment Due: ${DateFormat('dd MMM yyyy').format(dueDate)}',
                            ),
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: dueDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null) {
                                setDialogState(() => dueDate = picked);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Scope of Work / Material Description *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedPicId,
                      decoration: const InputDecoration(
                        labelText: 'Requesting PIC',
                        border: OutlineInputBorder(),
                      ),
                      items: _staffList.map((staff) {
                        final roleLabel =
                            (staff['role'] as String).toUpperCase() == 'BOSS'
                                ? 'MANAGER'
                                : (staff['role'] as String).toUpperCase();
                        return DropdownMenuItem<String>(
                          value: staff['id'],
                          child: Text(
                            '${staff["full_name"]} ($roleLabel)',
                          ),
                        );
                      }).toList(),
                      onChanged: _userRole == 'pic'
                          ? null
                          : (val) => setDialogState(() => selectedPicId = val),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Mandatory Documents Before Submission *',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: allThreeDocsAttached
                                ? Colors.green.shade100
                                : Colors.orange.shade100,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$attachedCount / 3 Attached',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: allThreeDocsAttached
                                  ? Colors.green.shade900
                                  : Colors.orange.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    buildDocUploadTile(
                      label: '1. Quotation',
                      file: selectedQuotationFile,
                      onPicked: (f) => selectedQuotationFile = f,
                    ),
                    buildDocUploadTile(
                      label: '2. Purchase Requisition (PR)',
                      file: selectedPrFile,
                      onPicked: (f) => selectedPrFile = f,
                    ),
                    buildDocUploadTile(
                      label: '3. Purchase Order (PO)',
                      file: selectedPoFile,
                      onPicked: (f) => selectedPoFile = f,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Required Control Checklist:',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: allDocOptions.map((doc) {
                        final isSelected = selectedRequiredDocs.contains(doc);
                        return FilterChip(
                          label:
                              Text(doc, style: const TextStyle(fontSize: 12)),
                          selected: isSelected,
                          onSelected: (val) {
                            setDialogState(() {
                              if (val) {
                                selectedRequiredDocs.add(doc);
                              } else {
                                selectedRequiredDocs.remove(doc);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: remarksCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Justification / Remarks for Manager',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E3A8A),
                  foregroundColor: Colors.white,
                ),
                onPressed: (isSaving || !allThreeDocsAttached)
                    ? null
                    : () async {
                        final supplier = supplierCtrl.text.trim();
                        final quoteNo = quoteNoCtrl.text.trim();
                        final amount = double.tryParse(amountCtrl.text.trim());

                        if (supplier.isEmpty ||
                            quoteNo.isEmpty ||
                            amount == null) {
                          _showSnack(
                            'Please fill in Supplier, Quotation/Ref No., and valid Amount.',
                            isError: true,
                          );
                          return;
                        }

                        setDialogState(() => isSaving = true);

                        try {
                          final selectedProj = selectableProjects.firstWhere(
                            (p) => p['id'] == selectedProjectId,
                          );
                          final selectedStaff = _staffList.firstWhere(
                            (s) => s['id'] == selectedPicId,
                            orElse: () => {'full_name': 'Staff'},
                          );

                          final inserted = await _supabase
                              .from('payments')
                              .insert({
                                'payment_ref': refCtrl.text.trim(),
                                'project_id': selectedProjectId,
                                'project_ref': selectedProj['project_code'],
                                'supplier_name': supplier,
                                'invoice_number': quoteNo,
                                'description': descCtrl.text.trim(),
                                'invoice_amount': amount,
                                'invoice_date': DateFormat('yyyy-MM-dd')
                                    .format(requestDate),
                                'due_date':
                                    DateFormat('yyyy-MM-dd').format(dueDate),
                                'pic_id': selectedPicId,
                                'pic_name': selectedStaff['full_name'],
                                'status': 'Pending PO Approval',
                                'remarks': remarksCtrl.text.trim(),
                                'required_docs': selectedRequiredDocs.toList(),
                                'created_by': _userId,
                              })
                              .select()
                              .single();

                          final mandatoryUploads = [
                            {
                              'doc_type': 'Quotation',
                              'file': selectedQuotationFile!,
                            },
                            {
                              'doc_type': 'Purchase Requisition (PR)',
                              'file': selectedPrFile!,
                            },
                            {
                              'doc_type': 'Purchase Order (PO)',
                              'file': selectedPoFile!,
                            },
                          ];

                          final String recId = inserted['id'].toString();
                          final String payRef =
                              inserted['payment_ref'].toString();
                          final String projCode =
                              selectedProj['project_code'].toString();

                          for (final item in mandatoryUploads) {
                            final XFile docFile = item['file'] as XFile;
                            final String docType = item['doc_type'] as String;
                            final Uint8List fileBytes =
                                await docFile.readAsBytes();
                            final String fileName = docFile.name;
                            final String safePrefix =
                                docType.split(' ').first;
                            final int ts =
                                DateTime.now().millisecondsSinceEpoch;
                            final String storagePath =
                                '$recId/${ts}_${safePrefix}_$fileName';

                            await _supabase.storage
                                .from('payment-docs')
                                .uploadBinary(storagePath, fileBytes);

                            final publicUrl = _supabase.storage
                                .from('payment-docs')
                                .getPublicUrl(storagePath);

                            await _supabase.from('payment_documents').insert({
                              'payment_id': recId,
                              'doc_type': docType,
                              'file_name': fileName,
                              'file_url': publicUrl,
                              'uploaded_by': _userId,
                            });
                          }

                          await _logAudit(
                            paymentId: recId,
                            actionType: 'PO_REQUESTED',
                            description:
                                'Submitted PO request $payRef with 3 mandatory docs (Quotation, PR, PO) for project $projCode — $supplier (${_currencyFormat.format(amount)})',
                          );

                          if (ctx.mounted) Navigator.pop(ctx);
                          _showSnack(
                              'Request & all 3 documents (Quotation, PR, PO) submitted to Manager!');
                          _fetchInitialData();
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          _showSnack('Failed to submit request: $e',
                              isError: true);
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Submit PO Request'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _openPaymentDetailDialog(RecordMap payment) {
    showDialog(
      context: context,
      builder: (ctx) => PaymentDetailDialog(
        payment: payment,
        currentUserProfile: widget.currentUserProfile,
        onUpdated: _fetchInitialData,
      ),
    );
  }

  Widget _badgeTag(String text, MaterialColor color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.shade100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: color.shade900,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPayments;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_userRole == 'pic' || _userRole == 'accountant')
                    ElevatedButton.icon(
                      onPressed: _openCreatePoRequestDialog,
                      icon: const Icon(Icons.add),
                      label: const Text('New PO Request'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E3A8A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 14),
                      ),
                    ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 280,
                    child: DropdownButtonFormField<String?>(
                      value: _projectFilterId,
                      decoration: const InputDecoration(
                        labelText: 'Filter by Project',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Projects'),
                        ),
                        ..._projects.map((proj) {
                          return DropdownMenuItem<String?>(
                            value: proj['id'] as String,
                            child: Text(
                              '${proj["project_code"]} - ${proj["project_name"]}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (val) =>
                          setState(() => _projectFilterId = val),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh List',
                    onPressed: _fetchInitialData,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _filterOptions.map((status) {
                    final selected = _statusFilter == status;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label:
                            Text(status, style: const TextStyle(fontSize: 12)),
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _statusFilter = status),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No procurement or payment records found.',
                          style: TextStyle(color: Colors.grey, fontSize: 15),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = RecordMap.from(filtered[index]);
                          final status =
                              item['status'] ?? 'Pending PO Approval';
                          final statusColor = _getStatusColor(status);
                          final amount =
                              (item['invoice_amount'] as num?)?.toDouble() ??
                                  0.0;
                          final docs = List<dynamic>.from(
                              item['payment_documents'] ?? []);
                          final reqDocs =
                              List<String>.from(item['required_docs'] ?? []);
                          final projectCode = item['projects'] != null
                              ? item['projects']['project_code']
                              : (item['project_ref'] ?? 'No Project');

                          return Card(
                            elevation: 1.5,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _openPaymentDetailDialog(item),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 20, vertical: 14),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFF1E3A8A)
                                                      .withValues(alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  projectCode,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: Color(0xFF1E3A8A),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                item['supplier_name'] ??
                                                    'Unknown Supplier',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                ),
                                              ),
                                              if (item['po_number'] != null)
                                                _badgeTag(
                                                  item['po_number'],
                                                  Colors.indigo,
                                                ),
                                              if (item['pv_number'] != null)
                                                _badgeTag(
                                                  item['pv_number'],
                                                  Colors.purple,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 16,
                                            runSpacing: 4,
                                            children: [
                                              Text(
                                                  'Ref: ${item["payment_ref"]}'),
                                              Text(
                                                  'Quote/Inv: ${item["invoice_number"]}'),
                                              Text('Due: ${item["due_date"]}'),
                                              Text(
                                                  'PIC: ${item["pic_name"] ?? "-"}'),
                                              Text(
                                                'Docs: ${docs.length}/${reqDocs.length}',
                                                style: TextStyle(
                                                  color: docs.length >=
                                                          reqDocs.length
                                                      ? Colors.green.shade700
                                                      : Colors.orange.shade800,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          _currencyFormat.format(amount),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: statusColor.withValues(
                                                alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                              color: statusColor.withValues(
                                                  alpha: 0.4),
                                            ),
                                          ),
                                          child: Text(
                                            status,
                                            style: TextStyle(
                                              color: statusColor,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}