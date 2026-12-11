import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RecordMap = Map<String, dynamic>;

class ProjectsScreen extends StatefulWidget {
  final RecordMap currentUserProfile;

  const ProjectsScreen({super.key, required this.currentUserProfile});

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  final _supabase = Supabase.instance.client;
  final _currencyFormat = NumberFormat.currency(locale: 'en_MY', symbol: 'RM ');

  List<RecordMap> _projects = [];
  List<RecordMap> _picStaffList = [];
  bool _isLoading = true;

  String get _userRole =>
      (widget.currentUserProfile['role'] ?? 'pic').toString().toLowerCase();
  String get _userId => widget.currentUserProfile['id'] ?? '';
  bool get _canManageProjects =>
      _userRole == 'accountant' ||
      _userRole == 'manager' ||
      _userRole == 'boss';

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  Future<void> _fetchData() async {
    setState(() => _isLoading = true);
    try {
      final projectsRes = await _supabase
          .from('projects')
          .select()
          .order('end_date', ascending: true);

      final staffRes = await _supabase
          .from('profiles')
          .select('id, full_name, email, role')
          .eq('role', 'pic')
          .order('full_name', ascending: true);

      List<RecordMap> allProjects = List<RecordMap>.from(projectsRes);

      if (_userRole == 'pic') {
        allProjects = allProjects.where((proj) {
          final assigned = List<String>.from(proj['assigned_pic_ids'] ?? []);
          return assigned.contains(_userId);
        }).toList();
      }

      if (mounted) {
        setState(() {
          _projects = allProjects;
          _picStaffList = List<RecordMap>.from(staffRes);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        _showSnack('Failed to load projects: $e', isError: true);
      }
    }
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

  void _openProjectDialog({RecordMap? existingProject}) {
    final isEdit = existingProject != null;
    final codeCtrl = TextEditingController(
      text: existingProject?['project_code'] ??
          'PRJ-${DateTime.now().year}-${DateTime.now().millisecondsSinceEpoch.toString().substring(9)}',
    );
    final nameCtrl =
        TextEditingController(text: existingProject?['project_name'] ?? '');
    final clientCtrl =
        TextEditingController(text: existingProject?['client_name'] ?? '');
    final budgetCtrl = TextEditingController(
      text: existingProject != null
          ? (existingProject['budget'] ?? 0).toString()
          : '',
    );

    DateTime startDate = existingProject?['start_date'] != null
        ? DateTime.parse(existingProject!['start_date'])
        : DateTime.now();
    DateTime endDate = existingProject?['end_date'] != null
        ? DateTime.parse(existingProject!['end_date'])
        : DateTime.now().add(const Duration(days: 60));

    String status = existingProject?['status'] ?? 'Active';
    final Set<String> selectedPicIds = Set<String>.from(
      existingProject?['assigned_pic_ids'] ?? [],
    );
    bool isSaving = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
              isEdit ? 'Edit Project & PIC Assignment' : 'Create New Project'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: codeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Project Code *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          initialValue: status,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'Active', child: Text('Active')),
                            DropdownMenuItem(
                                value: 'On Hold', child: Text('On Hold')),
                            DropdownMenuItem(
                                value: 'Completed', child: Text('Completed')),
                          ],
                          onChanged: (val) {
                            if (val != null) setDialogState(() => status = val);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Project Name *',
                      hintText: 'e.g. MRT Station B Renovation',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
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
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: budgetCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Approved Budget (RM) *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.play_arrow, size: 16),
                          label: Text(
                            'Start: ${DateFormat('dd MMM yyyy').format(startDate)}',
                          ),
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
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.flag,
                              size: 16, color: Colors.red),
                          label: Text(
                            'Deadline: ${DateFormat('dd MMM yyyy').format(endDate)}',
                          ),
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
                  const SizedBox(height: 16),
                  const Text(
                    'Assign Authorized PICs (Only selected PICs can request POs for this project):',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  if (_picStaffList.isEmpty)
                    const Text(
                      'No PIC accounts found. Register PIC users first.',
                      style: TextStyle(color: Colors.orange, fontSize: 12),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _picStaffList.map((pic) {
                        final picId = pic['id'] as String;
                        final isSelected = selectedPicIds.contains(picId);
                        return FilterChip(
                          avatar: Icon(
                            isSelected
                                ? Icons.check_circle
                                : Icons.person_outline,
                            size: 16,
                          ),
                          label: Text(pic['full_name'] ?? 'PIC'),
                          selected: isSelected,
                          onSelected: (val) {
                            setDialogState(() {
                              if (val) {
                                selectedPicIds.add(picId);
                              } else {
                                selectedPicIds.remove(picId);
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
                      final code = codeCtrl.text.trim();
                      final name = nameCtrl.text.trim();
                      final budget = double.tryParse(budgetCtrl.text.trim());

                      if (code.isEmpty || name.isEmpty || budget == null) {
                        _showSnack(
                          'Please enter Project Code, Project Name, and valid Budget.',
                          isError: true,
                        );
                        return;
                      }

                      setDialogState(() => isSaving = true);

                      final payload = <String, dynamic>{
                        'project_code': code,
                        'project_name': name,
                        'client_name': clientCtrl.text.trim(),
                        'budget': budget,
                        'start_date':
                            DateFormat('yyyy-MM-dd').format(startDate),
                        'end_date': DateFormat('yyyy-MM-dd').format(endDate),
                        'assigned_pic_ids': selectedPicIds.toList(),
                        'status': status,
                      };

                      try {
                        if (isEdit) {
                          await _supabase
                              .from('projects')
                              .update(payload)
                              .eq('id', existingProject['id']);
                        } else {
                          payload['created_by'] = _userId;
                          await _supabase.from('projects').insert(payload);
                        }

                        if (ctx.mounted) Navigator.pop(ctx);
                        _showSnack(isEdit
                            ? 'Project updated successfully!'
                            : 'New project created!');
                        _fetchData();
                      } catch (e) {
                        setDialogState(() => isSaving = false);
                        _showSnack('Error saving project: $e', isError: true);
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : Text(isEdit ? 'Update Project' : 'Save Project'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeadlineBadge(String? endDateStr, String status) {
    if (status == 'Completed') {
      return _pill('Completed', Colors.green.shade700);
    }
    if (endDateStr == null) return const SizedBox.shrink();

    final deadline = DateTime.tryParse(endDateStr);
    if (deadline == null) return const SizedBox.shrink();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = deadline.difference(today).inDays;

    if (diff < 0) {
      return _pill('Overdue by ${diff.abs()}d', Colors.red.shade700);
    } else if (diff <= 7) {
      return _pill('Due in ${diff}d', Colors.orange.shade800);
    } else {
      return _pill('$diff days left', Colors.blue.shade700);
    }
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style:
            TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }

  String _resolvePicNames(List<dynamic> picIds) {
    if (picIds.isEmpty) return 'No PIC assigned';
    final names = picIds.map((id) {
      final match = _picStaffList.firstWhere(
        (s) => s['id'] == id,
        orElse: () => {'full_name': 'Unknown PIC'},
      );
      return match['full_name'];
    }).toList();
    return names.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Projects & PIC Assignment',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _canManageProjects
                        ? 'Manage project budgets, deadlines, and authorized PIC access.'
                        : 'Projects assigned to you. Only assigned projects can be used for PO requests.',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ],
              ),
              Row(
                children: [
                  if (_canManageProjects)
                    ElevatedButton.icon(
                      onPressed: () => _openProjectDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text('New Project'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1E3A8A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 14),
                      ),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh Projects',
                    onPressed: _fetchData,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _projects.isEmpty
                    ? Center(
                        child: Text(
                          _canManageProjects
                              ? 'No projects created yet. Click "New Project" to start.'
                              : 'No projects have been assigned to you yet. Contact Accountant or Manager.',
                          style:
                              const TextStyle(color: Colors.grey, fontSize: 15),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _projects.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final proj = _projects[index];
                          final budget =
                              (proj['budget'] as num?)?.toDouble() ?? 0.0;
                          final assignedIds =
                              List<dynamic>.from(proj['assigned_pic_ids'] ?? []);

                          return Card(
                            elevation: 1.5,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF1E3A8A)
                                                    .withValues(alpha: 0.1),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                proj['project_code'] ?? '',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF1E3A8A),
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              proj['project_name'] ?? '',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 16,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            _buildDeadlineBadge(
                                              proj['end_date'],
                                              proj['status'] ?? 'Active',
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 20,
                                          runSpacing: 4,
                                          children: [
                                            Text(
                                              'Client: ${proj['client_name']?.isNotEmpty == true ? proj['client_name'] : '-'}',
                                              style: TextStyle(
                                                  color: Colors.grey.shade700,
                                                  fontSize: 13),
                                            ),
                                            Text(
                                              'Budget: ${_currencyFormat.format(budget)}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                              ),
                                            ),
                                            Text(
                                              'Deadline: ${proj['end_date'] ?? '-'}',
                                              style: TextStyle(
                                                color: Colors.red.shade700,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            const Icon(Icons.engineering,
                                                size: 15, color: Colors.grey),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                'Assigned PICs: ${_resolvePicNames(assignedIds)}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade800,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (_canManageProjects)
                                    IconButton(
                                      tooltip: 'Edit Project & Assign PICs',
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed: () => _openProjectDialog(
                                          existingProject: proj),
                                    ),
                                ],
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