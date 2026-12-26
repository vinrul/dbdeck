import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../models/workspace_models.dart';

/// Pure-Flutter GPU-rendered Quick Chart view (Bar, Line, Pie) directly from any
/// tabular query result or table page — zero WebView, crisp on iPad & Android Tablets.
class QuickChartView extends StatefulWidget {
  const QuickChartView({super.key, required this.result});

  final QueryResultModel result;

  @override
  State<QuickChartView> createState() => _QuickChartViewState();
}

class _QuickChartViewState extends State<QuickChartView> {
  String _chartType = 'bar'; // bar | line | pie
  String? _labelCol;
  String? _valueCol;
  int _maxPoints = 20;

  static const _palette = [
    Color(0xFF2563EB),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFF8B5CF6),
    Color(0xFFEF4444),
    Color(0xFF06B6D4),
    Color(0xFFEC4899),
    Color(0xFF84CC16),
  ];

  @override
  void initState() {
    super.initState();
    _syncDefaultColumns();
  }

  @override
  void didUpdateWidget(covariant QuickChartView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.result.columns != widget.result.columns) {
      _syncDefaultColumns();
    }
  }

  bool _isNumericColumn(int colIdx) {
    final cols = widget.result.columns;
    if (colIdx < 0 || colIdx >= cols.length) return false;
    final dt = cols[colIdx].dataType.toLowerCase();
    if (dt.contains('int') ||
        dt.contains('num') ||
        dt.contains('dec') ||
        dt.contains('float') ||
        dt.contains('double') ||
        dt.contains('real') ||
        dt.contains('money')) {
      return true;
    }
    for (final row in widget.result.rows.take(10)) {
      if (colIdx < row.length && !row[colIdx].isNull) {
        if (double.tryParse(row[colIdx].displayText) != null) return true;
      }
    }
    return false;
  }

  void _syncDefaultColumns() {
    final cols = widget.result.columns;
    if (cols.isEmpty) {
      _labelCol = null;
      _valueCol = null;
      return;
    }
    final colNames = cols.map((c) => c.name).toSet();
    if (_valueCol == null || !colNames.contains(_valueCol)) {
      String? pickedVal;
      for (var i = 0; i < cols.length; i++) {
        if (_isNumericColumn(i)) {
          pickedVal = cols[i].name;
          break;
        }
      }
      _valueCol = pickedVal ?? cols.last.name;
    }
    if (_labelCol == null || !colNames.contains(_labelCol)) {
      String? pickedLabel;
      for (var i = 0; i < cols.length; i++) {
        if (cols[i].name != _valueCol) {
          pickedLabel = cols[i].name;
          break;
        }
      }
      _labelCol = pickedLabel ?? cols.first.name;
    }
  }

  List<({String label, double value})> _extractPoints() {
    final cols = widget.result.columns;
    final xIdx = cols.indexWhere((c) => c.name == _labelCol);
    final yIdx = cols.indexWhere((c) => c.name == _valueCol);
    if (xIdx < 0 || yIdx < 0) return const [];

    final out = <({String label, double value})>[];
    for (final row in widget.result.rows.take(_maxPoints)) {
      if (xIdx >= row.length || yIdx >= row.length) continue;
      final label = row[xIdx].isNull ? 'NULL' : row[xIdx].displayText;
      final parsed =
          row[yIdx].isNull ? null : double.tryParse(row[yIdx].displayText);
      if (parsed != null && parsed.isFinite) {
        out.add((label: label, value: parsed));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final cols = widget.result.columns;
    final points = _extractPoints();

    if (cols.isEmpty || widget.result.rows.isEmpty) {
      return Center(
        child: Text(
          'Run a query with numeric data to visualize charts.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Chart Controls Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: c.canvas,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'bar',
                    icon: Icon(Icons.bar_chart_rounded, size: 15),
                    label: Text('Bar'),
                  ),
                  ButtonSegment(
                    value: 'line',
                    icon: Icon(Icons.show_chart_rounded, size: 15),
                    label: Text('Line'),
                  ),
                  ButtonSegment(
                    value: 'pie',
                    icon: Icon(Icons.pie_chart_outline_rounded, size: 15),
                    label: Text('Pie'),
                  ),
                ],
                selected: {_chartType},
                onSelectionChanged: (s) => setState(() => _chartType = s.first),
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: const Key('chart_label_col_dropdown'),
                  value: _labelCol,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Label (X)',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  items:
                      cols
                          .map(
                            (col) => DropdownMenuItem(
                              value: col.name,
                              child: Text(
                                col.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                  onChanged: (v) => setState(() => _labelCol = v),
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: const Key('chart_value_col_dropdown'),
                  value: _valueCol,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Value (Y)',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  items:
                      cols
                          .map(
                            (col) => DropdownMenuItem(
                              value: col.name,
                              child: Text(
                                col.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                  onChanged: (v) => setState(() => _valueCol = v),
                ),
              ),
              for (final lim in const [10, 20, 50])
                ChoiceChip(
                  label: Text('Top $lim'),
                  selected: _maxPoints == lim,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _maxPoints = lim),
                ),
            ],
          ),
        ),
        // Chart Canvas
        Expanded(
          child:
              points.isEmpty
                  ? Center(
                    child: Text(
                      'Column "$_valueCol" has no numeric values to plot. Choose a numeric Value (Y) column.',
                      style: TextStyle(color: c.textMuted),
                    ),
                  )
                  : Padding(
                    padding: const EdgeInsets.all(20),
                    child:
                        _chartType == 'pie'
                            ? _buildPieLayout(c, points)
                            : Container(
                              key: Key('quick_chart_canvas_$_chartType'),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: c.border),
                              ),
                              child: CustomPaint(
                                painter:
                                    _chartType == 'line'
                                        ? _LineChartPainter(
                                          points: points,
                                          accentColor: c.accent,
                                          gridColor: c.border,
                                          labelColor: c.textSecondary,
                                        )
                                        : _BarChartPainter(
                                          points: points,
                                          palette: _palette,
                                          gridColor: c.border,
                                          labelColor: c.textSecondary,
                                        ),
                                size: Size.infinite,
                              ),
                            ),
                  ),
        ),
      ],
    );
  }

  Widget _buildPieLayout(
    DbDeckColors c,
    List<({String label, double value})> points,
  ) {
    final positive = points.where((p) => p.value > 0).toList();
    if (positive.isEmpty) {
      return Center(
        child: Text(
          'Pie chart requires positive values.',
          style: TextStyle(color: c.textMuted),
        ),
      );
    }
    final total = positive.fold<double>(0, (sum, p) => sum + p.value);

    return Container(
      key: const Key('quick_chart_canvas_pie'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: CustomPaint(
              painter: _PieChartPainter(
                points: positive,
                palette: _palette,
                holeColor: c.surfaceSubtle,
              ),
              size: Size.infinite,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 2,
            child: ListView.separated(
              itemCount: positive.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (ctx, idx) {
                final p = positive[idx];
                final pct = total > 0 ? (p.value / total) * 100 : 0.0;
                return Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _palette[idx % _palette.length],
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(
                      '${_fmtNum(p.value)} (${pct.toStringAsFixed(1)}%)',
                      style: TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 11,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _fmtNum(double v) {
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toStringAsFixed(2);
}

class _BarChartPainter extends CustomPainter {
  _BarChartPainter({
    required this.points,
    required this.palette,
    required this.gridColor,
    required this.labelColor,
  });

  final List<({String label, double value})> points;
  final List<Color> palette;
  final Color gridColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 56.0;
    const rightPad = 16.0;
    const topPad = 24.0;
    const bottomPad = 42.0;

    final chartW = math.max(10.0, size.width - leftPad - rightPad);
    final chartH = math.max(10.0, size.height - topPad - bottomPad);

    final maxVal = points.map((p) => p.value.abs()).reduce(math.max);
    final safeMax = maxVal <= 0 ? 1.0 : maxVal;

    // Horizontal grid lines + Y-axis labels
    final gridPaint =
        Paint()
          ..color = gridColor
          ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = topPad + chartH - (chartH * i / 4);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + chartW, y),
        gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: _fmtNum(safeMax * i / 4),
          style: TextStyle(fontSize: 10.5, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 8, y - tp.height / 2));
    }

    final slotW = chartW / points.length;
    final barW = math.min(48.0, slotW * 0.62);

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final h = (p.value.abs() / safeMax) * chartH;
      final cx = leftPad + slotW * i + slotW / 2;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barW / 2, topPad + chartH - h, barW, h),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );
      canvas.drawRRect(rect, Paint()..color = palette[i % palette.length]);

      // Value label above bar
      if (points.length <= 20) {
        final vtp = TextPainter(
          text: TextSpan(
            text: _fmtNum(p.value),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: labelColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        vtp.paint(
          canvas,
          Offset(cx - vtp.width / 2, topPad + chartH - h - vtp.height - 3),
        );
      }

      // X-axis label
      final shortLabel =
          p.label.length > 10 ? '${p.label.substring(0, 9)}…' : p.label;
      final xtp = TextPainter(
        text: TextSpan(
          text: shortLabel,
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: slotW - 4);
      xtp.paint(canvas, Offset(cx - xtp.width / 2, topPad + chartH + 8));
    }
  }

  @override
  bool shouldRepaint(covariant _BarChartPainter oldDelegate) => true;
}

class _LineChartPainter extends CustomPainter {
  _LineChartPainter({
    required this.points,
    required this.accentColor,
    required this.gridColor,
    required this.labelColor,
  });

  final List<({String label, double value})> points;
  final Color accentColor;
  final Color gridColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 56.0;
    const rightPad = 20.0;
    const topPad = 24.0;
    const bottomPad = 42.0;

    final chartW = math.max(10.0, size.width - leftPad - rightPad);
    final chartH = math.max(10.0, size.height - topPad - bottomPad);

    final minVal = math.min(0.0, points.map((p) => p.value).reduce(math.min));
    final maxVal = math.max(1.0, points.map((p) => p.value).reduce(math.max));
    final span = (maxVal - minVal) == 0 ? 1.0 : (maxVal - minVal);

    final gridPaint =
        Paint()
          ..color = gridColor
          ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = topPad + chartH - (chartH * i / 4);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + chartW, y),
        gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: _fmtNum(minVal + span * i / 4),
          style: TextStyle(fontSize: 10.5, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 8, y - tp.height / 2));
    }

    final coords = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      final x =
          points.length == 1
              ? leftPad + chartW / 2
              : leftPad + (chartW * i / (points.length - 1));
      final y = topPad + chartH - ((points[i].value - minVal) / span) * chartH;
      coords.add(Offset(x, y));
    }

    // Soft area fill under line
    if (coords.length >= 2) {
      final area =
          Path()
            ..moveTo(coords.first.dx, topPad + chartH)
            ..lineTo(coords.first.dx, coords.first.dy);
      for (var i = 1; i < coords.length; i++) {
        area.lineTo(coords[i].dx, coords[i].dy);
      }
      area
        ..lineTo(coords.last.dx, topPad + chartH)
        ..close();
      canvas.drawPath(
        area,
        Paint()..color = accentColor.withValues(alpha: 0.14),
      );
    }

    final line = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 1; i < coords.length; i++) {
      line.lineTo(coords[i].dx, coords[i].dy);
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = accentColor
        ..strokeWidth = 2.4
        ..style = PaintingStyle.stroke,
    );

    for (var i = 0; i < coords.length; i++) {
      canvas.drawCircle(coords[i], 4, Paint()..color = accentColor);
      if (points.length <= 15 || i % 2 == 0) {
        final shortLabel =
            points[i].label.length > 9
                ? '${points[i].label.substring(0, 8)}…'
                : points[i].label;
        final xtp = TextPainter(
          text: TextSpan(
            text: shortLabel,
            style: TextStyle(fontSize: 10, color: labelColor),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        xtp.paint(
          canvas,
          Offset(coords[i].dx - xtp.width / 2, topPad + chartH + 8),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter oldDelegate) => true;
}

class _PieChartPainter extends CustomPainter {
  _PieChartPainter({
    required this.points,
    required this.palette,
    required this.holeColor,
  });

  final List<({String label, double value})> points;
  final List<Color> palette;
  final Color holeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final total = points.fold<double>(0, (s, p) => s + p.value);
    if (total <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * 0.42;
    final rect = Rect.fromCircle(center: center, radius: radius);

    var startAngle = -math.pi / 2;
    for (var i = 0; i < points.length; i++) {
      final sweep = (points[i].value / total) * (2 * math.pi);
      canvas.drawArc(
        rect,
        startAngle,
        sweep,
        true,
        Paint()..color = palette[i % palette.length],
      );
      startAngle += sweep;
    }

    // Modern Donut hole
    canvas.drawCircle(center, radius * 0.52, Paint()..color = holeColor);
  }

  @override
  bool shouldRepaint(covariant _PieChartPainter oldDelegate) => true;
}
