import 'package:flutter/material.dart';

import 'portal_preview.dart';
import 'portal_theme.dart';

class LedgerlyWordmark extends StatelessWidget {
  const LedgerlyWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: PortalColors.brand,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text(
              'L',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'ledgerly',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
        ),
      ],
    );
  }
}

class PortalPanel extends StatelessWidget {
  const PortalPanel({
    super.key,
    required this.title,
    this.action,
    required this.child,
  });

  final String title;
  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PortalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PortalRadii.panel),
        side: const BorderSide(color: PortalColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PortalSpacing.large,
              vertical: PortalSpacing.small,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PortalSpacing.small,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ?action,
              ],
            ),
          ),
          const Divider(),
          child,
        ],
      ),
    );
  }
}

class PortalMetric extends StatelessWidget {
  const PortalMetric({
    super.key,
    required this.label,
    required this.count,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PortalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PortalRadii.panel),
        side: const BorderSide(color: PortalColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(PortalSpacing.large),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 19, color: PortalColors.green),
              const SizedBox(height: PortalSpacing.medium),
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 26,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(color: PortalColors.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});

  final RecordStatus status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (status) {
      RecordStatus.approved ||
      RecordStatus.complete => (PortalColors.greenWash, PortalColors.green),
      RecordStatus.awaitingReview || RecordStatus.awaitingFiles => (
        PortalColors.amberWash,
        PortalColors.amber,
      ),
      RecordStatus.overdue => (PortalColors.redWash, PortalColors.red),
      RecordStatus.upcoming => (PortalColors.neutral, PortalColors.muted),
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          status.label,
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class PortalRow extends StatelessWidget {
  const PortalRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.status,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final RecordStatus? status;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: PortalSpacing.large,
        vertical: 5,
      ),
      leading: Icon(icon, color: PortalColors.green, size: 20),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle),
          if (status case final value?) ...[
            const SizedBox(height: 5),
            StatusPill(value),
          ],
        ],
      ),
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: onTap,
    );
  }
}
