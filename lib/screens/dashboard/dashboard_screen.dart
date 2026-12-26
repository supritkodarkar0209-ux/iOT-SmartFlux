import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/enums/app_enums.dart';
import '../../providers/app_provider.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/common/status_chip.dart';
import '../../widgets/metric_cards/metric_card.dart';
import '../../widgets/room_cards/room_card.dart';
import '../../widgets/room_cards/room_edit_dialog.dart';

class DashboardScreen extends StatelessWidget {
  final AppProvider provider;

  const DashboardScreen({super.key, required this.provider});

  @override
  Widget build(BuildContext context) {
    final s = provider.snapshot;
    final connected = s != null && s.backendConnected && !s.demoMode;
    final readingsAvailable = connected && s.status != SystemStatus.offline;

    return RefreshIndicator(
      onRefresh: provider.refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const AppHeader(
            title: 'SmartFlux',
            subtitle: 'Energy monitoring & grid optimization',
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (s != null) StatusChip(status: s.status),
                _ConnectionChip(
                  connected: connected,
                  hardwareConnected: s?.hardwareConnected,
                  demoMode: s?.demoMode ?? false,
                  persistsToBackend: provider.repository.persistsToBackend,
                ),
              ],
            ),
          ),

          if (!connected && !(s?.demoMode ?? false))
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: _OfflineNotice(),
            ),

          if (connected && provider.alerts.any((a) => !a.read))
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: _AlertBanner(
                alert: provider.alerts.firstWhere((a) => !a.read),
              ),
            ),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Text(
              'System overview',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final columns = width > 850 ? 4 : 2;
                final itemWidth = (width - (columns - 1) * 12) / columns;

                String readingValue(double? value, int decimals) {
                  if ((!readingsAvailable && !(s?.demoMode ?? false)) ||
                      value == null) {
                    return '—';
                  }
                  return value.toStringAsFixed(decimals);
                }

                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    MetricCard(
                      label: 'Voltage',
                      value: readingValue(s?.voltageV, 1),
                      unit: 'V',
                      icon: Icons.bolt,
                      accent: AppColors.voltage,
                    ),
                    MetricCard(
                      label: 'Current',
                      value: readingValue(s?.currentA, 2),
                      unit: 'A',
                      icon: Icons.electric_meter,
                      accent: AppColors.current,
                    ),
                    MetricCard(
                      label: 'Power',
                      value: readingValue(s?.powerW, 0),
                      unit: 'W',
                      icon: Icons.flash_on,
                      accent: AppColors.power,
                    ),
                    MetricCard(
                      label: 'Energy',
                      value: readingValue(s?.energyKwh, 3),
                      unit: 'kWh',
                      icon: Icons.energy_savings_leaf,
                      accent: AppColors.energy,
                    ),
                  ]
                      .map((card) => SizedBox(
                            width: itemWidth,
                            child: card,
                          ))
                      .toList(),
                );
              },
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Rooms & zones',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  provider.rooms.isNotEmpty
                      ? '${provider.rooms.length} configured'
                      : 'Unavailable offline',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),

          if (provider.rooms.isNotEmpty)
            SizedBox(
              height: 196,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                itemCount: provider.rooms.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, index) {
                  final room = provider.rooms[index];
                  return RoomCard(
                    room: room,
                    onEdit: () => showRoomEditDialog(context, provider, room),
                  );
                },
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: _EmptySection(
                message: 'Room data is unavailable.',
              ),
            ),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
            child: Text(
              'Optimization',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _OptimizationCard(
              provider: provider,
              connected: connected || (s?.demoMode ?? false),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionChip extends StatelessWidget {
  final bool connected;
  final bool? hardwareConnected;
  final bool demoMode;
  final bool persistsToBackend;

  const _ConnectionChip({
    required this.connected,
    required this.hardwareConnected,
    required this.demoMode,
    required this.persistsToBackend,
  });

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color color;
    if (demoMode) {
      label = 'Demo mode';
      color = AppColors.warning;
    } else if (!connected) {
      label = 'Not connected';
      color = AppColors.critical;
    } else if (hardwareConnected == false) {
      label = 'ESP32 not connected';
      color = AppColors.critical;
    } else if (hardwareConnected == true) {
      label = 'ESP32 connected';
      color = AppColors.success;
    } else if (persistsToBackend) {
      label = 'Connected';
      color = AppColors.success;
    } else {
      label = 'ESP32 connected';
      color = AppColors.success;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _OfflineNotice extends StatelessWidget {
  const _OfflineNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.disabled.withValues(alpha: .35),
        ),
      ),
      child: const Row(
        children: [
          Icon(Icons.cloud_off_outlined),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'ESP32 or backend server is offline or unreachable. '
              'Live measurements are not being displayed.',
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptySection extends StatelessWidget {
  final String message;

  const _EmptySection({required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}

class _AlertBanner extends StatelessWidget {
  final dynamic alert;

  const _AlertBanner({required this.alert});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.critical.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.critical.withValues(alpha: .2),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppColors.critical,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  alert.title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  alert.description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OptimizationCard extends StatelessWidget {
  final AppProvider provider;
  final bool connected;

  const _OptimizationCard({
    required this.provider,
    required this.connected,
  });

  @override
  Widget build(BuildContext context) {
    final event = connected && provider.optimizationEvents.isNotEmpty
        ? provider.optimizationEvents.first
        : null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: .4),
        ),
      ),
      child: !connected
          ? const Row(
              children: [
                Icon(Icons.cloud_off_outlined),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Optimization status unavailable while offline.',
                  ),
                ),
              ],
            )
          : event == null
              ? const Row(
                  children: [
                    Icon(Icons.info_outline),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No optimization events reported by the device.',
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        event.action,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
