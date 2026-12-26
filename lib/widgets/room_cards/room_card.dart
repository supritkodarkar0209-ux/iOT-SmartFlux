import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../models/energy_models.dart';

class RoomCard extends StatelessWidget {
  final RoomModel room;
  final VoidCallback? onEdit;

  const RoomCard({
    super.key,
    required this.room,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    final sensorOffline = !room.connected;
    final isActive = !sensorOffline && room.powerW > 500;
    final Color statusColor = sensorOffline
        ? AppColors.warning
        : isActive
            ? AppColors.warning
            : AppColors.success;
    final String statusLabel = sensorOffline
        ? 'Sensor offline'
        : isActive
            ? 'Active'
            : 'Normal';

    return _cardShell(
      context,
      accentColor: isActive ? AppColors.warning : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  sensorOffline
                      ? Icons.sensors_off_rounded
                      : Icons.home_outlined,
                  color: statusColor,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (room.type.isNotEmpty)
                      Text(
                        room.type,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: onSurface.withValues(alpha: .52),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (onEdit != null) _RoomMenuButton(onEdit: onEdit!),
            ],
          ),
          const SizedBox(height: 14),
          // Metrics
          Row(
            children: [
              _Metric(
                label: 'Voltage',
                value: sensorOffline
                    ? '—'
                    : '${room.voltageV.toStringAsFixed(1)} V',
              ),
              const _Divider(),
              _Metric(
                label: 'Current',
                value: sensorOffline
                    ? '—'
                    : '${room.currentA.toStringAsFixed(2)} A',
              ),
              const _Divider(),
              _Metric(
                label: 'Power',
                value: sensorOffline
                    ? '—'
                    : '${room.powerW.toStringAsFixed(0)} W',
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Footer
          Row(
            children: [
              Expanded(
                child: Text(
                  sensorOffline && room.sensorHint != null
                      ? '${room.sensorHint} · '
                          '${room.loadIds.length} load${room.loadIds.length == 1 ? '' : 's'}'
                      : '${room.loadIds.length} configured load${room.loadIds.length == 1 ? '' : 's'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: onSurface.withValues(alpha: .48),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cardShell(
    BuildContext context, {
    required Widget child,
    Color? accentColor,
  }) {
    final theme = Theme.of(context);
    return Container(
      width: 252,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentColor != null
              ? accentColor.withValues(alpha: .20)
              : theme.dividerColor.withValues(alpha: .45),
        ),
      ),
      child: child,
    );
  }
}

class _RoomMenuButton extends StatelessWidget {
  final VoidCallback onEdit;

  const _RoomMenuButton({required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopupMenuButton<String>(
      tooltip: 'Room options',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 160),
      color: theme.cardColor,
      icon: Icon(
        Icons.more_vert_rounded,
        size: 19,
        color: theme.colorScheme.onSurface.withValues(alpha: .65),
      ),
      onSelected: (value) {
        if (value == 'edit') onEdit();
      },
      itemBuilder: (_) => const [
        PopupMenuItem<String>(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 17, color: AppColors.primary),
              SizedBox(width: 10),
              Text('Edit room & appliances'),
            ],
          ),
        ),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  final String label;
  final String value;
  const _Metric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;

    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: onSurface.withValues(alpha: .45),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: onSurface.withValues(alpha: .85),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 28,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: Theme.of(context).dividerColor.withValues(alpha: .35),
    );
  }
}
