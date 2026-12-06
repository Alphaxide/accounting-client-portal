import 'package:flutter/material.dart';

import 'portal_preview.dart';
import 'portal_theme.dart';
import 'portal_widgets.dart';

class LedgerlyApp extends StatelessWidget {
  const LedgerlyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ledgerly',
      debugShowCheckedModeBanner: false,
      theme: portalTheme(),
      home: const _Workspace(),
    );
  }
}

class _Workspace extends StatefulWidget {
  const _Workspace();

  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  PortalSide _side = PortalSide.client;
  PortalSection _section = PortalSection.overview;
  PreviewBusiness? _selectedBusiness;

  PreviewBusiness? get _business =>
      _side == PortalSide.client ? previewBusinesses.first : _selectedBusiness;

  List<PortalSection> get _tabs => [
    PortalSection.overview,
    _business == null ? PortalSection.businesses : PortalSection.tasks,
    PortalSection.documents,
    PortalSection.requests,
    PortalSection.messages,
  ];

  String get _title {
    if (_side == PortalSide.client) {
      if (_section == PortalSection.documents) return 'My documents';
      if (_section == PortalSection.requests) return 'Document requests';
    }
    if (_section != PortalSection.overview) return _section.title;
    return _business?.name ?? 'Business overview';
  }

  void _navigate(PortalSection section) => setState(() => _section = section);

  void _openBusiness(PreviewBusiness business) {
    setState(() {
      _selectedBusiness = business;
      if (_section == PortalSection.businesses) {
        _section = PortalSection.overview;
      }
    });
  }

  void _showAllBusinesses() {
    setState(() {
      _selectedBusiness = null;
      _section = PortalSection.businesses;
    });
  }

  Future<void> _switchWorkspace() async {
    final selection = await showModalBottomSheet<PortalSide>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: PortalSpacing.large),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                'Switch workspace',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            for (final side in PortalSide.values)
              ListTile(
                leading: Icon(side.icon),
                title: Text(side.workspace),
                subtitle: Text(side.label),
                selected: _side == side,
                trailing: _side == side ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, side),
              ),
          ],
        ),
      ),
    );

    if (!mounted || selection == null || selection == _side) return;
    setState(() {
      _side = selection;
      _section = PortalSection.overview;
      _selectedBusiness = null;
    });
  }

  void _showRecord(PreviewRecord record) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      record.title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close details',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                record.subtitle,
                style: const TextStyle(color: PortalColors.muted),
              ),
              if (record.status case final status?) ...[
                const SizedBox(height: PortalSpacing.medium),
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(status),
                ),
              ],
              const SizedBox(height: PortalSpacing.large),
              Text(record.detail),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final current = tabs.indexOf(_section);
    final hasBusinessScope = _selectedBusiness != null;
    return PopScope(
      canPop: !hasBusinessScope,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && hasBusinessScope) _showAllBusinesses();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: hasBusinessScope
              ? IconButton(
                  tooltip: 'All businesses',
                  onPressed: _showAllBusinesses,
                  icon: const Icon(Icons.arrow_back),
                )
              : null,
          title: const LedgerlyWordmark(),
          actions: const [
            Padding(
              padding: EdgeInsets.only(right: PortalSpacing.page),
              child: Text(
                'Preview',
                style: TextStyle(color: PortalColors.muted, fontSize: 12),
                semanticsLabel: 'Preview with sample data',
              ),
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                key: ValueKey((_side, _section, _business?.name)),
                padding: const EdgeInsets.all(PortalSpacing.page),
                children: [
                  _workspacePicker(),
                  const SizedBox(height: PortalSpacing.section),
                  Text(
                    _title,
                    style: const TextStyle(
                      fontSize: 28,
                      height: 1.15,
                      letterSpacing: -0.6,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_business case final business?) ...[
                    const SizedBox(height: 5),
                    Text(
                      _section == PortalSection.overview
                          ? business.service
                          : business.name,
                      style: const TextStyle(color: PortalColors.muted),
                    ),
                  ],
                  const SizedBox(height: PortalSpacing.large),
                  ..._sectionContent(),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: PortalColors.border)),
          ),
          child: NavigationBar(
            selectedIndex: current < 0 ? 1 : current,
            onDestinationSelected: (index) {
              if (tabs[index] == PortalSection.businesses) {
                _showAllBusinesses();
              } else {
                _navigate(tabs[index]);
              }
            },
            destinations: [
              for (final tab in tabs)
                NavigationDestination(icon: Icon(tab.icon), label: tab.tab),
            ],
          ),
        ),
      ),
    );
  }

  Widget _workspacePicker() {
    final isClient = _side == PortalSide.client;
    return Material(
      color: PortalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PortalRadii.panel),
        side: const BorderSide(color: PortalColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: _switchWorkspace,
        leading: DecoratedBox(
          decoration: BoxDecoration(
            color: isClient ? PortalColors.blueWash : PortalColors.greenWash,
            borderRadius: BorderRadius.circular(PortalRadii.control),
          ),
          child: Padding(
            padding: const EdgeInsets.all(PortalSpacing.small),
            child: Icon(
              _side.icon,
              size: 20,
              color: isClient ? PortalColors.blue : PortalColors.green,
            ),
          ),
        ),
        title: Text(
          _side.workspace,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(_side.label),
        trailing: const Tooltip(
          message: 'Switch workspace',
          child: Icon(Icons.unfold_more, size: 20),
        ),
      ),
    );
  }

  List<Widget> _sectionContent() {
    final business = _business;
    if (_section == PortalSection.overview) {
      return business == null ? _firmOverview() : _businessOverview(business);
    }
    if (_section == PortalSection.businesses || business == null) {
      return [_businessList()];
    }

    final records = business.records(_section);
    return [
      _recordList('All ${_section.tab.toLowerCase()}', _section, records),
    ];
  }

  List<Widget> _firmOverview() {
    final requests = previewBusinesses.expand((business) => business.requests);
    final tasks = previewBusinesses.expand((business) => business.tasks);

    return [
      _metrics([
        _metric(
          'Businesses',
          previewBusinesses.length,
          PortalSection.businesses,
        ),
        _metric(
          'Open requests',
          _openRequestCount(requests),
          PortalSection.requests,
        ),
        _metric('Pending tasks', tasks.length, PortalSection.tasks),
        _metric(
          'Overdue tasks',
          _count(tasks, RecordStatus.overdue),
          PortalSection.tasks,
        ),
      ]),
      const SizedBox(height: PortalSpacing.section),
      _businessList(),
    ];
  }

  List<Widget> _businessOverview(PreviewBusiness business) {
    final approved = _count(business.documents, RecordStatus.approved);
    final total = business.documents.length;
    return [
      _metrics([
        _metric(
          _side == PortalSide.client ? 'Submitted documents' : 'Documents',
          total,
          PortalSection.documents,
        ),
        _metric(
          'Awaiting review',
          _count(business.documents, RecordStatus.awaitingReview),
          PortalSection.documents,
        ),
        _metric(
          'Open requests',
          _openRequestCount(business.requests),
          PortalSection.requests,
        ),
        _metric(
          'Overdue work',
          _count(business.tasks, RecordStatus.overdue),
          PortalSection.tasks,
        ),
      ]),
      const SizedBox(height: PortalSpacing.section),
      PortalPanel(
        title: _side == PortalSide.client
            ? 'Your documents at a glance'
            : 'Documents at a glance',
        action: TextButton(
          onPressed: () => _navigate(PortalSection.documents),
          child: const Text('View documents'),
        ),
        child: Padding(
          padding: const EdgeInsets.all(PortalSpacing.large),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$approved of $total documents approved'),
              const SizedBox(height: PortalSpacing.medium),
              LinearProgressIndicator(
                value: total == 0 ? 0 : approved / total,
                minHeight: 7,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: PortalColors.greenWash,
                color: PortalColors.brand,
                semanticsLabel: 'Document approval progress',
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: PortalSpacing.section),
      _recordList(
        'Document activity',
        PortalSection.documents,
        business.documents.take(2),
      ),
      const SizedBox(height: PortalSpacing.section),
      _recordList(
        'Upcoming deadlines',
        PortalSection.tasks,
        business.tasks
            .where((task) => task.status == RecordStatus.upcoming)
            .take(2),
        action: TextButton(
          onPressed: () => _navigate(PortalSection.tasks),
          child: const Text('View tasks'),
        ),
      ),
    ];
  }

  int _count(Iterable<PreviewRecord> records, RecordStatus status) =>
      records.where((record) => record.status == status).length;

  int _openRequestCount(Iterable<PreviewRecord> requests) => requests
      .where((request) => request.status != RecordStatus.complete)
      .length;

  Widget _metric(String label, int count, PortalSection section) {
    return PortalMetric(
      label: label,
      count: count,
      icon: section.icon,
      onTap: () => _navigate(section),
    );
  }

  Widget _metrics(List<Widget> metrics) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns = availableWidth >= 640 && textScale <= 1.25
            ? 4
            : availableWidth >= 300 && textScale <= 1.6
            ? 2
            : 1;
        const gap = PortalSpacing.medium;
        final width = (availableWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final metric in metrics) SizedBox(width: width, child: metric),
          ],
        );
      },
    );
  }

  Widget _businessList() {
    return PortalPanel(
      title: 'Choose a business',
      child: Column(
        children: [
          for (final (index, business) in previewBusinesses.indexed) ...[
            if (index > 0) const Divider(),
            PortalRow(
              title: business.name,
              subtitle: business.service,
              icon: PortalSection.businesses.icon,
              onTap: () => _openBusiness(business),
            ),
          ],
        ],
      ),
    );
  }

  Widget _recordList(
    String title,
    PortalSection section,
    Iterable<PreviewRecord> records, {
    Widget? action,
  }) {
    return PortalPanel(
      title: title,
      action: action,
      child: records.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(PortalSpacing.large),
              child: Text(
                'No records to show.',
                style: TextStyle(color: PortalColors.muted),
              ),
            )
          : Column(
              children: [
                for (final (index, record) in records.indexed) ...[
                  if (index > 0) const Divider(),
                  PortalRow(
                    title: record.title,
                    subtitle: record.subtitle,
                    icon: section.icon,
                    status: record.status,
                    onTap: () => _showRecord(record),
                  ),
                ],
              ],
            ),
    );
  }
}
