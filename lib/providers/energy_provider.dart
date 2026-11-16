
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../models/energy_summary.dart';
import '../repositories/energy_repository.dart';

class EnergyProvider extends ChangeNotifier {
  final EnergyRepository _repository;

  EnergyProvider(this._repository) {
    _init();
  }

  DataState state = DataState.loading;

  EnergyReadingData reading = EnergyReadingData.empty();
  SystemStatusData systemStatus = SystemStatusData.initial();
  OptimizationStatusData optimizationStatus =
      OptimizationStatusData.idle();

  TimeRange selectedRange = TimeRange.hour24;

  DateTime? _lastUpdateTime;
  bool _offline = true;
  bool _disposed = false;

  bool get isOffline => _offline;
  DateTime? get lastUpdateTime => _lastUpdateTime;

  EnergySummary get summary => EnergySummary(
        todayEnergyKwh: reading.energy,
        peakPowerW: reading.power,
        averagePowerW: reading.power,
        peakCurrentA: reading.current,
        powerTrend: const [],
        voltageTrend: const [],
        currentTrend: const [],
        energyTrend: const [],
      );

  StreamSubscription<SystemSnapshot>? _snapshotSub;
  StreamSubscription<List<OptimizationEvent>>? _optimizationSub;
  Timer? _offlineWatchdog;

  void _init() {
    _snapshotSub = _repository.watchSnapshot().listen(
      (snapshot) {
        if (_disposed) return;

        // Only a real backend connection counts as online.
        final connected = snapshot.backendConnected &&
            !snapshot.demoMode &&
            snapshot.status != SystemStatus.offline;

        if (!connected) {
          _setOffline();
          return;
        }

        reading = EnergyReadingData(
          timestamp: DateTime.now(),
          voltage: snapshot.voltageV,
          current: snapshot.currentA,
          power: snapshot.powerW,
          energy: snapshot.energyKwh,
        );

        systemStatus = SystemStatusData(
          status: snapshot.status,
          isOnline: true,
          demoMode: false,
          backendConnected: true,
          lastUpdated: DateTime.now(),
        );

        _lastUpdateTime = DateTime.now();
        _offline = false;
        state = DataState.success;

        _resetOfflineWatchdog();
        notifyListeners();
      },
      onError: (_) {
        if (_disposed) return;
        _setOffline();
      },
    );

    _optimizationSub =
        _repository.watchOptimizationEvents().listen(
      (events) {
        if (_disposed) return;

        if (_offline || events.isEmpty) {
          optimizationStatus = OptimizationStatusData.idle();
        } else {
          final event = events.last;

          optimizationStatus = OptimizationStatusData(
            isActive: true,
            reason: event.reason,
            action: event.action,
            timestamp: event.timestamp,
          );
        }

        notifyListeners();
      },
      onError: (_) {
        if (_disposed) return;

        optimizationStatus = OptimizationStatusData.idle();
        notifyListeners();
      },
    );

    _resetOfflineWatchdog();
  }

  void _setOffline() {
    _offlineWatchdog?.cancel();

    _offline = true;
    state = DataState.offline;

    // Clear stale readings; zero here means unavailable,
    // not a measured sensor reading.
    reading = EnergyReadingData.empty();

    systemStatus = SystemStatusData.initial();
    optimizationStatus = OptimizationStatusData.idle();

    _lastUpdateTime = null;

    notifyListeners();
  }

  void _resetOfflineWatchdog() {
    _offlineWatchdog?.cancel();

    _offlineWatchdog = Timer(
      const Duration(seconds: 12),
      () {
        if (_disposed) return;
        _setOffline();
      },
    );
  }

  Future<List<ReadingPoint>> getHistory({
    String metric = 'power',
    TimeRange? range,
  }) {
    final selected = range ?? selectedRange;

    if (range != null) {
      selectedRange = range;
      notifyListeners();
    }

    return _repository.history(
      metric: metric,
      range: selected,
    );
  }

  Future<void> refreshSummary({TimeRange? range}) async {
    if (range != null) {
      selectedRange = range;
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _snapshotSub?.cancel();
    _optimizationSub?.cancel();
    _offlineWatchdog?.cancel();
    super.dispose();
  }
}

class EnergyReadingData {
  final DateTime timestamp;
  final double voltage;
  final double current;
  final double power;
  final double energy;

  const EnergyReadingData({
    required this.timestamp,
    required this.voltage,
    required this.current,
    required this.power,
    required this.energy,
  });

  factory EnergyReadingData.empty() {
    return EnergyReadingData(
      timestamp: DateTime.now(),
      voltage: 0,
      current: 0,
      power: 0,
      energy: 0,
    );
  }
}

class SystemStatusData {
  final SystemStatus status;
  final bool isOnline;
  final bool demoMode;
  final bool backendConnected;
  final DateTime lastUpdated;

  const SystemStatusData({
    required this.status,
    required this.isOnline,
    required this.demoMode,
    required this.backendConnected,
    required this.lastUpdated,
  });

  factory SystemStatusData.initial() {
    return SystemStatusData(
      status: SystemStatus.offline,
      isOnline: false,
      demoMode: false,
      backendConnected: false,
      lastUpdated: DateTime.now(),
    );
  }

  GridStatus get gridStatus => switch (status) {
        SystemStatus.normal => GridStatus.normal,
        SystemStatus.highDemand => GridStatus.highDemand,
        SystemStatus.overload => GridStatus.overload,
        SystemStatus.offline => GridStatus.offline,
      };

  // These report connectivity only. The ESP32 firmware must
  // provide explicit hardware status before sensors or relays
  // can be reported as active.
  bool get esp32Connected => isOnline && !demoMode;
  bool get voltageSensorActive => false;
  bool get currentSensorActive => false;
  bool get relayConnected => false;
  bool get communicationConnected => isOnline && !demoMode;
  bool get backendOnline => backendConnected && isOnline;
  bool get databaseConnected => backendConnected && isOnline;
}

class OptimizationStatusData {
  final bool isActive;
  final String reason;
  final String? action;
  final DateTime timestamp;

  const OptimizationStatusData({
    required this.isActive,
    required this.reason,
    required this.action,
    required this.timestamp,
  });

  factory OptimizationStatusData.idle() {
    return OptimizationStatusData(
      isActive: false,
      reason: 'No optimization action',
      action: null,
      timestamp: DateTime.now(),
    );
  }

  String? get affectedLoadName => null;
}
