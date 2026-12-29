import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';

/// Interactive Visual ER Diagram optimized for iPad, Android Tablets, and Desktop.
/// Supports smooth pinch-zoom / pan (`InteractiveViewer`), draggable table cards,
/// FK relation connectors with cardinality badges, schema filtering, and 1-tap open table.
class ErDiagramDialog extends StatefulWidget {
  const ErDiagramDialog({
    super.key,
    required this.schemas,
    required this.onLoadDiagram,
    required this.onOpenTable,
  });

  final List<String> schemas;
  final Future<ErDiagramModel> Function({String? schemaFilter}) onLoadDiagram;
  final void Function(String? schema, String tableName) onOpenTable;

  @override
  State<ErDiagramDialog> createState() => _ErDiagramDialogState();
}

class _ErDiagramDialogState extends State<ErDiagramDialog> {
  static const double _cardWidth = 236;
  static const double _headerHeight = 40;
  static const double _rowHeight = 26;
  static const double _canvasWidth = 2600;
  static const double _canvasHeight = 1800;

  final TransformationController _transformCtrl = TransformationController();
  String? _selectedSchema;
  ErDiagramModel _diagram = const ErDiagramModel();
  final Map<String, Offset> _positions = {};
  String? _highlightedTableKey;
  bool _loading = true;
  double _zoom = 1.0;

  @override
  void initState() {
    super.initState();
    _selectedSchema =
        widget.schemas.length == 1 ? widget.schemas.first : null;
    _load();
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final data = await widget.onLoadDiagram(schemaFilter: _selectedSchema);
    if (!mounted) return;
    _layoutNodes(data);
    setState(() {
      _diagram = data;
      _loading = false;
    });
  }

  void _layoutNodes(ErDiagramModel data) {
    _positions.clear();
    final count = data.tables.length;
    if (count == 0) return;

    final cols = math.max(1, math.min(4, math.sqrt(count).ceil()));
    const gapX = 96.0;
    const gapY = 72.0;
    const startX = 72.0;
    const startY = 72.0;

    // Group row heights so tall tables don't collide vertically.
    final rowTops = <int, double>{0: startY};
    for (var i = 0; i < count; i++) {
      final row = i ~/ cols;
      final col = i % cols;
      final table = data.tables[i];
      final y = rowTops[row] ?? startY;
      final x = startX + col * (_cardWidth + gapX);
      _positions[table.qualifiedKey] = Offset(x, y);

      final cardH = _cardHeight(table);
      final nextRowTop = y + cardH + gapY;
      if ((rowTops[row + 1] ?? 0) < nextRowTop) {
        rowTops[row + 1] = nextRowTop;
      }
    }
    _resetZoom();
  }

  double _cardHeight(ErTableNodeModel t) {
    final visibleCols = math.min(t.columns.length, 14);
    final overflowFooter = t.columns.length > 14 ? 22.0 : 0.0;
    return _headerHeight + (visibleCols * _rowHeight) + overflowFooter + 10;
  }

  void _setZoom(double next) {
    final clamped = next.clamp(0.35, 2.2);
    final matrix = _transformCtrl.value.clone();
    final tx = matrix.storage[12];
    final ty = matrix.storage[13];
    _transformCtrl.value =
        Matrix4.diagonal3Values(clamped, clamped, 1)
          ..setTranslationRaw(tx, ty, 0);
    setState(() => _zoom = clamped);
  }

  void _resetZoom() {
    _transformCtrl.value = Matrix4.identity();
    setState(() => _zoom = 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final size = MediaQuery.of(context).size;

    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.all(18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: SizedBox(
        width: math.min(size.width - 36, 1280),
        height: math.min(size.height - 36, 840),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: c.canvas,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.hub_outlined, color: c.accent, size: 21),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Visual ER Diagram',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${_diagram.tables.length} tables · ${_diagram.relations.length} foreign key relations · Drag cards or pinch to zoom',
                            style: TextStyle(fontSize: 11.5, color: c.textMuted),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.schemas.length > 1) ...[
                        SizedBox(
                          width: 170,
                          child: DropdownButtonFormField<String?>(
                            value: _selectedSchema,
                            isDense: true,
                            decoration: const InputDecoration(
                              labelText: 'Schema',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            items: [
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text('All schemas'),
                              ),
                              for (final s in widget.schemas)
                                DropdownMenuItem<String?>(
                                  value: s,
                                  child: Text(s),
                                ),
                            ],
                            onChanged: (v) {
                              setState(() => _selectedSchema = v);
                              _load();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      IconButton(
                        tooltip: 'Zoom out',
                        onPressed: () => _setZoom(_zoom - 0.15),
                        icon: const Icon(Icons.zoom_out_rounded, size: 19),
                      ),
                      Text(
                        '${(_zoom * 100).round()}%',
                        style: TextStyle(
                          fontFamily: DbDeckTheme.monoFontFamily,
                          fontSize: 11.5,
                          color: c.textSecondary,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Zoom in',
                        onPressed: () => _setZoom(_zoom + 0.15),
                        icon: const Icon(Icons.zoom_in_rounded, size: 19),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _layoutNodes(_diagram),
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                        label: const Text('Auto Layout'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(40, 32),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Close ER Diagram',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // Interactive Canvas
            Expanded(
              child:
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _diagram.tables.isEmpty
                      ? Center(
                        child: Text(
                          'No tables found in this schema.',
                          style: TextStyle(color: c.textMuted),
                        ),
                      )
                      : Container(
                        color: c.canvas,
                        child: InteractiveViewer(
                          key: const Key('er_diagram_viewer'),
                          transformationController: _transformCtrl,
                          minScale: 0.3,
                          maxScale: 2.5,
                          constrained: false,
                          boundaryMargin: const EdgeInsets.all(200),
                          onInteractionEnd: (_) {
                            setState(
                              () => _zoom = _transformCtrl.value.getMaxScaleOnAxis(),
                            );
                          },
                          child: SizedBox(
                            width: _canvasWidth,
                            height: _canvasHeight,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                // Subtle dot grid background + relation connectors
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _ErConnectionsPainter(
                                      tables: _diagram.tables,
                                      relations: _diagram.relations,
                                      positions: _positions,
                                      cardWidth: _cardWidth,
                                      headerHeight: _headerHeight,
                                      rowHeight: _rowHeight,
                                      highlightedTableKey: _highlightedTableKey,
                                      accentColor: c.accent,
                                      mutedLineColor: c.borderStrong,
                                      gridDotColor: c.border,
                                      labelBg: c.surface,
                                      labelFg: c.textSecondary,
                                    ),
                                  ),
                                ),
                                // Draggable table cards
                                for (final table in _diagram.tables)
                                  _buildTableCard(c, table),
                              ],
                            ),
                          ),
                        ),
                      ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTableCard(DbDeckColors c, ErTableNodeModel table) {
    final key = table.qualifiedKey;
    final pos = _positions[key] ?? const Offset(60, 60);
    final isHighlighted = _highlightedTableKey == key;
    final fkCols = <String>{
      for (final r in _diagram.relations)
        if (r.fromKey == key || r.fromTable == table.name) ...r.fromColumns,
    };
    final visibleCols = table.columns.take(14).toList();

    return Positioned(
      left: pos.dx,
      top: pos.dy,
      child: GestureDetector(
        onPanUpdate: (details) {
          setState(() {
            final current = _positions[key] ?? pos;
            _positions[key] = Offset(
              (current.dx + details.delta.dx).clamp(16.0, _canvasWidth - _cardWidth - 16),
              (current.dy + details.delta.dy).clamp(16.0, _canvasHeight - 100),
            );
          });
        },
        onTap: () {
          setState(() {
            _highlightedTableKey = _highlightedTableKey == key ? null : key;
          });
        },
        child: Container(
          key: Key('er_table_card_${table.name}'),
          width: _cardWidth,
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: isHighlighted ? c.accent : c.borderStrong,
              width: isHighlighted ? 1.8 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Card Header
              Container(
                height: _headerHeight,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: isHighlighted ? c.accentSoft : c.surfaceSubtle,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10),
                  ),
                  border: Border(bottom: BorderSide(color: c.border)),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.table_chart_outlined,
                      size: 15,
                      color: c.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        table.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open "${table.name}"',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 26,
                        minHeight: 26,
                      ),
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onOpenTable(table.schema, table.name);
                      },
                      icon: Icon(
                        Icons.open_in_new_rounded,
                        size: 14,
                        color: c.accent,
                      ),
                    ),
                  ],
                ),
              ),
              // Columns
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final col in visibleCols)
                      SizedBox(
                        height: _rowHeight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            children: [
                              if (col.isPrimaryKey)
                                Icon(
                                  Icons.key_rounded,
                                  size: 12.5,
                                  color: c.warning,
                                )
                              else if (fkCols.contains(col.name))
                                Icon(
                                  Icons.link_rounded,
                                  size: 12.5,
                                  color: c.accent,
                                )
                              else
                                Icon(
                                  Icons.circle,
                                  size: 5,
                                  color: c.textMuted,
                                ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  col.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight:
                                        col.isPrimaryKey
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                col.dataType,
                                style: TextStyle(
                                  fontFamily: DbDeckTheme.monoFontFamily,
                                  fontSize: 10,
                                  color: c.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (table.columns.length > 14)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        child: Text(
                          '+${table.columns.length - 14} more columns',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontStyle: FontStyle.italic,
                            color: c.textMuted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErConnectionsPainter extends CustomPainter {
  _ErConnectionsPainter({
    required this.tables,
    required this.relations,
    required this.positions,
    required this.cardWidth,
    required this.headerHeight,
    required this.rowHeight,
    required this.highlightedTableKey,
    required this.accentColor,
    required this.mutedLineColor,
    required this.gridDotColor,
    required this.labelBg,
    required this.labelFg,
  });

  final List<ErTableNodeModel> tables;
  final List<ErRelationEdgeModel> relations;
  final Map<String, Offset> positions;
  final double cardWidth;
  final double headerHeight;
  final double rowHeight;
  final String? highlightedTableKey;
  final Color accentColor;
  final Color mutedLineColor;
  final Color gridDotColor;
  final Color labelBg;
  final Color labelFg;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle dot grid
    final dotPaint =
        Paint()
          ..color = gridDotColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.fill;
    const step = 28.0;
    for (double x = step; x < size.width; x += step) {
      for (double y = step; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }

    // Map table lookup by qualified key and plain name fallback
    final byQualified = <String, ErTableNodeModel>{
      for (final t in tables) t.qualifiedKey: t,
    };
    final byName = <String, ErTableNodeModel>{
      for (final t in tables) t.name: t,
    };

    for (final rel in relations) {
      final fromNode = byQualified[rel.fromKey] ?? byName[rel.fromTable];
      final toNode = byQualified[rel.toKey] ?? byName[rel.toTable];
      if (fromNode == null || toNode == null) continue;

      final fromPos = positions[fromNode.qualifiedKey];
      final toPos = positions[toNode.qualifiedKey];
      if (fromPos == null || toPos == null) continue;

      final fromColIdx =
          rel.fromColumns.isNotEmpty
              ? fromNode.columns
                  .indexWhere((c) => c.name == rel.fromColumns.first)
                  .clamp(0, 13)
              : 0;
      final toColIdx =
          rel.toColumns.isNotEmpty
              ? toNode.columns
                  .indexWhere((c) => c.name == rel.toColumns.first)
                  .clamp(0, 13)
              : 0;

      final fromY = fromPos.dy + headerHeight + 4 + (fromColIdx + 0.5) * rowHeight;
      final toY = toPos.dy + headerHeight + 4 + (toColIdx + 0.5) * rowHeight;

      final fromRight = fromPos.dx + cardWidth;
      final toRight = toPos.dx + cardWidth;

      late final Offset start;
      late final Offset end;
      late final double ctrlOffset;

      if (fromPos.dx + cardWidth / 2 <= toPos.dx + cardWidth / 2) {
        start = Offset(fromRight, fromY);
        end = Offset(toPos.dx, toY);
        ctrlOffset = math.max(50.0, (end.dx - start.dx).abs() * 0.45);
      } else {
        start = Offset(fromPos.dx, fromY);
        end = Offset(toRight, toY);
        ctrlOffset = -math.max(50.0, (end.dx - start.dx).abs() * 0.45);
      }

      final active =
          highlightedTableKey == null ||
          highlightedTableKey == fromNode.qualifiedKey ||
          highlightedTableKey == toNode.qualifiedKey;

      final strokeColor =
          active ? accentColor : mutedLineColor.withValues(alpha: 0.45);

      final path =
          Path()
            ..moveTo(start.dx, start.dy)
            ..cubicTo(
              start.dx + ctrlOffset,
              start.dy,
              end.dx - ctrlOffset,
              end.dy,
              end.dx,
              end.dy,
            );

      final linePaint =
          Paint()
            ..color = strokeColor
            ..strokeWidth = active ? 2.0 : 1.2
            ..style = PaintingStyle.stroke;

      canvas.drawPath(path, linePaint);

      // Draw endpoint cardinality dots (N on FK side, 1 on PK side)
      final fillPaint = Paint()..color = strokeColor;
      canvas.drawCircle(start, 4.0, fillPaint);
      canvas.drawCircle(end, 4.5, fillPaint);

      // Draw small centered badge ("N : 1")
      final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
      final tp = TextPainter(
        text: TextSpan(
          text: 'N : 1',
          style: TextStyle(
            fontFamily: DbDeckTheme.uiFontFamily,
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: active ? accentColor : labelFg,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final badgeRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: mid,
          width: tp.width + 10,
          height: tp.height + 5,
        ),
        const Radius.circular(5),
      );
      canvas.drawRRect(badgeRect, Paint()..color = labelBg);
      canvas.drawRRect(
        badgeRect,
        Paint()
          ..color = strokeColor.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      tp.paint(
        canvas,
        Offset(mid.dx - tp.width / 2, mid.dy - tp.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ErConnectionsPainter oldDelegate) => true;
}
