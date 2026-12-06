import 'package:flutter/material.dart';

enum PortalSide {
  client('Client portal', 'Acacia Studio', Icons.person_outline),
  firm('Business side', 'Summit Accounting', Icons.business_outlined);

  const PortalSide(this.label, this.workspace, this.icon);

  final String label;
  final String workspace;
  final IconData icon;
}

enum PortalSection {
  overview('Overview', Icons.grid_view_outlined),
  businesses('Businesses', Icons.business_outlined),
  documents('Documents', Icons.description_outlined),
  requests('Requests', Icons.assignment_outlined),
  tasks('Tasks & deadlines', Icons.event_available_outlined, tab: 'Tasks'),
  messages('Messages', Icons.chat_bubble_outline);

  const PortalSection(this.title, this.icon, {String? tab})
    : tab = tab ?? title;

  final String title;
  final IconData icon;
  final String tab;
}

enum RecordStatus {
  approved('Approved'),
  awaitingReview('Awaiting review'),
  awaitingFiles('Awaiting files'),
  complete('Complete'),
  upcoming('Upcoming'),
  overdue('Overdue');

  const RecordStatus(this.label);

  final String label;
}

class PreviewRecord {
  const PreviewRecord(this.title, this.subtitle, this.detail, {this.status});

  final String title;
  final String subtitle;
  final String detail;
  final RecordStatus? status;
}

class PreviewBusiness {
  const PreviewBusiness({
    required this.name,
    required this.service,
    required this.documents,
    required this.requests,
    required this.tasks,
    required this.messages,
  });

  final String name;
  final String service;
  final List<PreviewRecord> documents;
  final List<PreviewRecord> requests;
  final List<PreviewRecord> tasks;
  final List<PreviewRecord> messages;

  List<PreviewRecord> records(PortalSection section) => switch (section) {
    PortalSection.documents => documents,
    PortalSection.requests => requests,
    PortalSection.tasks => tasks,
    PortalSection.messages => messages,
    PortalSection.overview || PortalSection.businesses => const [],
  };
}

const previewBusinesses = [
  PreviewBusiness(
    name: 'Acacia Studio',
    service: 'Bookkeeping and payroll',
    documents: [
      PreviewRecord(
        'November bank statement',
        'Bank statements · 3 Dec 2026',
        'The accounting team is reviewing the statement for the November close.',
        status: RecordStatus.awaitingReview,
      ),
      PreviewRecord(
        'October expense receipts',
        'Supporting evidence · 12 Nov 2026',
        'The accounting team approved the receipts for the October close.',
        status: RecordStatus.approved,
      ),
    ],
    requests: [
      PreviewRecord(
        'November payroll summary',
        'Due 9 Dec 2026',
        'Please provide the payroll summary for November, including any salary adjustments.',
        status: RecordStatus.awaitingFiles,
      ),
      PreviewRecord(
        'October expense receipts',
        'Completed 13 Nov 2026',
        'The accounting team received the receipts and closed this request.',
        status: RecordStatus.complete,
      ),
    ],
    tasks: [
      PreviewRecord(
        'Confirm November payroll figures',
        'Due 9 Dec 2026',
        'Confirm the totals in the November payroll summary before payroll review.',
        status: RecordStatus.upcoming,
      ),
    ],
    messages: [
      PreviewRecord(
        'November close',
        'Summit Accounting · 3 Dec 2026',
        'We received the November bank statement. We will let you know if we need supporting documents.',
      ),
    ],
  ),
  PreviewBusiness(
    name: 'Northline Supplies',
    service: 'Bookkeeping and VAT',
    documents: [
      PreviewRecord(
        'November sales invoices',
        'Sales invoices · 2 Dec 2026',
        'The accounting team received the sales invoices for the November reporting period.',
        status: RecordStatus.awaitingReview,
      ),
    ],
    requests: [
      PreviewRecord(
        'November purchase invoices',
        'Due 10 Dec 2026',
        'Please provide the November purchase invoices so the accounting team can check the VAT figures.',
        status: RecordStatus.awaitingFiles,
      ),
    ],
    tasks: [
      PreviewRecord(
        'Reconcile November sales',
        'Due 4 Dec 2026',
        'Check that the November sales total matches the invoices received.',
        status: RecordStatus.overdue,
      ),
    ],
    messages: [
      PreviewRecord(
        'November VAT records',
        'Summit Accounting · 2 Dec 2026',
        'The sales invoices are in review. The purchase invoices are still outstanding.',
      ),
    ],
  ),
];
