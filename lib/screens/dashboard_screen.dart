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
  final _currencyFormat = NumberFormat.currency(locale: 'en_MY', symbol: 'RM ');

  List<RecordMap> _accessibleProjects = [];
  List<RecordMap> _payments = [];
  bool _isLoading = true;

  String? _selectedProjectId;
  String _quickFilter = 'all';
  DateTime _calendarMonth =
      DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _selectedCalendarDay = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );

  static const List<Color> _projectPalette = [
    Color(0xFF1E88E5),
    Color(0xFF43A047),
    Color(0xFFFB8C00),
    Color(0xFF8E24AA),
    Color(0xFF00ACC1),
    Color(0xFFE53935),
    Color(0xFF3949AB),
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  bool get _isManager => _userRole == 'manager' || _userRole == 'boss';
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName =>
      (widget.currentUserProfile['full_name'] ?? 'Staff').toString();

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
          .order('project_code', ascending: true);

      final paymentsRes = await _supabase
          .from('payments')
          .select(
              '*, projects(id, project_code, project_name, budget), payment_documents(id, doc_type, file_name, file_url, uploaded_at)')
          .order('due_date', ascending: true);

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
          _accessibleProjects = allProjects;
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

  bool _isClosedStatus(String status) =>
      status == 'Paid & Completed' || status == 'PO Rejected';

  int? _daysFromToday(RecordMap p) {
    final raw = p['due_date']?.toString();
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    return due.difference(today).inDays;
  }

  bool _isOverdue(RecordMap p) {
    final status = (p['status'] ?? '').toString();
    if (_isClosedStatus(status)) return false;
    final diff = _daysFromToday(p);
    return diff != null && diff < 0;
  }

  bool _isDueSoon(RecordMap p) {
    final status = (p['status'] ?? '').toString();
    if (_isClosedStatus(status)) return false;
    final diff = _daysFromToday(p);
    return diff != null && diff >= 0 && diff <= 7;
  }

  void _openPaymentDetail(RecordMap payment) {
    showDialog(
      context: context,
      builder: (ctx) => PaymentDetailDialog(
        payment: payment,
        currentUserProfile: widget.currentUserProfile,
        onUpdated: _loadDashboardData,
      ),
    );
  }

  Future<void> _showQuickCreateProjectDialog() async {
    final nextCode = await CodeGenerator.nextProjectCode();
    List<RecordMap> picStaff = [];
    try {
      final res = await _supabase
          .from('profiles')
          .select('id, full_name, role')
          .eq('role', 'pic')
          .order('full_name', ascending: true);
      picStaff = List<RecordMap>.from(res);
    } catch (_) {}

    if (!mounted) return;

    final codeCtrl = TextEditingController(text: nextCode);
    final nameCtrl = TextEditingController();
    final clientCtrl = TextEditingController();
    final budgetCtrl = TextEditingController();
    DateTime startDate = DateTime.now();
    DateTime endDate = DateTime.now().add(const Duration(days: 60));
    final Set<String> selectedPicIds = {};
    bool isSaving = false;
    String? dialogError;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Quick Create Project'),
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
                        style:
                            TextStyle(color: Colors.red.shade900, fontSize: 12),
                      ),
                    ),
                  TextField(
                    controller: codeCtrl,
                    readOnly: true,
                    decoration: const InputDecoration(
                      labelText: 'Project Code (Auto) *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Project Name *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: clientCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Client Name',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: budgetCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Budget (RM) *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.play_arrow, size: 16),
                          label: Text(
                              'Start: ${DateFormat('dd MMM yyyy').format(startDate)}'),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: startDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setDialogState(() => startDate = picked);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.flag,
                              size: 16, color: Colors.red),
                          label: Text(
                              'End: ${DateFormat('dd MMM yyyy').format(endDate)}'),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: endDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setDialogState(() => endDate = picked);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Assign Authorized PICs:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  if (picStaff.isEmpty)
                    const Text('No PIC accounts found.',
                        style: TextStyle(color: Colors.orange, fontSize: 12))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: picStaff.map((pic) {
                        final id = pic['id'].toString();
                        final selected = selectedPicIds.contains(id);
                        return FilterChip(
                          label: Text((pic['full_name'] ?? 'PIC').toString()),
                          selected: selected,
                          onSelected: (val) {
                            setDialogState(() {
                              if (val) {
                                selectedPicIds.add(id);
                              } else {
                                selectedPicIds.remove(id);
                              }
                            });
                          },
                        );
                      }).toList(),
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
              onPressed: isSaving
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final budget = double.tryParse(budgetCtrl.text.trim());
                      if (name.isEmpty || budget == null || budget <= 0) {
                        setDialogState(() => dialogError =
                            'Please enter Project Name and valid Budget (> 0).');
                        return;
                      }

                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });

                      try {
                        final freshCode = await CodeGenerator.nextProjectCode();
                        await _supabase.from('projects').insert({
                          'project_code': freshCode,
                          'project_name': name,
                          'client_name': clientCtrl.text.trim(),
                          'budget': budget,
                          'start_date':
                              DateFormat('yyyy-MM-dd').format(startDate),
                          'end_date': DateFormat('yyyy-MM-dd').format(endDate),
                          'assigned_pic_ids': selectedPicIds.toList(),
                          'status': 'Active',
                          'created_by': _userId,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Project $freshCode created!'),
                              backgroundColor: Colors.green.shade700,
                            ),
                          );
                        }
                        _loadDashboardData();
                      } catch (e) {
                        setDialogState(() {
                          isSaving = false;
                          dialogError = 'Failed to save project: $e';
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save Project'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showQuickRequestPoDialog() async {
    final activeProjects = _accessibleProjects
        .where((p) => (p['status'] ?? 'Active').toString() == 'Active')
        .toList();

    if (activeProjects.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'No active projects assigned to you yet. Ask Manager/Accountant to assign an Active project first.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final nextReq = await CodeGenerator.nextReqNumber();
    if (!mounted) return;

    String selectedProjId = activeProjects.first['id'].toString();
    final refCtrl = TextEditingController(text: nextReq);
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
            title: const Text('Quick PO Request'),
            content: SizedBox(
              width: 460,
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
                      key: ValueKey(selectedProjId),
                      initialValue: selectedProjId,
                      decoration: const InputDecoration(
                        labelText: 'Select Active Project *',
                        border: OutlineInputBorder(),
                      ),
                      items: activeProjects.map((p) {
                        return DropdownMenuItem<String>(
                          value: p['id'].toString(),
                          child: Text(
                            '${p['project_code']} - ${p['project_name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => selectedProjId = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: refCtrl,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Request Ref (Auto)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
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
                    const SizedBox(height: 10),
                    TextField(
                      controller: supplierCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Supplier Name *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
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
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.event_available, size: 16),
                            label: Text(
                                'Due: ${DateFormat('dd MMM yyyy').format(dueDate)}'),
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
                          final selectedProj = activeProjects.firstWhere(
                            (p) => p['id'].toString() == selectedProjId,
                          );
                          final freshRef = await CodeGenerator.nextReqNumber();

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

                          final List<RecordMap> mandatoryUploads = [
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
                          for (final item in mandatoryUploads) {
                            final XFile docFile = item['file'] as XFile;
                            final String docType = item['doc_type'] as String;
                            final Uint8List fileBytes =
                                await docFile.readAsBytes();
                            final String safeName =
                                CodeGenerator.sanitizeFileName(docFile.name);
                            final String safePrefix =
                                docType.split(' ').first;
                            final int ts =
                                DateTime.now().millisecondsSinceEpoch;
                            final String storagePath =
                                '$recId/${ts}_${safePrefix}_$safeName';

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
                              'payment_id': recId,
                              'doc_type': docType,
                              'file_name': docFile.name,
                              'file_url': publicUrl,
                              'uploaded_by': _userId,
                            });
                          }

                          await _supabase.from('audit_logs').insert({
                            'payment_id': recId,
                            'action_type': 'PO_REQUESTED',
                            'description':
                                'PIC ($_userName) submitted quick PO request $freshRef with 3 mandatory docs (Quotation, PR, PO) — $supplier (${_currencyFormat.format(amount)})',
                            'performed_by': _userId,
                            'performed_by_name': _userName,
                          });

                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                    'Request $freshRef & 3 documents submitted to Manager!'),
                                backgroundColor: Colors.green.shade700,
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

  Widget _buildQuickShortcutsBar({
    required int pendingPoCount,
    required int pendingVerifyCount,
    required int pendingPvCount,
    required int urgentDeadlineCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_isManager || _userRole == 'accountant')
          ElevatedButton.icon(
            onPressed: _showQuickCreateProjectDialog,
            icon: const Icon(Icons.add_business, size: 18),
            label: const Text('+ Quick Project'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
          ),
        if (_userRole == 'pic')
          ElevatedButton.icon(
            onPressed: _showQuickRequestPoDialog,
            icon: const Icon(Icons.request_quote, size: 18),
            label: const Text('+ Quick PO Request'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
          ),
        if (_isManager)
          FilterChip(
            avatar: const Icon(Icons.approval, size: 16),
            label: Text('Pending PO ($pendingPoCount)'),
            selected: _quickFilter == 'pending_po',
            onSelected: (sel) =>
                setState(() => _quickFilter = sel ? 'pending_po' : 'all'),
          ),
        if (_isManager)
          FilterChip(
            avatar: const Icon(Icons.verified_outlined, size: 16),
            label: Text('Pending PV ($pendingPvCount)'),
            selected: _quickFilter == 'pending_pv',
            onSelected: (sel) =>
                setState(() => _quickFilter = sel ? 'pending_pv' : 'all'),
          ),
        if (_userRole == 'accountant')
          FilterChip(
            avatar: const Icon(Icons.fact_check, size: 16),
            label: Text('3-Way Match ($pendingVerifyCount)'),
            selected: _quickFilter == 'pending_verify',
            onSelected: (sel) =>
                setState(() => _quickFilter = sel ? 'pending_verify' : 'all'),
          ),
        FilterChip(
          avatar: Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: urgentDeadlineCount > 0 ? Colors.red.shade700 : null,
          ),
          label: Text('Overdue / Urgent ($urgentDeadlineCount)'),
          selected: _quickFilter == 'urgent',
          onSelected: (sel) =>
              setState(() => _quickFilter = sel ? 'urgent' : 'all'),
        ),
      ],
    );
  }

  Widget _buildReminderBanner(
    List<RecordMap> overdueItems,
    List<RecordMap> dueSoonItems,
    Map<String, RecordMap> projectsById,
  ) {
    if (overdueItems.isEmpty && dueSoonItems.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.green.shade200),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green.shade700, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'All payments are on track. No overdue or upcoming items due within 7 days.',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        if (overdueItems.isNotEmpty)
          _buildAlertBox(
            title: 'OVERDUE ALERT (${overdueItems.length} Overdue Payments)',
            items: overdueItems,
            projectsById: projectsById,
            bgColor: Colors.red.shade50,
            borderColor: Colors.red.shade300,
            accentColor: Colors.red.shade800,
            isOverdue: true,
          ),
        if (overdueItems.isNotEmpty && dueSoonItems.isNotEmpty)
          const SizedBox(height: 8),
        if (dueSoonItems.isNotEmpty)
          _buildAlertBox(
            title: 'DUE SOON REMINDER (${dueSoonItems.length} Within 7 Days)',
            items: dueSoonItems,
            projectsById: projectsById,
            bgColor: Colors.orange.shade50,
            borderColor: Colors.orange.shade300,
            accentColor: Colors.orange.shade900,
            isOverdue: false,
          ),
      ],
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
                    fontSize: 13),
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
                ? '${diff}d Overdue'
                : (diff == 0 ? 'Due Today' : '${diff}d Left');

            return InkWell(
              onTap: () => _openPaymentDetail(p),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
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
                        '[$projLabel] $supplier — ${_currencyFormat.format(amt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600),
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
    final name = (proj['project_name'] ?? 'Project').toString();
    final budget = (proj['budget'] as num?)?.toDouble() ?? 0.0;

    final validPayments =
        projPayments.where((p) => p['status'] != 'PO Rejected').toList();
    final committed = validPayments.fold<double>(
      0.0,
      (sum, p) => sum + ((p['invoice_amount'] as num?)?.toDouble() ?? 0.0),
    );
    final completedCount =
        validPayments.where((p) => p['status'] == 'Paid & Completed').length;

    final double ratio;
    final String centerText;
    final String subtitleLine1;
    final String subtitleLine2;
    Color wheelColor;

    if (_userRole == 'pic') {
      ratio = validPayments.isEmpty
          ? 0.0
          : (completedCount / validPayments.length).clamp(0.0, 1.0);
      centerText = '${(ratio * 100).toStringAsFixed(0)}%';
      subtitleLine1 = 'Done: $completedCount / ${validPayments.length} items';
      subtitleLine2 = 'Deadline: ${proj['end_date'] ?? '-'}';
      wheelColor = projColor;
    } else {
      final rawPct = budget > 0 ? (committed / budget) : 0.0;
      ratio = rawPct.clamp(0.0, 1.0);
      centerText = '${(rawPct * 100).toStringAsFixed(0)}%';
      subtitleLine1 = 'Spent: ${_currencyFormat.format(committed)}';
      subtitleLine2 = 'Budget: ${_currencyFormat.format(budget)}';
      if (rawPct > 1.0) {
        wheelColor = Colors.red.shade700;
      } else if (rawPct >= 0.75) {
        wheelColor = Colors.orange.shade700;
      } else {
        wheelColor = Colors.green.shade700;
      }
    }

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
            color: isSelected ? const Color(0xFF1E3A8A) : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            SizedBox(
              width: 68,
              height: 68,
              child: CustomPaint(
                painter: _DonutWheelPainter(
                  progress: ratio,
                  color: wheelColor,
                  backgroundColor: Colors.grey.shade200,
                ),
                child: Center(
                  child: Text(
                    centerText,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: wheelColor,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: projColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitleLine1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: wheelColor,
                    ),
                  ),
                  Text(
                    subtitleLine2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProjectCalendar(
    List<RecordMap> filteredPayments,
    Map<String, Color> projectColorsById,
    Map<String, RecordMap> projectsById,
  ) {
    final Map<String, List<RecordMap>> byDateKey = {};
    for (final p in filteredPayments) {
      final raw = p['due_date']?.toString();
      if (raw == null || raw.isEmpty) continue;
      final dt = DateTime.tryParse(raw);
      if (dt == null) continue;
      final key = DateFormat('yyyy-MM-dd').format(dt);
      byDateKey.putIfAbsent(key, () => []).add(p);
    }

    final firstDayOfMonth =
        DateTime(_calendarMonth.year, _calendarMonth.month, 1);
    final daysInMonth =
        DateTime(_calendarMonth.year, _calendarMonth.month + 1, 0).day;
    final startOffset = firstDayOfMonth.weekday % 7; // Sun = 0

    final selectedKey = DateFormat('yyyy-MM-dd').format(_selectedCalendarDay);
    final selectedDayItems = byDateKey[selectedKey] ?? [];
    const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

    return Card(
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
                const Row(
                  children: [
                    Icon(Icons.calendar_month,
                        size: 20, color: Color(0xFF1E3A8A)),
                    SizedBox(width: 8),
                    Text(
                      'Project Payment Due Calendar',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () {
                        setState(() {
                          _calendarMonth = DateTime(
                            _calendarMonth.year,
                            _calendarMonth.month - 1,
                            1,
                          );
                        });
                      },
                    ),
                    Text(
                      DateFormat('MMMM yyyy').format(_calendarMonth),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () {
                        setState(() {
                          _calendarMonth = DateTime(
                            _calendarMonth.year,
                            _calendarMonth.month + 1,
                            1,
                          );
                        });
                      },
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: weekdays
                  .map(
                    (w) => Expanded(
                      child: Center(
                        child: Text(
                          w,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 1.45,
              ),
              itemCount: startOffset + daysInMonth,
              itemBuilder: (context, idx) {
                if (idx < startOffset) return const SizedBox.shrink();
                final dayNum = idx - startOffset + 1;
                final dayDate =
                    DateTime(_calendarMonth.year, _calendarMonth.month, dayNum);
                final key = DateFormat('yyyy-MM-dd').format(dayDate);
                final dayPayments = byDateKey[key] ?? [];
                final isSelected = key == selectedKey;
                final now = DateTime.now();
                final isToday = dayDate.year == now.year &&
                    dayDate.month == now.month &&
                    dayDate.day == now.day;

                return InkWell(
                  onTap: () => setState(() => _selectedCalendarDay = dayDate),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFF1E3A8A).withValues(alpha: 0.14)
                          : (isToday
                              ? Colors.blue.shade50
                              : Colors.grey.shade50),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isSelected
                            ? const Color(0xFF1E3A8A)
                            : Colors.grey.shade200,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$dayNum',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: (isSelected || isToday)
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        if (dayPayments.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: dayPayments.take(4).map((p) {
                              final c = projectColorsById[
                                      (p['project_id'] ?? '').toString()] ??
                                  Colors.indigo;
                              return Container(
                                width: 6,
                                height: 6,
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 1),
                                decoration: BoxDecoration(
                                  color: c,
                                  shape: BoxShape.circle,
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
            const Divider(height: 20),
            Text(
              'Payments Due on ${DateFormat('dd MMM yyyy').format(_selectedCalendarDay)} (${selectedDayItems.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 6),
            if (selectedDayItems.isEmpty)
              Text(
                'No payments due on this date.',
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              )
            else
              ...selectedDayItems.map((p) {
                final proj = projectsById[(p['project_id'] ?? '').toString()];
                final projCode = proj != null
                    ? (proj['project_code'] ?? '').toString()
                    : (p['project_ref'] ?? '').toString();
                final color =
                    projectColorsById[(p['project_id'] ?? '').toString()] ??
                        const Color(0xFF1E3A8A);
                final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 6,
                    backgroundColor: color,
                  ),
                  title: Text(
                    '[$projCode] ${p['supplier_name'] ?? 'Supplier'}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  subtitle: Text(
                    'Ref: ${p['payment_ref'] ?? '-'} • Stage: ${p['status'] ?? '-'}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Text(
                    _currencyFormat.format(amt),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  onTap: () => _openPaymentDetail(p),
                );
              }),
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

  Widget _miniTag(String text, MaterialColor color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.shade100,
        borderRadius: BorderRadius.circular(5),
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
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final Map<String, RecordMap> projectsById = {};
    final Map<String, Color> projectColorsById = {};
    for (int i = 0; i < _accessibleProjects.length; i++) {
      final p = _accessibleProjects[i];
      final id = p['id'].toString();
      projectsById[id] = p;
      projectColorsById[id] = _projectPalette[i % _projectPalette.length];
    }

    final filtered = _selectedProjectId == null
        ? _payments
        : _payments
            .where((p) => p['project_id']?.toString() == _selectedProjectId)
            .toList();

    double totalCommitted = 0;
    double pendingPoAmount = 0;
    int pendingPoCount = 0;
    double pendingVerifyAmount = 0;
    int pendingVerifyCount = 0;
    double pendingPvAmount = 0;
    int pendingPvCount = 0;

    final List<RecordMap> overdueItems = [];
    final List<RecordMap> dueSoonItems = [];

    for (final p in filtered) {
      final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;
      final status = (p['status'] ?? '').toString();

      if (status != 'PO Rejected') totalCommitted += amt;
      if (status == 'Pending PO Approval') {
        pendingPoCount++;
        pendingPoAmount += amt;
      }
      if (status == 'Pending Accountant Verification') {
        pendingVerifyCount++;
        pendingVerifyAmount += amt;
      }
      if (status == 'Pending PV Approval') {
        pendingPvCount++;
        pendingPvAmount += amt;
      }
      if (_isOverdue(p)) {
        overdueItems.add(p);
      } else if (_isDueSoon(p)) {
        dueSoonItems.add(p);
      }
    }

    final urgentDeadlineCount = overdueItems.length + dueSoonItems.length;

    List<RecordMap> watchlist = filtered.where((p) {
      final status = (p['status'] ?? '').toString();
      return !_isClosedStatus(status);
    }).toList();

    if (_quickFilter == 'pending_po') {
      watchlist =
          watchlist.where((p) => p['status'] == 'Pending PO Approval').toList();
    } else if (_quickFilter == 'pending_pv') {
      watchlist =
          watchlist.where((p) => p['status'] == 'Pending PV Approval').toList();
    } else if (_quickFilter == 'pending_verify') {
      watchlist = watchlist
          .where((p) => p['status'] == 'Pending Accountant Verification')
          .toList();
    } else if (_quickFilter == 'urgent') {
      watchlist =
          watchlist.where((p) => _isOverdue(p) || _isDueSoon(p)).toList();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Control & Deadline Dashboard',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Monitor project budgets, approvals, and upcoming payment deadlines.',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 300,
                    child: DropdownButtonFormField<String?>(
                      key: ValueKey(_selectedProjectId),
                      initialValue: _selectedProjectId,
                      decoration: const InputDecoration(
                        labelText: 'Filter by Project',
                        prefixIcon: Icon(Icons.folder_special_outlined),
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Accessible Projects'),
                        ),
                        ..._accessibleProjects.map((proj) {
                          return DropdownMenuItem<String?>(
                            value: proj['id'].toString(),
                            child: Text(
                              '${proj['project_code']} - ${proj['project_name']}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (val) =>
                          setState(() => _selectedProjectId = val),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh Dashboard',
                    onPressed: _loadDashboardData,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildQuickShortcutsBar(
            pendingPoCount: pendingPoCount,
            pendingVerifyCount: pendingVerifyCount,
            pendingPvCount: pendingPvCount,
            urgentDeadlineCount: urgentDeadlineCount,
          ),
          const SizedBox(height: 14),
          _buildReminderBanner(overdueItems, dueSoonItems, projectsById),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth > 1050
                  ? (constraints.maxWidth - 48) / 5
                  : (constraints.maxWidth > 650
                      ? (constraints.maxWidth - 24) / 3
                      : (constraints.maxWidth - 12) / 2);

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Total Committed / Spend',
                    value: _currencyFormat.format(totalCommitted),
                    subtitle: '${filtered.length} records',
                    icon: Icons.account_balance_wallet,
                    color: const Color(0xFF1E3A8A),
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Pending Manager PO',
                    value: '$pendingPoCount Requests',
                    subtitle: _currencyFormat.format(pendingPoAmount),
                    icon: Icons.approval,
                    color: Colors.purple.shade700,
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Pending 3-Way Match',
                    value: '$pendingVerifyCount Items',
                    subtitle: _currencyFormat.format(pendingVerifyAmount),
                    icon: Icons.fact_check,
                    color: Colors.teal.shade700,
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Pending Manager PV',
                    value: '$pendingPvCount Vouchers',
                    subtitle: _currencyFormat.format(pendingPvAmount),
                    icon: Icons.verified_user,
                    color: Colors.indigo.shade700,
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Overdue / Due <= 7d',
                    value: '$urgentDeadlineCount Alerts',
                    subtitle: 'Immediate attention',
                    icon: Icons.warning_amber_rounded,
                    color: urgentDeadlineCount > 0
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          Text(
            _userRole == 'pic'
                ? 'My Assigned Projects & Progress (${_accessibleProjects.length})'
                : 'Project Budget Utilization (${_accessibleProjects.length})',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          if (_accessibleProjects.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text('No projects available yet.'),
            )
          else
            SizedBox(
              height: 122,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _accessibleProjects.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final proj = _accessibleProjects[index];
                  final projId = proj['id'].toString();
                  final projPayments = _payments
                      .where((p) => p['project_id']?.toString() == projId)
                      .toList();

                  return _buildBudgetWheelCard(
                    proj: proj,
                    projPayments: projPayments,
                    projColor: projectColorsById[projId] ?? Colors.blue,
                    isSelected: _selectedProjectId == projId,
                    onTap: () {
                      setState(() {
                        _selectedProjectId =
                            _selectedProjectId == projId ? null : projId;
                      });
                    },
                  );
                },
              ),
            ),
          const SizedBox(height: 20),
          _buildProjectCalendar(filtered, projectColorsById, projectsById),
          const SizedBox(height: 20),
          Row(
            children: [
              const Icon(Icons.schedule, size: 20, color: Color(0xFF1E3A8A)),
              const SizedBox(width: 8),
              Text(
                'Active Deadlines & Pending Actions (${watchlist.length})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (watchlist.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'All caught up! No pending deadlines or approvals for this view.',
                  style: TextStyle(color: Colors.grey, fontSize: 14),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: watchlist.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = watchlist[index];
                final overdue = _isOverdue(item);
                final dueSoon = _isDueSoon(item);
                final amt = (item['invoice_amount'] as num?)?.toDouble() ?? 0.0;
                final status = (item['status'] ?? '').toString();

                Color badgeColor = Colors.indigo.shade600;
                if (overdue) {
                  badgeColor = Colors.red.shade700;
                } else if (dueSoon ||
                    status == 'Pending PO Approval' ||
                    status == 'Pending PV Approval') {
                  badgeColor = Colors.orange.shade800;
                }

                return Card(
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: overdue
                        ? BorderSide(color: Colors.red.shade300, width: 1.2)
                        : BorderSide.none,
                  ),
                  child: ListTile(
                    onTap: () => _openPaymentDetail(item),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading: CircleAvatar(
                      backgroundColor: badgeColor.withValues(alpha: 0.12),
                      child: Icon(
                        overdue ? Icons.priority_high : Icons.event_note,
                        color: badgeColor,
                        size: 20,
                      ),
                    ),
                    title: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          (item['supplier_name'] ?? 'Supplier').toString(),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (item['po_number'] != null)
                          _miniTag(item['po_number'].toString(), Colors.teal),
                        if (item['pv_number'] != null)
                          _miniTag(item['pv_number'].toString(), Colors.purple),
                        _miniTag((item['payment_ref'] ?? '').toString(),
                            Colors.grey),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 14,
                        children: [
                          Text(
                            'Due: ${item['due_date'] ?? '-'}',
                            style: TextStyle(
                              color: overdue
                                  ? Colors.red.shade700
                                  : (dueSoon
                                      ? Colors.orange.shade900
                                      : Colors.black87),
                              fontWeight: (overdue || dueSoon)
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          Text('PIC: ${item['pic_name'] ?? '-'}'),
                          Text(
                            'Stage: $status',
                            style: TextStyle(
                              color: badgeColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    trailing: Text(
                      _currencyFormat.format(amt),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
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
    const strokeWidth = 8.5;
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