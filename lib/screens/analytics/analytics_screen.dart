import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/enums/app_enums.dart';
import '../../models/energy_models.dart';
import '../../providers/app_provider.dart';
import '../../widgets/charts/line_chart.dart';
import '../../widgets/common/app_header.dart';

enum VisualizationType { line, bar, donut }

extension VisualizationTypeLabel on VisualizationType {
  String get label => switch (this) {
        VisualizationType.line => 'Line',
        VisualizationType.bar => 'Bar',
        VisualizationType.donut => 'Donut',
      };
}

class AnalyticsScreen extends StatefulWidget {
  final AppProvider provider;

  const AnalyticsScreen({
    super.key,
    required this.provider,
  });

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  static const List<TimeRange> _allowedRanges = [
    TimeRange.today,
    TimeRange.days7,
    TimeRange.days30,
  ];

  TimeRange _selectedRange = TimeRange.today;
  VisualizationType _visualization = VisualizationType.line;
  String _lineMetric = 'power';
  String? _selectedRoomId;

  AnalyticsSummary? _summary;
  bool _loading = true;
  bool _fetching = false;
  String? _error;
  DateTime? _lastSeenUpdate;

  @override
  void initState() {
    super.initState();
    _lastSeenUpdate = widget.provider.lastUpdated;
    widget.provider.addListener(_onProviderChanged);
    _loadAnalytics();
  }

  @override
  void dispose() {
    widget.provider.removeListener(_onProviderChanged);
    super.dispose();
  }

  void _onProviderChanged() {
    final rooms = widget.provider.rooms;
    if (_selectedRoomId != null &&
        rooms.isNotEmpty &&
        !rooms.any((r) => r.id == _selectedRoomId)) {
      _selectedRoomId = null;
    }

    final updated = widget.provider.lastUpdated;
    if (updated != null && updated != _lastSeenUpdate) {
      _lastSeenUpdate = updated;
      _loadAnalytics(silent: true);
    }
  }

  Future<void> _loadAnalytics({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;

    if (!silent && mounted) {
      setState(() {
        _loading = _summary == null;
        _error = null;
      });
    }

    final requestedRange = _selectedRange;
    final requestedRoom = _selectedRoomId;

    try {
      final result = await widget.provider.repository.analytics(
        range: requestedRange,
        roomId: requestedRoom,
      );
      if (!mounted) return;
      if (requestedRange == _selectedRange &&
          requestedRoom == _selectedRoomId) {
        setState(() {
          _summary = result;
          _loading = false;
          _error = null;
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (requestedRange == _selectedRange &&
          requestedRoom == _selectedRoomId) {
        setState(() {
          _loading = false;
          _error = 'Unable to load analytics from the backend.';
        });
      }
    } finally {
      _fetching = false;
    }
  }

  void _selectRange(TimeRange range) {
    if (_selectedRange == range) return;
    setState(() => _selectedRange = range);
    _loadAnalytics();
  }

  void _selectRoom(String? roomId) {
    if (_selectedRoomId == roomId) return;
    setState(() => _selectedRoomId = roomId);
    _loadAnalytics();
  }

  @override
  Widget build(BuildContext context) {
    final rooms = widget.provider.rooms;
    final loads = widget.provider.loads;
    final safeRoomId = (_selectedRoomId != null &&
            rooms.any((r) => r.id == _selectedRoomId))
        ? _selectedRoomId
        : null;

    return RefreshIndicator(
      onRefresh: () async {
        await widget.provider.refresh();
        await _loadAnalytics();
      },
      child: ListView(
        padding: const EdgeInsets.only(bottom: 30),
        children: [
          const AppHeader(
            title: 'Analytics',
            subtitle: 'Calculated from real recorded monitoring data',
          ),
          _TimeRangeFilter(
            ranges: _allowedRanges,
            selected: _selectedRange,
            onSelected: _selectRange,
          ),
          _VisualizationSelector(
            type: _visualization,
            onSelected: (t) => setState(() => _visualization = t),
          ),
          if (_visualization == VisualizationType.line)
            _MetricSelector(
              selected: _lineMetric,
              onSelected: (m) => setState(() => _lineMetric = m),
            ),
          _RoomFilter(
            rooms: rooms,
            selectedId: safeRoomId,
            onSelected: _selectRoom,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
            child: _buildChart(rooms, loads, safeRoomId),
          ),
          const SizedBox(height: 12),
          _IndicatorsSection(
            summary: _summary,
            loading: _loading,
          ),
        ],
      ),
    );
  }

  Widget _buildChart(
    List<RoomModel> rooms,
    List<LoadModel> loads,
    String? selectedRoomId,
  ) {
    final theme = Theme.of(context);
    if (_loading && _summary == null) {
      return Container(
        height: 260,
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: theme.dividerColor.withValues(alpha: .35),
          ),
        ),
        child: const Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    if (_error != null && _summary == null) {
      return _EmptyChartCard(
        icon: Icons.cloud_off_outlined,
        message: _error!,
        actionLabel: 'Retry',
        onAction: _loadAnalytics,
      );
    }

    final summary = _summary;
    if (summary == null || !summary.hasData) {
      return const _EmptyChartCard(
        icon: Icons.show_chart_rounded,
        message: 'No historical readings recorded for this period yet.\n'
            'Charts will update automatically as real readings arrive.',
      );
    }

    return switch (_visualization) {
      VisualizationType.line => _LineChartCard(
          points: _lineMetric == 'energy'
              ? summary.energySeries
              : summary.powerSeries,
          unit: _lineMetric == 'energy' ? 'kWh' : 'W',
          title: _lineMetric == 'energy'
              ? 'Recorded Energy (kWh per interval)'
              : 'Recorded Power Demand (W)',
        ),
      VisualizationType.bar => _RoomLoadBarChart(
          summary: summary,
          rooms: rooms,
          loads: loads,
          selectedRoomId: selectedRoomId,
        ),
      VisualizationType.donut => _RoomLoadDonutChart(
          summary: summary,
          rooms: rooms,
          loads: loads,
          selectedRoomId: selectedRoomId,
        ),
    };
  }
}

class _EmptyChartCard extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyChartCard({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      height: 240,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: .35),
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: onSurface.withValues(alpha: .40)),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: onSurface.withValues(alpha: 0.65),
                fontSize: 13,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 10),
              TextButton(
                onPressed: onAction,
                child: Text(
                  actionLabel!,
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimeRangeFilter extends StatelessWidget {
  final List<TimeRange> ranges;
  final TimeRange selected;
  final ValueChanged<TimeRange> onSelected;

  const _TimeRangeFilter({
    required this.ranges,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: ranges.map((r) {
          final isSelected = selected == r;
          return ChoiceChip(
            label: Text(_label(r)),
            selected: isSelected,
            onSelected: (_) => onSelected(r),
            selectedColor: AppColors.primary.withValues(alpha: .16),
            backgroundColor: theme.cardColor,
            side: BorderSide(
              color: isSelected
                  ? AppColors.primary
                  : theme.dividerColor.withValues(alpha: .35),
            ),
            labelStyle: TextStyle(
              color: isSelected ? AppColors.primary : onSurface,
              fontWeight: FontWeight.w700,
            ),
          );
        }).toList(),
      ),
    );
  }

  String _label(TimeRange r) => switch (r) {
        TimeRange.today => 'Today',
        TimeRange.days7 => '7 Days',
        TimeRange.days30 => '30 Days',
        _ => r.name,
      };
}

class _VisualizationSelector extends StatelessWidget {
  final VisualizationType type;
  final ValueChanged<VisualizationType> onSelected;

  const _VisualizationSelector({
    required this.type,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Row(
        children: [
          Text(
            'Visualization',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: onSurface,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: VisualizationType.values.map((t) {
                  final isSelected = type == t;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(t.label),
                      selected: isSelected,
                      onSelected: (_) => onSelected(t),
                      selectedColor: AppColors.primary.withValues(alpha: .16),
                      backgroundColor: theme.cardColor,
                      side: BorderSide(
                        color: isSelected
                            ? AppColors.primary
                            : theme.dividerColor.withValues(alpha: .35),
                      ),
                      labelStyle: TextStyle(
                        color: isSelected ? AppColors.primary : onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricSelector extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelected;

  const _MetricSelector({
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 2),
      child: Wrap(
        spacing: 8,
        children: [
          for (final entry in [('power', 'Power (W)'), ('energy', 'Energy (kWh)')])
            ChoiceChip(
              label: Text(entry.$2),
              selected: selected == entry.$1,
              onSelected: (_) => onSelected(entry.$1),
              selectedColor: AppColors.primary.withValues(alpha: .14),
              backgroundColor: theme.cardColor,
              side: BorderSide(
                color: selected == entry.$1
                    ? AppColors.primary
                    : theme.dividerColor.withValues(alpha: .30),
              ),
              labelStyle: TextStyle(
                color: selected == entry.$1
                    ? AppColors.primary
                    : onSurface.withValues(alpha: .80),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }
}

class _RoomFilter extends StatelessWidget {
  final List<RoomModel> rooms;
  final String? selectedId;
  final ValueChanged<String?> onSelected;

  const _RoomFilter({
    required this.rooms,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: DropdownButtonFormField<String?>(
        key: ValueKey(selectedId),
        initialValue: selectedId,
        dropdownColor: theme.cardColor,
        iconEnabledColor: onSurface,
        style: TextStyle(color: onSurface, fontSize: 14),
        decoration: InputDecoration(
          labelText: 'Room / zone',
          labelStyle: TextStyle(color: onSurface.withValues(alpha: 0.7)),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: theme.dividerColor.withValues(alpha: .4),
            ),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
        items: [
          const DropdownMenuItem<String?>(
            value: null,
            child: Text('All rooms'),
          ),
          ...rooms.map(
            (r) => DropdownMenuItem<String?>(
              value: r.id,
              child: Text(r.name),
            ),
          ),
        ],
        onChanged: onSelected,
      ),
    );
  }
}

class _LineChartCard extends StatelessWidget {
  final List<ReadingPoint> points;
  final String unit;
  final String title;

  const _LineChartCard({
    required this.points,
    required this.unit,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: .35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 4),
            child: Text(
              title,
              style: TextStyle(
                color: onSurface.withValues(alpha: 0.65),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SmartLineChart(
            points: points,
            color: AppColors.primary,
            unit: unit,
            emptyMessage: 'No $unit readings recorded for this period.',
          ),
        ],
      ),
    );
  }
}

class _RoomLoadBarChart extends StatelessWidget {
  final AnalyticsSummary summary;
  final List<RoomModel> rooms;
  final List<LoadModel> loads;
  final String? selectedRoomId;

  const _RoomLoadBarChart({
    required this.summary,
    required this.rooms,
    required this.loads,
    required this.selectedRoomId,
  });

  String _liveRoomName(String id, String fallback) {
    for (final r in rooms) {
      if (r.id == id) return r.name;
    }
    return fallback;
  }

  String _liveLoadName(String id, String fallback) {
    for (final l in loads) {
      if (l.id == id) return l.name;
    }
    return fallback;
  }

  List<({String name, double value, bool shared})> _getDataItems() {
    if (selectedRoomId == null) {
      return summary.roomBreakdown
          .map(
            (r) => (
              name: _liveRoomName(r.id, r.name),
              value: r.energyKwh,
              shared: false,
            ),
          )
          .toList();
    }
    return summary.loadBreakdown
        .where((l) => l.roomId == selectedRoomId)
        .map(
          (l) => (
            name: _liveLoadName(l.id, l.name),
            value: l.energyKwh,
            shared: l.sharedCircuit,
          ),
        )
        .toList();
  }

  String _formatEnergy(double value) {
    if (value >= 1) return value.toStringAsFixed(2);
    if (value >= 0.01) return value.toStringAsFixed(4);
    return value.toStringAsFixed(6);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final dividerColor = theme.dividerColor;
    final items = _getDataItems();
    final titles = items.map((e) => e.name).toList();
    final maxY = items.fold<double>(
      0,
      (maxVal, item) => item.value > maxVal ? item.value : maxVal,
    );

    if (items.isEmpty) {
      return const _EmptyChartCard(
        icon: Icons.bar_chart_rounded,
        message: 'No recorded room or appliance readings for this period.',
      );
    }

    if (maxY <= 0) {
      return const _EmptyChartCard(
        icon: Icons.bar_chart_rounded,
        message:
            'Recorded energy is 0.00 kWh for this period.\nSwitch on connected loads to measure actual consumption.',
      );
    }

    final adjustedMaxY = maxY * 1.25;
    final interval = max(0.0001, adjustedMaxY / 4);
    final hasShared = items.any((i) => i.shared);

    final groups = items.asMap().entries.map((e) {
      return BarChartGroupData(
        x: e.key,
        barRods: [
          BarChartRodData(
            toY: e.value.value,
            color: AppColors.primary,
            width: 24,
            borderRadius: BorderRadius.circular(6),
          ),
        ],
      );
    }).toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: .35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 8),
            child: Text(
              'Recorded Energy Consumption (kWh)',
              style: TextStyle(
                color: onSurface.withValues(alpha: 0.65),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(
            height: 220,
            child: BarChart(
              BarChartData(
                maxY: adjustedMaxY,
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    tooltipBorderRadius: BorderRadius.circular(8),
                    getTooltipColor: (_) => theme.cardColor,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      if (groupIndex < 0 || groupIndex >= titles.length) {
                        return null;
                      }
                      return BarTooltipItem(
                        '${titles[groupIndex]}\n${_formatEnergy(rod.toY)} kWh',
                        const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
                ),
                titlesData: FlTitlesData(
                  show: true,
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      getTitlesWidget: (value, meta) {
                        final idx = value.toInt();
                        if (idx < 0 || idx >= titles.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            titles[idx],
                            style: TextStyle(
                              color: onSurface,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        );
                      },
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 52,
                      interval: interval,
                      getTitlesWidget: (value, meta) {
                        if (value == meta.min || value == meta.max) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            _formatEnergy(value),
                            style: TextStyle(
                              color: onSurface.withValues(alpha: 0.55),
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.right,
                          ),
                        );
                      },
                    ),
                  ),
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: interval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: dividerColor.withValues(alpha: 0.14),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                barGroups: groups,
                groupsSpace: 12,
              ),
            ),
          ),
          if (hasShared)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 6),
              child: Text(
                'Note: Appliances on a shared sensor reflect the combined circuit reading.',
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.warning.withValues(alpha: .9),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoomLoadDonutChart extends StatelessWidget {
  final AnalyticsSummary summary;
  final List<RoomModel> rooms;
  final List<LoadModel> loads;
  final String? selectedRoomId;

  const _RoomLoadDonutChart({
    required this.summary,
    required this.rooms,
    required this.loads,
    required this.selectedRoomId,
  });

  static const _sectionColors = [
    AppColors.primary,
    AppColors.info,
    AppColors.warning,
    AppColors.success,
    Color(0xFF9C27B0),
    Color(0xFFFF6D00),
  ];

  String _liveRoomName(String id, String fallback) {
    for (final r in rooms) {
      if (r.id == id) return r.name;
    }
    return fallback;
  }

  String _liveLoadName(String id, String fallback) {
    for (final l in loads) {
      if (l.id == id) return l.name;
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    // Prefer real average/current power; fall back to real energy if power is 0.
    bool usingEnergy = false;
    List<({String name, double value})> items;

    if (selectedRoomId == null) {
      final powerItems = summary.roomBreakdown
          .map(
            (r) => (
              name: _liveRoomName(r.id, r.name),
              value: r.avgPowerW > 0 ? r.avgPowerW : r.powerW,
            ),
          )
          .where((e) => e.value > 0)
          .toList();
      if (powerItems.isNotEmpty) {
        items = powerItems;
      } else {
        usingEnergy = true;
        items = summary.roomBreakdown
            .map(
              (r) => (
                name: _liveRoomName(r.id, r.name),
                value: r.energyKwh,
              ),
            )
            .where((e) => e.value > 0)
            .toList();
      }
    } else {
      final roomLoads =
          summary.loadBreakdown.where((l) => l.roomId == selectedRoomId).toList();
      final powerItems = roomLoads
          .map(
            (l) => (
              name: _liveLoadName(l.id, l.name),
              value: l.powerW,
            ),
          )
          .where((e) => e.value > 0)
          .toList();
      if (powerItems.isNotEmpty) {
        items = powerItems;
      } else {
        usingEnergy = true;
        items = roomLoads
            .map(
              (l) => (
                name: _liveLoadName(l.id, l.name),
                value: l.energyKwh,
              ),
            )
            .where((e) => e.value > 0)
            .toList();
      }
    }

    final total = items.fold<double>(0, (sum, e) => sum + e.value);

    if (items.isEmpty || total <= 0) {
      return const _EmptyChartCard(
        icon: Icons.pie_chart_outline_rounded,
        message: 'No non-zero readings recorded to show distribution yet.',
      );
    }

    final sections = items.asMap().entries.map((e) {
      final idx = e.key;
      final item = e.value;
      final color = _sectionColors[idx % _sectionColors.length];
      final pct = (item.value / total) * 100;
      return (
        section: PieChartSectionData(
          value: item.value,
          title: '${pct.toStringAsFixed(1)}%',
          color: color,
          radius: 62,
          titleStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        name: item.name,
        value: item.value,
        pct: pct,
        color: color,
      );
    }).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: .35),
        ),
      ),
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              usingEnergy
                  ? 'Recorded Energy Share (kWh)'
                  : 'Recorded Power Share (W)',
              style: TextStyle(
                color: onSurface.withValues(alpha: 0.65),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            child: PieChart(
              PieChartData(
                sectionsSpace: 3,
                centerSpaceRadius: 52,
                sections: sections.map((s) => s.section).toList(),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ...sections.map(
            (s) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: s.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.name,
                      style: TextStyle(
                        color: onSurface,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    usingEnergy
                        ? '${s.value.toStringAsFixed(4)} kWh (${s.pct.toStringAsFixed(1)}%)'
                        : '${s.value.toStringAsFixed(1)} W (${s.pct.toStringAsFixed(1)}%)',
                    style: TextStyle(
                      color: onSurface.withValues(alpha: 0.7),
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IndicatorsSection extends StatelessWidget {
  final AnalyticsSummary? summary;
  final bool loading;

  const _IndicatorsSection({
    required this.summary,
    required this.loading,
  });

  String _formatPower(double? value) {
    if (value == null) return '—';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(2)} kW';
    return '${value.toStringAsFixed(value < 10 ? 1 : 0)} W';
  }

  String _formatEnergy(double? value) {
    if (value == null) return '—';
    if (value >= 1) return '${value.toStringAsFixed(2)} kWh';
    return '${value.toStringAsFixed(4)} kWh';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final s = summary;
    final hasData = !loading && s != null && s.hasData;

    final stats = <_Stat>[
      _Stat(
        title: 'Peak Demand',
        value: hasData ? _formatPower(s.peakDemandW) : '—',
        subtitle: hasData ? '${s.sampleCount} samples' : 'No data',
      ),
      _Stat(
        title: 'Average Demand',
        value: hasData ? _formatPower(s.averageDemandW) : '—',
        subtitle: hasData ? 'Recorded mean' : 'No data',
      ),
      _Stat(
        title: 'Total Energy',
        value: hasData ? _formatEnergy(s.totalEnergyKwh) : '—',
        subtitle: hasData ? 'Measured total' : 'No data',
      ),
      _Stat(
        title: 'Energy Saved',
        value: hasData && s.baselineAvailable
            ? _formatEnergy(s.energySavedKwh)
            : '—',
        subtitle: hasData && s.baselineAvailable
            ? 'vs baseline'
            : 'No baseline available',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Text(
            'Key indicators',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: onSurface,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final columns = width > 600 ? 4 : 2;
              final itemWidth = (width - (columns - 1) * 12) / columns;

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: stats
                    .map((stat) => SizedBox(width: itemWidth, child: stat))
                    .toList(),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String title;
  final String value;
  final String? subtitle;

  const _Stat({
    required this.title,
    required this.value,
    this.subtitle,
  });

  @override
  Widget build(BuildContext c) {
    final theme = Theme.of(c);
    final onSurface = theme.colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: .35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.bodySmall?.copyWith(
              color: onSurface.withValues(alpha: 0.65),
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: onSurface,
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 10.5,
                color: onSurface.withValues(alpha: 0.45),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
