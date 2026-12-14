import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/code_generator.dart';
import 'payment_detail_dialog.dart';

class DashboardScreen extends StatefulWidget {
  final RecordMap currentUserProfile;

  const DashboardScreen({super.key, required this.currentUserProfile});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _supabase = Supabase.instance.client;

  List<RecordMap> _projects = [];
  List<RecordMap> _payments = [];
  bool _isLoading = true;
  String? _selectedProjectId;

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName =>
      (widget.currentUserProfile['full_name'] ?? 'Staff').toString();

  final List<Color> _projectPalette = [
    const Color(0xFF1E3A8A),
    const Color(0xFF0F766E),
    const Color(0xFF7C3AED),
    const Color(0xFFD97706),
    const Color(0xFFBE123C),
  ];

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    setState(() => _isLoading = true);
    try {
      final projectsRes = await _supabase
          .from('projects')
          .select()
          .order('created_at', ascending: false);

      final paymentsRes = await _supabase
          .from('payments')
          .select(
            '*, projects(id, project_code, project_name, budget), payment_documents(id, doc_type, file_name, file_url, uploaded_at)',
          )
          .order('created_at', ascending: false);

      List<RecordMap> allProjects = List<RecordMap>.from(projectsRes);
      List<RecordMap> allPayments = List<RecordMap>.from(paymentsRes);

      if (_userRole == 'pic') {
        allProjects = allProjects.where((proj) {
          final assigned = List<String>.from(proj['assigned_pic_ids'] ?? []);
          return assigned.contains(_userId);
        }).toList();

        final allowedIds = allProjects.map((p) => p['id'].toString()).toSet();
        allPayments = allPayments.where((pay) {
          return pay['pic_id']?.toString() == _userId ||
              allowedIds.contains(pay['project_id']?.toString());
        }).toList();
      }

      if (mounted) {
        setState(() {
          _projects = allProjects;
          _payments = allPayments;
          if (_selectedProjectId != null &&
              !allProjects
                  .any((p) => p['id'].toString() == _selectedProjectId)) {
            _selectedProjectId = null;
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load dashboard: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  int? _daysFromToday(RecordMap payment) {
    final dueStr = payment['due_date']?.toString();
    if (dueStr == null || dueStr.isEmpty) return null;
    final due = DateTime.tryParse(dueStr);
    if (due == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(due.year, due.month, due.day);
    return target.difference(today).inDays;
  }

  void _openPaymentDetail(RecordMap payment) {
    showDialog(
      context: context,
      builder: (_) => PaymentDetailDialog(
        payment: payment,
        currentUserProfile: widget.currentUserProfile,
        onUpdated: _loadDashboardData,
      ),
    );
  }

Future<void> _showQuickRequestPoDialog() async {
    final selectableProjects = _projects
        .where((p) => (p['status'] ?? 'Active').toString() == 'Active')
        .toList();

    if (selectableProjects.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'No active projects assigned to you yet. Ask Manager or Accountant to assign a project first.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final nextReq = await CodeGenerator.nextReqNumber();
    if (!mounted) return;

    String selectedProjId = selectableProjects.first['id'].toString();
    final supplierCtrl = TextEditingController();
    final quoteNoCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    DateTime dueDate = DateTime.now().add(const Duration(days: 14));

    XFile? selectedQuotationFile;
    XFile? selectedPrFile;
    XFile? selectedPoFile;
    bool isSubmitting = false;
    String? dialogError;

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
            final isAttached = file != null;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton.icon(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        const typeGroup = XTypeGroup(
                          label: 'Documents & Images',
                          extensions: ['pdf', 'png', 'jpg', 'jpeg'],
                        );
                        final picked =
                            await openFile(acceptedTypeGroups: [typeGroup]);
                        if (picked != null) {
                          setDialogState(() {
                            onPicked(picked);
                            dialogError = null;
                          });
                        }
                      },
                icon: Icon(
                  isAttached ? Icons.check_circle : Icons.upload_file,
                  color: isAttached
                      ? Colors.green.shade700
                      : const Color(0xFF1E3A8A),
                ),
                label: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    isAttached
                        ? '$label: ${file.name}'
                        : 'Upload $label (PDF / Image) *',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  alignment: Alignment.centerLeft,
                  side: BorderSide(
                    color: isAttached
                        ? Colors.green.shade600
                        : Colors.grey.shade400,
                  ),
                ),
              ),
            );
          }

          return AlertDialog(
            title: Text('Quick PO Request ($nextReq)'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Text(
                          dialogError!,
                          style: TextStyle(
                              color: Colors.red.shade900, fontSize: 12),
                        ),
                      ),
                    DropdownButtonFormField<String>(
                      initialValue: selectedProjId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Select Project *',
                        border: OutlineInputBorder(),
                      ),
                      items: selectableProjects.map((p) {
                        return DropdownMenuItem<String>(
                          value: p['id'].toString(),
                          child: Text(
                            '${p['project_code']} - ${p['project_name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDialogState(() => selectedProjId = v);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: supplierCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Supplier Name *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: quoteNoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Quotation / Ref No. *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: amountCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Requested Amount (RM) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.event_available, size: 16),
                      label: Text(
                        'Payment Due Date: ${DateFormat('dd MMM yyyy').format(dueDate)}',
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 44),
                        alignment: Alignment.centerLeft,
                      ),
                      onPressed: isSubmitting
                          ? null
                          : () async {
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
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Mandatory Documents (3 Required) *',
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
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E3A8A),
                  foregroundColor: Colors.white,
                ),
                onPressed: (isSubmitting || !allThreeDocsAttached)
                    ? null
                    : () async {
                        final supplier = supplierCtrl.text.trim();
                        final amount = double.tryParse(amountCtrl.text.trim());
                        if (supplier.isEmpty || amount == null || amount <= 0) {
                          setDialogState(() => dialogError =
                              'Please enter Supplier Name and valid Amount (> 0).');
                          return;
                        }

                        setDialogState(() {
                          isSubmitting = true;
                          dialogError = null;
                        });
                        try {
                          final freshRef = await CodeGenerator.nextReqNumber();
                          final selectedProj = selectableProjects.firstWhere(
                            (p) => p['id'].toString() == selectedProjId,
                          );

                          final inserted = await _supabase
                              .from('payments')
                              .insert({
                                'project_id': selectedProjId,
                                'project_ref': selectedProj['project_code'],
                                'pic_id': _userId,
                                'pic_name': _userName,
                                'supplier_name': supplier,
                                'invoice_number':
                                    quoteNoCtrl.text.trim().isEmpty
                                        ? freshRef
                                        : quoteNoCtrl.text.trim(),
                                'invoice_date': DateFormat('yyyy-MM-dd')
                                    .format(DateTime.now()),
                                'payment_ref': freshRef,
                                'invoice_amount': amount,
                                'due_date':
                                    DateFormat('yyyy-MM-dd').format(dueDate),
                                'status': 'Pending PO Approval',
                                'required_docs': [
                                  'Quotation',
                                  'Purchase Requisition (PR)',
                                  'Purchase Order (PO)',
                                  'Delivery Order (DO)',
                                  'Invoice',
                                  'Proof of Payment',
                                ],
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

                          for (final item in mandatoryUploads) {
                            final XFile docFile = item['file'] as XFile;
                            final String docType = item['doc_type'] as String;
                            final Uint8List fileBytes =
                                await docFile.readAsBytes();
                            final String safeName =
                                CodeGenerator.sanitizeFileName(docFile.name);
                            final safePrefix = docType
                                .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
                            final storagePath =
                                '${inserted['id']}/${DateTime.now().millisecondsSinceEpoch}_${safePrefix}_$safeName';

                            await _supabase.storage
                                .from('payment-docs')
                                .uploadBinary(
                                  storagePath,
                                  fileBytes,
                                  fileOptions: const FileOptions(upsert: true),
                                );

                            final publicUrl = _supabase.storage
                                .from('payment-docs')
                                .getPublicUrl(storagePath);

                            await _supabase.from('payment_documents').insert({
                              'payment_id': inserted['id'],
                              'doc_type': docType,
                              'file_name': docFile.name,
                              'file_url': publicUrl,
                              'uploaded_by': _userId,
                            });
                          }

                          await _supabase.from('audit_logs').insert({
                            'payment_id': inserted['id'],
                            'action_type': 'PO_REQUESTED',
                            'description':
                                'PIC ($_userName) submitted quick PO request $freshRef with 3 mandatory docs (Quotation, PR, PO) — $supplier (${formatRm(amount)})',
                            'performed_by': _userId,
                            'performed_by_name': _userName,
                          });

                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                    'Request $freshRef & all 3 documents (Quotation, PR, PO) submitted to Manager!'),
                                backgroundColor: Colors.green,
                              ),
                            );
                          }
                          _loadDashboardData();
                        } catch (e) {
                          setDialogState(() {
                            isSubmitting = false;
                            dialogError = 'Failed to submit request: $e';
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Submit to Manager'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final projectsById = {
      for (final p in _projects) p['id'].toString(): p,
    };

    final filteredPayments = _selectedProjectId == null
        ? _payments
        : _payments
            .where((p) => p['project_id']?.toString() == _selectedProjectId)
            .toList();

    final nonRejected = filteredPayments
        .where((p) => (p['status'] ?? '') != 'PO Rejected')
        .toList();

    final totalBudget = _selectedProjectId == null
        ? _projects.fold<double>(
            0.0,
            (sum, p) => sum + ((p['budget'] as num?)?.toDouble() ?? 0.0),
          )
        : ((projectsById[_selectedProjectId]?['budget'] as num?)?.toDouble() ??
            0.0);

    final totalCommitted = nonRejected.fold<double>(
      0.0,
      (sum, p) => sum + ((p['invoice_amount'] as num?)?.toDouble() ?? 0.0),
    );

    final pendingPoCount = filteredPayments
        .where((p) => p['status'] == 'Pending PO Approval')
        .length;
    final pendingAccCount = filteredPayments
        .where((p) => p['status'] == 'Pending Accountant Verification')
        .length;
    final pendingPvCount = filteredPayments
        .where((p) => p['status'] == 'Pending PV Approval')
        .length;
    final pvApprovedCount =
        filteredPayments.where((p) => p['status'] == 'PV Approved').length;

    final overdueItems = filteredPayments.where((p) {
      final s = (p['status'] ?? '').toString();
      if (s == 'Paid & Completed' || s == 'PO Rejected') return false;
      final diff = _daysFromToday(p);
      return diff != null && diff < 0;
    }).toList();

    final upcomingItems = filteredPayments.where((p) {
      final s = (p['status'] ?? '').toString();
      if (s == 'Paid & Completed' || s == 'PO Rejected') return false;
      final diff = _daysFromToday(p);
      return diff != null && diff >= 0 && diff <= 7;
    }).toList();

    return RefreshIndicator(
      onRefresh: _loadDashboardData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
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
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Executive Dashboard',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Real-time budget utilization, approval bottlenecks, and payment deadlines.',
                      style:
                          TextStyle(color: Colors.grey.shade600, fontSize: 13),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    ElevatedButton.icon(
                      onPressed: _showQuickRequestPoDialog,
                      icon: const Icon(Icons.add_shopping_cart, size: 18),
                      label: const Text('Quick PO Request'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E3A8A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh Dashboard',
                      onPressed: _loadDashboardData,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (overdueItems.isNotEmpty) ...[
              _buildAlertBox(
                title: 'Overdue Payments (${overdueItems.length})',
                items: overdueItems,
                projectsById: projectsById,
                bgColor: Colors.red.shade50,
                borderColor: Colors.red.shade300,
                accentColor: Colors.red.shade800,
                isOverdue: true,
              ),
              const SizedBox(height: 12),
            ],
            if (upcomingItems.isNotEmpty) ...[
              _buildAlertBox(
                title: 'Due Within 7 Days (${upcomingItems.length})',
                items: upcomingItems,
                projectsById: projectsById,
                bgColor: Colors.orange.shade50,
                borderColor: Colors.orange.shade300,
                accentColor: Colors.orange.shade900,
                isOverdue: false,
              ),
              const SizedBox(height: 16),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = constraints.maxWidth >= 900
                    ? (constraints.maxWidth - 36) / 4
                    : (constraints.maxWidth >= 550
                        ? (constraints.maxWidth - 12) / 2
                        : constraints.maxWidth);

                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _buildKpiCard(
                      width: cardWidth,
                      title: 'Committed / Budget',
                      value: formatRm(totalCommitted),
                      subtitle: 'Budget: ${formatRm(totalBudget)}',
                      icon: Icons.account_balance_wallet_outlined,
                      color: totalCommitted > totalBudget && totalBudget > 0
                          ? Colors.red.shade700
                          : const Color(0xFF1E3A8A),
                    ),
                    _buildKpiCard(
                      width: cardWidth,
                      title: 'Pending PO Approval',
                      value: '$pendingPoCount',
                      subtitle: 'Awaiting Manager decision',
                      icon: Icons.pending_actions,
                      color: Colors.purple.shade700,
                    ),
                    _buildKpiCard(
                      width: cardWidth,
                      title: 'Pending 3-Way Match',
                      value: '$pendingAccCount',
                      subtitle: 'Awaiting Accountant check',
                      icon: Icons.fact_check_outlined,
                      color: Colors.blue.shade700,
                    ),
                    _buildKpiCard(
                      width: cardWidth,
                      title: 'PV Approval / Ready',
                      value: '$pendingPvCount / $pvApprovedCount',
                      subtitle: 'Pending PV / Ready to Pay',
                      icon: Icons.verified_outlined,
                      color: Colors.teal.shade700,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Project Budget Utilization',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                if (_selectedProjectId != null)
                  TextButton(
                    onPressed: () => setState(() => _selectedProjectId = null),
                    child: const Text('Show All Projects'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (_projects.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: Text(
                      'No projects found yet. Create a project in the Projects tab.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
              )
            else
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: List.generate(_projects.length, (idx) {
                  final proj = _projects[idx];
                  final pid = proj['id'].toString();
                  final projPayments = _payments
                      .where((pay) =>
                          pay['project_id']?.toString() == pid &&
                          pay['status'] != 'PO Rejected')
                      .toList();
                  return _buildBudgetWheelCard(
                    proj: proj,
                    projPayments: projPayments,
                    projColor: _projectPalette[idx % _projectPalette.length],
                    isSelected: _selectedProjectId == pid,
                    onTap: () {
                      setState(() {
                        _selectedProjectId =
                            _selectedProjectId == pid ? null : pid;
                      });
                    },
                  );
                }),
              ),
            const SizedBox(height: 24),
            const Text(
              'Recent Procurement Activity',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            if (filteredPayments.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: Text(
                      'No procurement records yet.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: math.min(filteredPayments.length, 8),
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final pay = filteredPayments[index];
                  final status = (pay['status'] ?? '').toString();
                  final proj = pay['projects'];
                  final projCode = proj != null
                      ? (proj['project_code'] ?? '')
                      : (pay['project_ref'] ?? '');
                  return Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ListTile(
                      onTap: () => _openPaymentDetail(pay),
                      title: Text(
                        '${pay['supplier_name'] ?? 'Supplier'} (${formatRm(pay['invoice_amount'] as num?)})',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '$projCode • Ref: ${pay['payment_ref'] ?? '-'} • Due: ${pay['due_date'] ?? '-'}',
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blueGrey.shade50,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          status,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlertBox({
    required String title,
    required List<RecordMap> items,
    required Map<String, RecordMap> projectsById,
    required Color bgColor,
    required Color borderColor,
    required Color accentColor,
    required bool isOverdue,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isOverdue
                    ? Icons.warning_amber_rounded
                    : Icons.notifications_active_outlined,
                color: accentColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: accentColor,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...items.take(4).map((p) {
            final proj = projectsById[(p['project_id'] ?? '').toString()];
            final projLabel = proj != null
                ? '${proj['project_code']} - ${proj['project_name']}'
                : (p['project_ref'] ?? 'Project').toString();
            final supplier = (p['supplier_name'] ?? 'Supplier').toString();
            final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;
            final diff = (_daysFromToday(p) ?? 0).abs();
            final tag = isOverdue
                ? 'Overdue ${diff}d'
                : (diff == 0 ? 'Due Today' : 'Due in ${diff}d');

            return InkWell(
              onTap: () => _openPaymentDetail(p),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        tag,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '[$projLabel] $supplier — ${formatRm(amt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 16, color: accentColor),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildBudgetWheelCard({
    required RecordMap proj,
    required List<RecordMap> projPayments,
    required Color projColor,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final code = (proj['project_code'] ?? '').toString();
    final name = (proj['project_name'] ?? '').toString();
    final budget = (proj['budget'] as num?)?.toDouble() ?? 0.0;
    final committed = projPayments.fold<double>(
      0.0,
      (sum, p) => sum + ((p['invoice_amount'] as num?)?.toDouble() ?? 0.0),
    );
    final rawRatio = budget > 0 ? committed / budget : 0.0;
    final clampedRatio = rawRatio.clamp(0.0, 1.0);
    final pct = (rawRatio * 100).toStringAsFixed(0);
    final isOver = budget > 0 && committed > budget;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 280,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? projColor : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 64,
              height: 64,
              child: CustomPaint(
                painter: _DonutWheelPainter(
                  progress: clampedRatio,
                  color: isOver ? Colors.red.shade700 : projColor,
                  backgroundColor: Colors.grey.shade200,
                ),
                child: Center(
                  child: Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isOver ? Colors.red.shade700 : projColor,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    code,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: projColor,
                    ),
                  ),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Spent: ${formatRm(committed)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    'Budget: ${formatRm(budget)}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required double width,
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        elevation: 1.5,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ),
                  Icon(icon, color: color, size: 20),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DonutWheelPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color backgroundColor;

  _DonutWheelPainter({
    required this.progress,
    required this.color,
    required this.backgroundColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 8.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    final fgPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, bgPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _DonutWheelPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}