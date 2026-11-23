import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RecordMap = Map<String, dynamic>;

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
  List<RecordMap> _allPayments = [];
  String? _selectedProjectId;
  String _quickFilter = 'all'; // 'all', 'urgent', 'pending_po', 'pending_verify'
  bool _isLoading = true;

  // State Kalendar
  late DateTime _focusedMonth;
  late DateTime _selectedDay;

  static const List<Color> _projectPalette = [
    Color(0xFF1E3A8A), // Biru Gelap
    Color(0xFF0D9488), // Teal
    Color(0xFFD97706), // Oren Amber
    Color(0xFF7C3AED), // Ungu
    Color(0xFF0284C7), // Biru Cerah
    Color(0xFFDB2777), // Magenta
    Color(0xFF16A34A), // Hijau
  ];

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => (widget.currentUserProfile['id'] ?? '').toString();
  String get _userName => (widget.currentUserProfile['full_name'] ??
          widget.currentUserProfile['name'] ??
          'PIC')
      .toString();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _focusedMonth = DateTime(now.year, now.month, 1);
    _selectedDay = DateTime(now.year, now.month, now.day);
    _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    setState(() => _isLoading = true);
    try {
      final projectsRes = await _supabase
          .from('projects')
          .select()
          .order('end_date', ascending: true);

      final paymentsRes = await _supabase
          .from('payments')
          .select()
          .order('due_date', ascending: true);

      List<RecordMap> projects = List<RecordMap>.from(projectsRes);
      List<RecordMap> payments = List<RecordMap>.from(paymentsRes);

      if (_userRole == 'pic') {
        projects = projects.where((proj) {
          final assigned = List<String>.from(proj['assigned_pic_ids'] ?? []);
          return assigned.contains(_userId);
        }).toList();

        final allowedProjectIds = projects.map((p) => p['id']).toSet();
        payments = payments.where((pay) {
          return pay['pic_id'] == _userId ||
              allowedProjectIds.contains(pay['project_id']);
        }).toList();
      }

      if (mounted) {
        setState(() {
          _accessibleProjects = projects;
          _allPayments = payments;
          if (_selectedProjectId != null &&
              !projects.any((p) => p['id'] == _selectedProjectId)) {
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
            content: Text('Error loading dashboard: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Map<String, Color> get _projectColorsById {
    final map = <String, Color>{};
    for (int i = 0; i < _accessibleProjects.length; i++) {
      final id = _accessibleProjects[i]['id'].toString();
      map[id] = _projectPalette[i % _projectPalette.length];
    }
    return map;
  }

  Map<String, RecordMap> get _projectsById {
    final map = <String, RecordMap>{};
    for (final p in _accessibleProjects) {
      map[p['id'].toString()] = p;
    }
    return map;
  }

  List<RecordMap> get _filteredPayments {
    if (_selectedProjectId == null) return _allPayments;
    return _allPayments
        .where((p) => p['project_id'] == _selectedProjectId)
        .toList();
  }

  RecordMap? get _selectedProject {
    if (_selectedProjectId == null) return null;
    try {
      return _accessibleProjects
          .firstWhere((p) => p['id'] == _selectedProjectId);
    } catch (_) {
      return null;
    }
  }

  bool _isCompletedOrRejected(RecordMap payment) {
    final status = (payment['status'] ?? '').toString();
    return status == 'Verified' ||
        status == 'PV Issued / Paid' ||
        status == 'Paid & Completed' ||
        status == 'PO Rejected';
  }

  int? _daysFromToday(RecordMap payment) {
    final due = DateTime.tryParse((payment['due_date'] ?? '').toString());
    if (due == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(due.year, due.month, due.day);
    return dueDay.difference(today).inDays;
  }

  bool _isOverdue(RecordMap payment) {
    if (_isCompletedOrRejected(payment)) return false;
    final diff = _daysFromToday(payment);
    return diff != null && diff < 0;
  }

  bool _isDueSoon(RecordMap payment) {
    if (_isCompletedOrRejected(payment)) return false;
    final diff = _daysFromToday(payment);
    return diff != null && diff >= 0 && diff <= 7;
  }

  String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPayments;
    final selectedProj = _selectedProject;
    final projectColors = _projectColorsById;
    final projectsById = _projectsById;

    double totalCommitted = 0;
    double pendingPoAmount = 0;
    int pendingPoCount = 0;
    double pendingVerifyAmount = 0;
    int pendingVerifyCount = 0;
    int urgentDeadlineCount = 0;

    final overdueItems = <RecordMap>[];
    final dueSoonItems = <RecordMap>[];

    for (final p in filtered) {
      final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;
      final status = (p['status'] ?? '').toString();

      if (status != 'PO Rejected') {
        totalCommitted += amt;
      }
      if (status == 'Pending PO Approval') {
        pendingPoCount++;
        pendingPoAmount += amt;
      }
      if (status == 'Paid - Pending Verification' ||
          status == 'Pending Accountant Verification') {
        pendingVerifyCount++;
        pendingVerifyAmount += amt;
      }
      if (_isOverdue(p)) {
        urgentDeadlineCount++;
        overdueItems.add(p);
      } else if (_isDueSoon(p)) {
        urgentDeadlineCount++;
        dueSoonItems.add(p);
      }
    }

    // Senarai tindakan aktif mengikut quick filter
    final watchlist = filtered.where((p) {
      if (_isCompletedOrRejected(p)) return false;
      final status = (p['status'] ?? '').toString();
      if (_quickFilter == 'urgent') {
        return _isOverdue(p) || _isDueSoon(p);
      } else if (_quickFilter == 'pending_po') {
        return status == 'Pending PO Approval';
      } else if (_quickFilter == 'pending_verify') {
        return status == 'Paid - Pending Verification' ||
            status == 'Pending Accountant Verification';
      }
      return true;
    }).toList();

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. HEADER & PENAPIS PROJEK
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
                    'Control & Analytics Dashboard',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Pantau bajet projek, kelulusan PO/PV, dan tarikh akhir bayaran.',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 310,
                    child: DropdownButtonFormField<String?>(
                      isExpanded: true,
                      value: _selectedProjectId,
                      decoration: const InputDecoration(
                        labelText: 'Tapis Mengikut Projek',
                        prefixIcon: Icon(Icons.folder_special_outlined),
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Semua Projek Dibenarkan'),
                        ),
                        ..._accessibleProjects.map((proj) {
                          final id = proj['id'].toString();
                          final color =
                              projectColors[id] ?? const Color(0xFF1E3A8A);
                          return DropdownMenuItem<String?>(
                            value: id,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                      color: color, shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '${proj['project_code']} - ${proj['project_name']}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                      onChanged: (val) {
                        setState(() => _selectedProjectId = val);
                      },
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

          // 2. BAR BUTANG SHORTCUT PANTAS IKUT ROLE
          _buildQuickShortcutsBar(
            pendingPoCount: pendingPoCount,
            pendingVerifyCount: pendingVerifyCount,
            urgentDeadlineCount: urgentDeadlineCount,
          ),
          const SizedBox(height: 16),

          // 3. BANNER AMARAN PINTAR (OVERDUE & HAMPIR DUE)
          _buildReminderBanner(overdueItems, dueSoonItems, projectsById),
          const SizedBox(height: 18),

          // 4. RODA BAJET & KEMAJUAN PROJEK (BUDGET / PROGRESS WHEELS)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.pie_chart_outline,
                      size: 20, color: Color(0xFF1E3A8A)),
                  const SizedBox(width: 8),
                  Text(
                    _userRole == 'pic'
                        ? 'Projek Tugasan Saya & Kemajuan (${_accessibleProjects.length})'
                        : 'Roda Analitik Bajet Setiap Projek (${_accessibleProjects.length})',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              if (_selectedProjectId != null)
                TextButton.icon(
                  onPressed: () => setState(() => _selectedProjectId = null),
                  icon: const Icon(Icons.clear, size: 16),
                  label: const Text('Tunjuk Semua Projek'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_accessibleProjects.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text('Tiada projek aktif direkodkan buat masa ini.'),
            )
          else
            SizedBox(
              height: 158,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _accessibleProjects.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final proj = _accessibleProjects[index];
                  final projId = proj['id'].toString();
                  final projColor =
                      projectColors[projId] ?? const Color(0xFF1E3A8A);
                  final projPayments = _allPayments
                      .where((p) => p['project_id'].toString() == projId)
                      .toList();
                  final isSelected = _selectedProjectId == projId;

                  return _buildBudgetWheelCard(
                    proj: proj,
                    projPayments: projPayments,
                    projColor: projColor,
                    isSelected: isSelected,
                    onTap: () {
                      setState(() {
                        _selectedProjectId = isSelected ? null : projId;
                      });
                    },
                  );
                },
              ),
            ),
          const SizedBox(height: 18),

          // 5. KAD RINGKASAN KPI
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth > 900
                  ? (constraints.maxWidth - 36) / 4
                  : (constraints.maxWidth - 12) / 2;

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Total Committed / Spend',
                    value: _currencyFormat.format(totalCommitted),
                    subtitle: '${filtered.length} rekod aktif',
                    icon: Icons.account_balance_wallet,
                    color: const Color(0xFF1E3A8A),
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Pending Boss PO Approval',
                    value: '$pendingPoCount Permohonan',
                    subtitle: _currencyFormat.format(pendingPoAmount),
                    icon: Icons.approval,
                    color: Colors.purple.shade700,
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Pending Accountant Check',
                    value: '$pendingVerifyCount Item',
                    subtitle: _currencyFormat.format(pendingVerifyAmount),
                    icon: Icons.fact_check,
                    color: Colors.teal.shade700,
                  ),
                  _buildKpiCard(
                    width: cardWidth,
                    title: 'Overdue / Due <= 7 Hari',
                    value: '$urgentDeadlineCount Amaran',
                    subtitle: 'Perlu tindakan segera',
                    icon: Icons.warning_amber_rounded,
                    color: urgentDeadlineCount > 0
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 22),

          // 6. KALENDAR JADUAL BAYARAN BERWARNA MENGIKUT PROJEK
          _buildProjectCalendar(
            payments: filtered,
            projectsById: projectsById,
            projectColors: projectColors,
          ),
          const SizedBox(height: 22),

          // 7. SENARAI TINDAKAN & DEADLINE AKTIF
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.schedule,
                      size: 20, color: Color(0xFF1E3A8A)),
                  const SizedBox(width: 8),
                  Text(
                    selectedProj == null
                        ? 'Senarai Tindakan & Deadline Aktif (${watchlist.length})'
                        : 'Tindakan Aktif: ${selectedProj['project_code']} (${watchlist.length})',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              if (_quickFilter != 'all')
                TextButton(
                  onPressed: () => setState(() => _quickFilter = 'all'),
                  child: const Text('Reset Penapis'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (watchlist.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: const Center(
                child: Text(
                  'Tiada rekod tertunggak atau pending untuk paparan ini.',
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
                final status = (item['status'] ?? 'Upcoming').toString();
                final projId = (item['project_id'] ?? '').toString();
                final proj = projectsById[projId];
                final projColor =
                    projectColors[projId] ?? const Color(0xFF1E3A8A);

                Color badgeColor = Colors.indigo.shade600;
                if (overdue) {
                  badgeColor = Colors.red.shade700;
                } else if (dueSoon || status == 'Pending PO Approval') {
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
                    onTap: () => _showPaymentQuickSummary(item, proj),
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
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        if (proj != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: projColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              proj['project_code'] ?? 'PROJ',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: projColor,
                              ),
                            ),
                          ),
                        Text(
                          item['supplier_name'] ?? 'Supplier',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (item['po_number'] != null)
                          _miniTag(item['po_number'].toString(), Colors.teal),
                        if ((item['payment_ref'] ?? '').toString().isNotEmpty)
                          _miniTag(item['payment_ref'].toString(), Colors.grey),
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

  // =========================================================================
  // WIDGET 1: BAR SHORTCUT PANTAS IKUT ROLE
  // =========================================================================
  Widget _buildQuickShortcutsBar({
    required int pendingPoCount,
    required int pendingVerifyCount,
    required int urgentDeadlineCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (_userRole == 'boss' || _userRole == 'accountant')
          ElevatedButton.icon(
            onPressed: _showQuickCreateProjectDialog,
            icon: const Icon(Icons.add_business, size: 18),
            label: const Text('+ Projek Baru'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
          ),
        if (_userRole == 'pic')
          ElevatedButton.icon(
            onPressed: _showQuickRequestPoDialog,
            icon: const Icon(Icons.request_quote, size: 18),
            label: const Text('+ Mohon PO Pantas'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
          ),
        if (_userRole == 'boss')
          FilterChip(
            avatar: const Icon(Icons.approval, size: 16),
            label: Text('Pending PO ($pendingPoCount)'),
            selected: _quickFilter == 'pending_po',
            onSelected: (sel) =>
                setState(() => _quickFilter = sel ? 'pending_po' : 'all'),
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
          avatar: Icon(Icons.warning_amber_rounded,
              size: 16,
              color: urgentDeadlineCount > 0 ? Colors.red.shade700 : null),
          label: Text('Overdue / Urgent ($urgentDeadlineCount)'),
          selected: _quickFilter == 'urgent',
          onSelected: (sel) =>
              setState(() => _quickFilter = sel ? 'urgent' : 'all'),
        ),
      ],
    );
  }

  // =========================================================================
  // WIDGET 2: BANNER AMARAN OVERDUE & HAMPIR DUE
  // =========================================================================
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
                'Semua bayaran terkawal. Tiada rekod overdue atau hampir due dalam 7 hari.',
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
            title: 'AMARAN OVERDUE (${overdueItems.length} Bayaran Tertunggak)',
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
            title: 'PERINGATAN HAMPIR DUE (${dueSoonItems.length} Dalam 7 Hari)',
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
                : 'Projek';
            final supplier = (p['supplier_name'] ?? 'Supplier').toString();
            final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;
            final diff = (_daysFromToday(p) ?? 0).abs();
            final tag = isOverdue
                ? 'Lewat $diff hari'
                : (diff == 0 ? 'Due Hari Ini' : 'Tinggal $diff hari');

            return InkWell(
              onTap: () => _showPaymentQuickSummary(p, proj),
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
                            fontWeight: FontWeight.bold),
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

  // =========================================================================
  // WIDGET 3: KAD RODA BAJET / KEMAJUAN PROJEK (DONUT WHEEL)
  // =========================================================================
  Widget _buildBudgetWheelCard({
    required RecordMap proj,
    required List<RecordMap> projPayments,
    required Color projColor,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final code = (proj['project_code'] ?? '').toString();
    final name = (proj['project_name'] ?? 'Tanpa Nama').toString();
    final budget = (proj['budget'] as num?)?.toDouble() ?? 0.0;

    final committedSpend = projPayments
        .where((p) => (p['status'] ?? '') != 'PO Rejected')
        .fold<double>(
            0.0, (sum, p) => sum + ((p['invoice_amount'] as num?)?.toDouble() ?? 0.0));

    final remaining = budget - committedSpend;
    final budgetRatio = budget > 0 ? (committedSpend / budget) : 0.0;

    final totalTasks = projPayments.length;
    final completedTasks =
        projPayments.where((p) => _isCompletedOrRejected(p)).length;
    final picRatio = totalTasks > 0 ? (completedTasks / totalTasks) : 0.0;

    final isPic = _userRole == 'pic';
    final displayRatio = isPic ? picRatio : budgetRatio;

    Color ringColor = projColor;
    if (!isPic) {
      if (budgetRatio >= 1.0) {
        ringColor = Colors.red.shade700;
      } else if (budgetRatio >= 0.8) {
        ringColor = Colors.orange.shade700;
      } else {
        ringColor = Colors.teal.shade600;
      }
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 285,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected
              ? projColor.withValues(alpha: 0.06)
              : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? projColor : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration:
                      BoxDecoration(color: projColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '$code — $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 76,
                  height: 76,
                  child: CustomPaint(
                    painter: _DonutWheelPainter(
                      progress: displayRatio.clamp(0.0, 1.0),
                      color: ringColor,
                      backgroundColor: Colors.grey.shade200,
                    ),
                    child: Center(
                      child: Text(
                        '${(displayRatio * 100).toStringAsFixed(0)}%',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: ringColor,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: isPic
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Kemajuan Rekod',
                                style: TextStyle(
                                    fontSize: 11, color: Colors.grey.shade600)),
                            Text(
                              '$completedTasks / $totalTasks Selesai',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Jumlah PO: ${_currencyFormat.format(committedSpend)}',
                              style: TextStyle(
                                  fontSize: 11.5, color: Colors.grey.shade800),
                            ),
                            Text(
                              'Tamat: ${proj['end_date'] ?? '-'}',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Bajet: ${_currencyFormat.format(budget)}',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.grey.shade700)),
                            const SizedBox(height: 3),
                            Text(
                                'Guna: ${_currencyFormat.format(committedSpend)}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 11.5)),
                            const SizedBox(height: 3),
                            Text(
                              remaining >= 0
                                  ? 'Baki: ${_currencyFormat.format(remaining)}'
                                  : 'Over: ${_currencyFormat.format(remaining.abs())}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: remaining >= 0
                                    ? Colors.teal.shade700
                                    : Colors.red.shade700,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // WIDGET 4: KALENDAR PEMBAYARAN BERWARNA MENGIKUT PROJEK
  // =========================================================================
  Widget _buildProjectCalendar({
    required List<RecordMap> payments,
    required Map<String, RecordMap> projectsById,
    required Map<String, Color> projectColors,
  }) {
    final eventsByDate = <String, List<RecordMap>>{};
    for (final p in payments) {
      final parsed = DateTime.tryParse((p['due_date'] ?? '').toString());
      if (parsed == null) continue;
      final key = _dateKey(parsed);
      eventsByDate.putIfAbsent(key, () => []).add(p);
    }

    final firstWeekday = _focusedMonth.weekday;
    final daysInMonth =
        DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
    final selectedEvents = eventsByDate[_dateKey(_selectedDay)] ?? [];

    const monthNames = [
      'Januari', 'Februari', 'Mac', 'April', 'Mei', 'Jun',
      'Julai', 'Ogos', 'September', 'Oktober', 'November', 'Disember'
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.calendar_month,
                      size: 20, color: Color(0xFF1E3A8A)),
                  SizedBox(width: 8),
                  Text(
                    'Kalendar Tarikh Bayaran Projek',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() {
                        _focusedMonth = DateTime(
                            _focusedMonth.year, _focusedMonth.month - 1, 1);
                      });
                    },
                  ),
                  Text(
                    '${monthNames[_focusedMonth.month - 1]} ${_focusedMonth.year}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () {
                      setState(() {
                        _focusedMonth = DateTime(
                            _focusedMonth.year, _focusedMonth.month + 1, 1);
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
          if (_accessibleProjects.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: _accessibleProjects.map((proj) {
                final id = proj['id'].toString();
                final color = projectColors[id] ?? const Color(0xFF1E3A8A);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration:
                          BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${proj['project_code']} (${proj['project_name']})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ],
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: ['Isn', 'Sel', 'Rab', 'Kha', 'Jum', 'Sab', 'Ahd']
                .map((d) => Expanded(
                      child: Center(
                        child: Text(d,
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: Colors.grey.shade600)),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: (firstWeekday - 1) + daysInMonth,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.45,
            ),
            itemBuilder: (context, index) {
              if (index < firstWeekday - 1) return const SizedBox.shrink();
              final dayNum = index - (firstWeekday - 1) + 1;
              final currentDay =
                  DateTime(_focusedMonth.year, _focusedMonth.month, dayNum);
              final key = _dateKey(currentDay);
              final dayEvents = eventsByDate[key] ?? [];
              final isSelected = _dateKey(_selectedDay) == key;

              return InkWell(
                onTap: () => setState(() => _selectedDay = currentDay),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF1E3A8A).withValues(alpha: 0.08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF1E3A8A)
                          : Colors.grey.shade200,
                      width: isSelected ? 1.5 : 0.8,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$dayNum',
                        style: TextStyle(
                          fontWeight:
                              isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 12.5,
                        ),
                      ),
                      if (dayEvents.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: dayEvents.take(4).map((e) {
                            final projId = (e['project_id'] ?? '').toString();
                            final dotColor =
                                projectColors[projId] ?? const Color(0xFF1E3A8A);
                            return Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(
                                  color: dotColor, shape: BoxShape.circle),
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
          const Divider(height: 22),
          Text(
            'Jadual pada ${_selectedDay.day}/${_selectedDay.month}/${_selectedDay.year} (${selectedEvents.length} rekod):',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 6),
          if (selectedEvents.isEmpty)
            Text('Tiada tarikh akhir bayaran pada hari ini.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600))
          else
            ...selectedEvents.map((p) {
              final projId = (p['project_id'] ?? '').toString();
              final proj = projectsById[projId];
              final projName = proj != null
                  ? '${proj['project_code']} - ${proj['project_name']}'
                  : 'Projek';
              final projColor =
                  projectColors[projId] ?? const Color(0xFF1E3A8A);
              final supplier = (p['supplier_name'] ?? 'Supplier').toString();
              final status = (p['status'] ?? '').toString();
              final amt = (p['invoice_amount'] as num?)?.toDouble() ?? 0.0;

              return Card(
                elevation: 0,
                color: Colors.grey.shade50,
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  onTap: () => _showPaymentQuickSummary(p, proj),
                  leading: CircleAvatar(radius: 6, backgroundColor: projColor),
                  title: Text('$projName — $supplier',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('Status: $status',
                      style: const TextStyle(fontSize: 11.5)),
                  trailing: Text(
                    _currencyFormat.format(amt),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // =========================================================================
  // DIALOG TINDAKAN PANTAS (SHORTCUT MODALS)
  // =========================================================================
  void _showPaymentQuickSummary(RecordMap item, RecordMap? proj) {
    final amt = (item['invoice_amount'] as num?)?.toDouble() ?? 0.0;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(item['supplier_name'] ?? 'Butiran Bayaran'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (proj != null)
              Text('Projek: ${proj['project_code']} — ${proj['project_name']}'),
            const SizedBox(height: 6),
            Text('No. Rujukan: ${item['payment_ref'] ?? '-'}'),
            Text('No. PO: ${item['po_number'] ?? 'Belum dijana'}'),
            Text('Jumlah: ${_currencyFormat.format(amt)}'),
            Text('Tarikh Due: ${item['due_date'] ?? '-'}'),
            Text('PIC: ${item['pic_name'] ?? '-'}'),
            const SizedBox(height: 8),
            Text(
              'Status Semasa: ${item['status'] ?? '-'}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(
              'Nota: Buka tab PO & Payments untuk muat naik dokumen atau sahkan kelulusan.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  void _showQuickCreateProjectDialog() {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final budgetCtrl = TextEditingController();
    final endDateCtrl = TextEditingController(
      text: DateFormat('yyyy-MM-dd')
          .format(DateTime.now().add(const Duration(days: 60))),
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Daftar Projek Baru Pantas'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(
                    labelText: 'Kod Projek (cth: PRJ-2026-01)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nama Projek'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: budgetCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Bajet (RM)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: endDateCtrl,
                decoration: const InputDecoration(
                    labelText: 'Tarikh Tamat (YYYY-MM-DD)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () async {
              if (codeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) {
                return;
              }
              try {
                await _supabase.from('projects').insert({
                  'project_code': codeCtrl.text.trim(),
                  'project_name': nameCtrl.text.trim(),
                  'budget': double.tryParse(budgetCtrl.text.trim()) ?? 0,
                  'end_date': endDateCtrl.text.trim(),
                  'assigned_pic_ids': [],
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadDashboardData();
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Gagal simpan projek: $e')),
                  );
                }
              }
            },
            child: const Text('Simpan Projek'),
          ),
        ],
      ),
    );
  }

  void _showQuickRequestPoDialog() {
    if (_accessibleProjects.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Anda belum ditugaskan ke mana-mana projek.')),
      );
      return;
    }

    String selectedProjId = _accessibleProjects.first['id'].toString();
    final supplierCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final dueDateCtrl = TextEditingController(
      text: DateFormat('yyyy-MM-dd')
          .format(DateTime.now().add(const Duration(days: 14))),
    );

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Permohonan PO Pantas'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: selectedProjId,
                  decoration: const InputDecoration(labelText: 'Pilih Projek'),
                  items: _accessibleProjects.map((p) {
                    return DropdownMenuItem<String>(
                      value: p['id'].toString(),
                      child:
                          Text('${p['project_code']} - ${p['project_name']}'),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedProjId = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: supplierCtrl,
                  decoration: const InputDecoration(labelText: 'Nama Pembekal'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: amountCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Jumlah (RM)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dueDateCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Tarikh Due Bayaran (YYYY-MM-DD)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                if (supplierCtrl.text.trim().isEmpty) return;
                try {
                  final ref =
                      'REQ-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
                  await _supabase.from('payments').insert({
                    'project_id': selectedProjId,
                    'pic_id': _userId,
                    'pic_name': _userName,
                    'supplier_name': supplierCtrl.text.trim(),
                    'payment_ref': ref,
                    'invoice_amount':
                        double.tryParse(amountCtrl.text.trim()) ?? 0,
                    'due_date': dueDateCtrl.text.trim(),
                    'status': 'Pending PO Approval',
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _loadDashboardData();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gagal hantar permohonan: $e')),
                    );
                  }
                }
              },
              child: const Text('Hantar ke Boss'),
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