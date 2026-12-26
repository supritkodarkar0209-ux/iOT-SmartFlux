import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/enums/app_enums.dart';
import '../../models/energy_models.dart';
import '../../providers/app_provider.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/room_cards/room_edit_dialog.dart';

IconData _categoryIcon(LoadCategory category) => switch (category) {
      LoadCategory.motor => Icons.settings_rounded,
      LoadCategory.lighting => Icons.lightbulb_outline_rounded,
      LoadCategory.fan => Icons.air_rounded,
      LoadCategory.hvac => Icons.thermostat_rounded,
      LoadCategory.appliance => Icons.kitchen_outlined,
      LoadCategory.essential => Icons.bolt_rounded,
      LoadCategory.nonEssential => Icons.power_outlined,
      LoadCategory.other => Icons.electrical_services_rounded,
    };

class LoadsScreen extends StatelessWidget {
  final AppProvider provider;
  const LoadsScreen({super.key, required this.provider});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onLoads = provider.loads.where((l) => l.state == LoadState.on).length;
    final totalLoads = provider.loads.length;

    return RefreshIndicator(
      onRefresh: provider.refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const AppHeader(
            title: 'Loads',
            subtitle: 'Configured devices and controllable channels',
          ),
          // Summary strip
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _SummaryPill(
                  label: 'Active',
                  value: '$onLoads',
                  color: AppColors.success,
                ),
                _SummaryPill(
                  label: 'Total',
                  value: '$totalLoads',
                  color: AppColors.info,
                ),
                _SummaryPill(
                  label: 'Controllable',
                  value: '${provider.loads.where((l) => l.controllable).length}',
                  color: AppColors.primary,
                ),
              ],
            ),
          ),
          if (provider.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: _ErrorBanner(
                provider.error!,
                onDismiss: provider.clearError,
              ),
            ),
          if (provider.rooms.isEmpty && provider.loads.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                child: Text(
                  'No rooms or loads available.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            )
          else if (provider.rooms.isEmpty)
            ...provider.loads.map(
              (l) => _LoadCard(
                load: l,
                roomName: l.roomId,
                provider: provider,
              ),
            )
          else
            ...provider.rooms.map((room) {
              final roomLoads =
                  provider.loads.where((l) => l.roomId == room.id).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RoomSectionHeader(
                    room: room,
                    onEdit: () => showRoomEditDialog(context, provider, room),
                  ),
                  if (roomLoads.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: theme.cardColor.withValues(alpha: .6),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: theme.dividerColor.withValues(alpha: .35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'No appliances added to ${room.name}.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  showRoomEditDialog(context, provider, room),
                              icon: const Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: AppColors.primary,
                              ),
                              label: const Text(
                                'Add',
                                style: TextStyle(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ...roomLoads.map(
                      (l) => _LoadCard(
                        load: l,
                        roomName: room.name,
                        provider: provider,
                        onEdit: () =>
                            showRoomEditDialog(context, provider, room),
                      ),
                    ),
                ],
              );
            }),
        ],
      ),
    );
  }
}

class _RoomSectionHeader extends StatelessWidget {
  final RoomModel room;
  final VoidCallback onEdit;

  const _RoomSectionHeader({
    required this.room,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 14, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  room.name,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (room.type.isNotEmpty)
                  Text(
                    room.type,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: onSurface.withValues(alpha: .50),
                    ),
                  ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onEdit,
            icon: const Icon(
              Icons.edit_outlined,
              size: 16,
              color: AppColors.primary,
            ),
            label: const Text(
              'Edit',
              style: TextStyle(
                color: AppColors.primary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _SummaryPill({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: .18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color.withValues(alpha: .75),
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadCard extends StatefulWidget {
  final LoadModel load;
  final String roomName;
  final AppProvider provider;
  final VoidCallback? onEdit;

  const _LoadCard({
    required this.load,
    required this.roomName,
    required this.provider,
    this.onEdit,
  });

  @override
  State<_LoadCard> createState() => _LoadCardState();
}

class _LoadCardState extends State<_LoadCard> {
  bool _waiting = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = widget.load;
    final isOn = l.state == LoadState.on;
    final onSurface = theme.colorScheme.onSurface;
    final categoryIcon = _categoryIcon(l.category);

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isOn && l.connected
              ? AppColors.primary.withValues(alpha: .22)
              : theme.dividerColor.withValues(alpha: .45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Icon container
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: isOn && l.connected
                    ? AppColors.primary.withValues(alpha: .12)
                    : AppColors.disabled.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                categoryIcon,
                color:
                    isOn && l.connected ? AppColors.primary : AppColors.disabled,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            // Content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l.name,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${widget.roomName} · ${l.category.label} · '
                              '${l.essential ? 'Essential' : 'Non-essential'}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (widget.onEdit != null)
                        IconButton(
                          tooltip: 'Edit appliance',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 17,
                            color: onSurface.withValues(alpha: .55),
                          ),
                          onPressed: widget.onEdit,
                        ),
                      const SizedBox(width: 4),
                      // Control
                      if (l.controllable)
                        _waiting
                            ? const Padding(
                                padding: EdgeInsets.all(6),
                                child: SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.primary,
                                  ),
                                ),
                              )
                            : Switch(
                                value: isOn,
                                onChanged: l.connected
                                    ? (v) async {
                                        setState(() => _waiting = true);
                                        await widget.provider.controlLoad(l, v);
                                        if (mounted) {
                                          setState(() => _waiting = false);
                                        }
                                      }
                                    : null,
                              )
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Icon(
                            Icons.lock_outline_rounded,
                            size: 18,
                            color: onSurface.withValues(alpha: .35),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Metrics row
                  if (l.connected)
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _MetricBadge(
                          label: 'Power',
                          value: '${l.powerW.toStringAsFixed(0)} W',
                          active: isOn && l.powerW > 0,
                        ),
                        _MetricBadge(
                          label: 'Energy',
                          value: '${l.energyKwh.toStringAsFixed(6)} kWh',
                          active: l.energyKwh > 0,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: (isOn ? AppColors.success : AppColors.disabled)
                                .withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            switch (l.state) {
                              LoadState.on => 'On',
                              LoadState.off => 'Off',
                              LoadState.unavailable => 'No relay',
                            },
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isOn
                                  ? AppColors.success
                                  : AppColors.disabled,
                            ),
                          ),
                        ),
                        if (l.sharedCircuit)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.warning.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'Shared circuit reading',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.warning,
                              ),
                            ),
                          ),
                      ],
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warning.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Sensor unavailable',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricBadge extends StatelessWidget {
  final String label;
  final String value;
  final bool active;

  const _MetricBadge({
    required this.label,
    required this.value,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: onSurface.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: onSurface.withValues(alpha: .50),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active
                  ? onSurface.withValues(alpha: .85)
                  : onSurface.withValues(alpha: .45),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String text;
  final VoidCallback onDismiss;
  const _ErrorBanner(this.text, {required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.critical.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.critical.withValues(alpha: .18)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.critical,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.critical,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.critical,
            ),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
