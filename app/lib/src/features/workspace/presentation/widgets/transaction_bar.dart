import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';

class TransactionBar extends StatefulWidget {
  const TransactionBar({
    super.key,
    required this.session,
    required this.onBegin,
    required this.onCommit,
    required this.onRollback,
    required this.onCreateSavepoint,
    required this.onRollbackToSavepoint,
  });

  final ActiveSessionModel session;
  final ValueChanged<DbIsolationLevel> onBegin;
  final VoidCallback onCommit;
  final VoidCallback onRollback;
  final ValueChanged<String> onCreateSavepoint;
  final ValueChanged<String> onRollbackToSavepoint;

  @override
  State<TransactionBar> createState() => _TransactionBarState();
}

class _TransactionBarState extends State<TransactionBar> {
  DbIsolationLevel _selectedIsolation = DbIsolationLevel.defaultLevel;
  int _savepointCounter = 1;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final tx = widget.session.transaction;

    if (!widget.session.supportsTransactions) {
      return const SizedBox.shrink();
    }

    final isCompactPhone = MediaQuery.sizeOf(context).width < 600;

    if (!tx.active) {
      final isManualStagedDefault =
          widget.session.accessMode == DbAccessMode.readWrite;
      final isReadOnly = widget.session.accessMode == DbAccessMode.read;
      final badgeColor =
          isManualStagedDefault
              ? c.accent
              : (isReadOnly ? c.success : c.success);
      final badgeLabel =
          isManualStagedDefault
              ? 'Manual Commit (Read-Write)'
              : (isReadOnly ? 'Read-Only Session' : 'Auto-Commit (SQL)');

      final items = <Widget>[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              badgeLabel,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
        if (!isReadOnly) ...[
          Container(height: 16, width: 1, color: c.border),
          DropdownButtonHideUnderline(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: DropdownButton<DbIsolationLevel>(
                value: _selectedIsolation,
                isDense: true,
                style: TextStyle(
                  fontFamily: DbDeckTheme.uiFontFamily,
                  fontSize: 12.5,
                  color: c.textPrimary,
                ),
                dropdownColor: c.surfaceElevated,
                items:
                    DbIsolationLevel.values
                        .map(
                          (lvl) => DropdownMenuItem(
                            value: lvl,
                            child: Text('Isolation: ${lvl.label}'),
                          ),
                        )
                        .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _selectedIsolation = v);
                },
              ),
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => widget.onBegin(_selectedIsolation),
            icon: const Icon(Icons.lock_clock_outlined, size: 16),
            label: const Text('Begin Transaction'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(44, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
        ],
      ];

      return Container(
        padding: EdgeInsets.symmetric(
          horizontal: isCompactPhone ? 10 : 14,
          vertical: isCompactPhone ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child:
            isCompactPhone
                ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        items[i],
                      ],
                    ],
                  ),
                )
                : Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: items,
                ),
      );
    }

    final activeItems = <Widget>[
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: c.warning.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded, size: 15, color: c.warning),
            const SizedBox(width: 4),
            Text(
              'TRANSACTION ACTIVE',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: c.warning,
              ),
            ),
          ],
        ),
      ),
      Text(
        '${tx.statementCount} stmt(s) pinned',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: c.textSecondary,
        ),
      ),
      if (widget.session.supportsSavepoints) ...[
        for (final sp in tx.savepoints)
          ActionChip(
            avatar: Icon(Icons.undo_rounded, size: 14, color: c.warning),
            label: Text(sp, style: const TextStyle(fontSize: 12)),
            tooltip: 'Rollback to savepoint $sp',
            visualDensity: VisualDensity.compact,
            side: BorderSide(color: c.warning.withValues(alpha: 0.4)),
            backgroundColor: c.surface,
            onPressed: () => widget.onRollbackToSavepoint(sp),
          ),
        OutlinedButton.icon(
          onPressed: () {
            final name = 'sp_${_savepointCounter++}';
            widget.onCreateSavepoint(name);
          },
          icon: const Icon(Icons.bookmark_add_outlined, size: 15),
          label: const Text('Savepoint'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(44, 34),
            backgroundColor: c.surface,
          ),
        ),
      ],
      FilledButton.icon(
        onPressed: widget.onCommit,
        icon: const Icon(Icons.check_rounded, size: 16),
        label: const Text('Commit'),
        style: FilledButton.styleFrom(
          backgroundColor: c.success,
          foregroundColor: Colors.white,
          minimumSize: const Size(44, 34),
        ),
      ),
      OutlinedButton.icon(
        onPressed: widget.onRollback,
        icon: Icon(Icons.replay_rounded, size: 16, color: c.danger),
        label: Text('Rollback', style: TextStyle(color: c.danger)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: c.danger.withValues(alpha: 0.5)),
          backgroundColor: c.surface,
          minimumSize: const Size(44, 34),
        ),
      ),
    ];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompactPhone ? 10 : 14,
        vertical: isCompactPhone ? 6 : 9,
      ),
      decoration: BoxDecoration(
        color: c.warningSoft,
        border: Border(
          bottom: BorderSide(color: c.warning.withValues(alpha: 0.35)),
        ),
      ),
      child:
          isCompactPhone
              ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < activeItems.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      activeItems[i],
                    ],
                  ],
                ),
              )
              : Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: activeItems,
              ),
    );
  }
}
