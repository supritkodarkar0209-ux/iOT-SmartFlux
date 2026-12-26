import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../models/energy_models.dart';

class SmartLineChart extends StatelessWidget {
  final List<ReadingPoint> points;
  final Color color;
  final String unit;
  final String emptyMessage;

  const SmartLineChart({
    super.key,
    required this.points,
    required this.color,
    required this.unit,
    this.emptyMessage = 'No chart data available.',
  });

  String _formatAxisValue(double value) {
    final abs = value.abs();
    if (abs >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    if (abs >= 10) return value.toStringAsFixed(0);
    if (abs >= 1) return value.toStringAsFixed(1);
    if (abs >= 0.01) return value.toStringAsFixed(3);
    if (abs == 0) return '0';
    return value.toStringAsFixed(4);
  }

  String _formatTooltipValue(double value) {
    final abs = value.abs();
    if (abs >= 10) return value.toStringAsFixed(1);
    if (abs >= 0.1) return value.toStringAsFixed(3);
    return value.toStringAsFixed(5);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final dividerColor = theme.dividerColor;

    if (points.isEmpty) {
      return SizedBox(
        height: 230,
        child: Center(
          child: Text(
            emptyMessage,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: onSurface.withValues(alpha: 0.6),
              fontSize: 13,
            ),
          ),
        ),
      );
    }

    final values = points.map((e) => e.value).toList();
    final minY = values.reduce((a, b) => a < b ? a : b);
    final maxY = values.reduce((a, b) => a > b ? a : b);
    final yRange = (maxY - minY).abs();
    final double fallbackPad = maxY > 0 ? max(maxY * 0.2, 0.0001) : 1.0;
    final yPad = yRange < 1e-6 ? fallbackPad : yRange * 0.18;
    final adjustedMinY = (minY - yPad).clamp(0.0, double.infinity).toDouble();
    final adjustedMaxY = maxY + yPad;
    final span = adjustedMaxY - adjustedMinY;
    final interval = span > 0 ? span / 4 : 1.0;

    final spots = points.asMap().entries.map((e) {
      return FlSpot(e.key.toDouble(), e.value.value);
    }).toList();

    final isSinglePoint = spots.length == 1;

    return SizedBox(
      height: 240,
      child: Padding(
        padding: const EdgeInsets.only(top: 14, right: 14, bottom: 6, left: 4),
        child: LineChart(
          LineChartData(
            minX: isSinglePoint ? -0.5 : 0,
            maxX: isSinglePoint ? 0.5 : (spots.length - 1).toDouble(),
            minY: adjustedMinY,
            maxY: adjustedMaxY,
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: interval,
              getDrawingHorizontalLine: (value) => FlLine(
                color: dividerColor.withValues(alpha: 0.14),
                strokeWidth: 1,
              ),
            ),
            titlesData: FlTitlesData(
              show: true,
              topTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 48,
                  interval: interval,
                  getTitlesWidget: (value, meta) {
                    if (value == meta.min || value == meta.max) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        _formatAxisValue(value),
                        style: TextStyle(
                          color: onSurface.withValues(alpha: 0.6),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    );
                  },
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 26,
                  interval: _calcBottomInterval(points.length),
                  getTitlesWidget: (value, meta) {
                    if (value != value.roundToDouble()) {
                      return const SizedBox.shrink();
                    }
                    final idx = value.toInt();
                    if (idx < 0 || idx >= points.length) {
                      return const SizedBox.shrink();
                    }
                    final time = points[idx].time;
                    final label = _formatTimeLabel(time, points);
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        label,
                        style: TextStyle(
                          color: onSurface.withValues(alpha: 0.65),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            borderData: FlBorderData(show: false),
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                tooltipBorderRadius: BorderRadius.circular(10),
                getTooltipColor: (_) => theme.cardColor,
                getTooltipItems: (touchedSpots) {
                  return touchedSpots.map((spot) {
                    final idx = spot.x.round().clamp(0, points.length - 1);
                    final pt = points[idx];
                    final timeStr =
                        '${pt.time.day}/${pt.time.month} '
                        '${pt.time.hour.toString().padLeft(2, '0')}:'
                        '${pt.time.minute.toString().padLeft(2, '0')}';
                    return LineTooltipItem(
                      '$timeStr\n${_formatTooltipValue(spot.y)} $unit',
                      TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    );
                  }).toList();
                },
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: !isSinglePoint,
                curveSmoothness: 0.25,
                preventCurveOverShooting: true,
                color: color,
                barWidth: 3,
                isStrokeCapRound: true,
                dotData: FlDotData(
                  show: points.length <= 16,
                  getDotPainter: (spot, percent, barData, index) =>
                      FlDotCirclePainter(
                    radius: 3.5,
                    color: color,
                    strokeWidth: 2,
                    strokeColor: theme.cardColor,
                  ),
                ),
                belowBarData: BarAreaData(
                  show: !isSinglePoint,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      color.withValues(alpha: 0.28),
                      color.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static double _calcBottomInterval(int length) {
    if (length <= 6) return 1;
    if (length <= 12) return 2;
    if (length <= 24) return 4;
    return (length / 5).floorToDouble().clamp(1.0, double.infinity);
  }

  static String _formatTimeLabel(DateTime time, List<ReadingPoint> all) {
    final span = all.length > 1
        ? all.last.time.difference(all.first.time)
        : Duration.zero;
    if (span.inHours >= 36) {
      return '${time.day}/${time.month}';
    }
    return '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
  }
}
