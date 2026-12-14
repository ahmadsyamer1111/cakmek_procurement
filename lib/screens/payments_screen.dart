import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/code_generator.dart';
import 'payment_detail_dialog.dart';

class PaymentsScreen extends StatefulWidget {
  final RecordMap currentUserProfile;

  const PaymentsScreen({super.key, required this.currentUserProfile});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  final _supabase = Supabase.instance.client;
  final _searchCtrl = TextEditingController();

  List<RecordMap> _payments = [];
  List<RecordMap> _projects = [];
  bool _isLoading = true;
  String _statusFilter = 'All';
  String? _projectFilterId;

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();

  final List<String> _filterOptions = const [
    'All',
    'Pending PO Approval',
    'PO Approved',
    'Pending Accountant Verification',
    'Needs Clarification',
    'Pending PV Approval',
    'PV Approved',
    'Paid & Completed',
    'PO Rejected',
  ];

  @override
  void initState() {
    super.initState();
    _fetchInitialData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchInitialData() async {
    setState(() => _isLoading = true);
    try {
      final paymentsRes = await _supabase
          .from('payments')
          .select(
            '*, projects(id, project_code, project_name, budget), payment_documents(id, doc_type, file_name, file_url, uploaded_at)',
          )
          .order('created_at', ascending: false);

      final projectsRes = await _supabase
          .from('projects')
          .select()
          .order('project_code', ascending: true);

      List<RecordMap> allProjects = List<RecordMap>.from(projectsRes);
      List<RecordMap> allPayments = List<RecordMap>.from(paymentsRes);

      if (_userRole == 'pic') {
        allProjects = allProjects.where((proj) {
          final assigned = List<String>.from(proj['assigned_pic_ids'] ?? []);
          return assigned.contains(_userId);
        }).toList();

        final allowedProjectIds =
            allProjects.map((p) => p['id'].toString()).toSet();
        allPayments = allPayments.where((pay) {
          return pay['pic_id']?.toString() == _userId ||
              allowedProjectIds.contains(pay['project_id']?.toString());
        }).toList();
      }

      if (mounted) {
        setState(() {
          _payments = allPayments;
          _projects = allProjects;
          if (_projectFilterId != null &&
              !allProjects
                  .any((p) => p['id'].toString() == _projectFilterId)) {
            _projectFilterId = null;
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading records: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Paid & Completed':
        return Colors.green.shade700;
      case 'Pending PO Approval':
        return Colors.purple.shade700;
      case 'PO Approved':
        return Colors.indigo.shade700;
      case 'Pending Accountant Verification':
        return Colors.blue.shade700;
      case 'Needs Clarification':
        return Colors.orange.shade800;
      case 'Pending PV Approval':
        return Colors.deepPurple.shade600;
      case 'PV Approved':
        return Colors.teal.shade700;
      case 'PO Rejected':
        return Colors.red.shade700;
      default:
        return Colors.grey.shade700;
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchCtrl.text.trim().toLowerCase();

    final filtered = _payments.where((p) {
      if (_statusFilter != 'All' &&
          (p['status'] ?? '').toString() != _statusFilter) {
        return false;
      }
      if (_projectFilterId != null &&
          p['project_id']?.toString() != _projectFilterId) {
        return false;
      }
      if (query.isNotEmpty) {
        final hay = [
          p['supplier_name'],
          p['payment_ref'],
          p['po_number'],
          p['pv_number'],
          p['invoice_number'],
          p['project_ref'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'PO & Payment Control',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              IconButton(
                tooltip: 'Refresh Records',
                onPressed: _fetchInitialData,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'Search supplier, REQ#, PO#, PV#...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String?>(
                  value: _projectFilterId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Filter by Project',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All Projects'),
                    ),
                    ..._projects.map(
                      (p) => DropdownMenuItem<String?>(
                        value: p['id'].toString(),
                        child: Text(
                          '${p['project_code']} - ${p['project_name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (val) => setState(() => _projectFilterId = val),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _filterOptions.map((status) {
                final isSelected = _statusFilter == status;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(status),
                    selected: isSelected,
                    onSelected: (_) => setState(() => _statusFilter = status),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No matching procurement records found.',
                          style: TextStyle(color: Colors.grey, fontSize: 15),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final pay = filtered[index];
                          final status =
                              (pay['status'] ?? 'Pending PO Approval')
                                  .toString();
                          final color = _getStatusColor(status);
                          final docs =
                              List<dynamic>.from(pay['payment_documents'] ?? []);
                          final proj = pay['projects'];
                          final projLabel = proj != null
                              ? '${proj['project_code']} - ${proj['project_name']}'
                              : (pay['project_ref'] ?? '-').toString();

                          return Card(
                            elevation: 1.5,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                showDialog(
                                  context: context,
                                  builder: (_) => PaymentDetailDialog(
                                    payment: pay,
                                    currentUserProfile:
                                        widget.currentUserProfile,
                                    onUpdated: _fetchInitialData,
                                  ),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 6,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: color.withValues(
                                                      alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                    color: color.withValues(
                                                        alpha: 0.4),
                                                  ),
                                                ),
                                                child: Text(
                                                  status,
                                                  style: TextStyle(
                                                    color: color,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                (pay['supplier_name'] ??
                                                        'Supplier')
                                                    .toString(),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            'Project: $projLabel • PIC: ${pay['pic_name'] ?? '-'}',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 14,
                                            runSpacing: 4,
                                            children: [
                                              Text(
                                                'Ref: ${pay['payment_ref'] ?? '-'}',
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                              if (pay['po_number'] != null)
                                                Text(
                                                  'PO: ${pay['po_number']}',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.bold,
                                                    color: Color(0xFF1E3A8A),
                                                  ),
                                                ),
                                              if (pay['pv_number'] != null)
                                                Text(
                                                  'PV: ${pay['pv_number']}',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.teal.shade700,
                                                  ),
                                                ),
                                              Text(
                                                'Due: ${pay['due_date'] ?? '-'}',
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                              Text(
                                                'Docs: ${docs.length}',
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          formatRm(
                                              pay['invoice_amount'] as num?),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                            color: Color(0xFF1E3A8A),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        const Text(
                                          'Open Details →',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.blueGrey,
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