import 'dart:async';
import 'dart:math';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../services/demo_data_engine.dart';
import 'energy_repository.dart';

class DemoEnergyRepository implements EnergyRepository {
  final DemoDataEngine engine;
  final _snapshot = StreamController<SystemSnapshot>.broadcast();
  final _rooms = StreamController<List<RoomModel>>.broadcast();
  final _loads = StreamController<List<LoadModel>>.broadcast();
  final _alerts = StreamController<List<AlertModel>>.broadcast();
  final _events = StreamController<List<OptimizationEvent>>.broadcast();
  Timer? _timer;
  SystemSnapshot? _latest;

  DemoEnergyRepository({DemoDataEngine? engine})
      : engine = engine ?? DemoDataEngine() {
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _emit());
    _emit();
  }

  @override
  bool get persistsToBackend => false;

  void _emit() {
    _latest = engine.tickSnapshot();
    _snapshot.add(_latest!);
    _rooms.add(engine.rooms);
    _loads.add(engine.loads);
    _alerts.add(List.unmodifiable(engine.alerts));
    _events.add(List.unmodifiable(engine.optimizationEvents));
  }

  @override
  AppConfig get config => engine.config;

  @override
  Stream<SystemSnapshot> watchSnapshot() => _snapshot.stream;

  @override
  Stream<List<RoomModel>> watchRooms() => _rooms.stream;

  @override
  Stream<List<LoadModel>> watchLoads() => _loads.stream;

  @override
  Stream<List<AlertModel>> watchAlerts() => _alerts.stream;

  @override
  Stream<List<OptimizationEvent>> watchOptimizationEvents() => _events.stream;

  @override
  Future<List<ReadingPoint>> history({
    required String metric,
    required TimeRange range,
    String? roomId,
  }) async {
    final count = switch (range) {
      TimeRange.today => 24,
      TimeRange.days7 => 28,
      TimeRange.days30 => 30,
      TimeRange.week => 28,
      TimeRange.month => 30,
      TimeRange.hour1 => 12,
      TimeRange.hour6 => 24,
      TimeRange.hour24 => 24,
    };

    final double activeLoadsPower = engine.loads
        .where((l) => l.state == LoadState.on)
        .fold<double>(0.0, (double s, LoadModel l) => s + l.powerW);
    final double basePower = _latest?.powerW ?? activeLoadsPower;
    final double base = basePower > 0 ? basePower : 880.0;
    final now = DateTime.now();

    return List.generate(count, (i) {
      final double hourRatio = (i / max(1, count - 1)) * 24.0;
      final double diurnal = 0.70 +
          0.30 * sin((hourRatio - 6.0) * pi / 12.0).clamp(-0.4, 1.0) +
          0.12 * sin(i * 1.7) +
          0.06 * cos(i * 3.1);
      final double wave = diurnal * base;

      final double v = switch (metric) {
        'voltage' => 228.0 + sin(i / 3.0) * 3.5 + cos(i * 1.1) * 1.5,
        'current' => max(0.2, wave / 230.0),
        'energy' => switch (range) {
            TimeRange.today =>
              max(0.05, (wave / 1000.0) * (0.8 + 0.35 * sin(i / 2.5))),
            TimeRange.days7 =>
              max(1.5, (wave / 1000.0) * 5.8 + sin(i * 0.9) * 1.8),
            TimeRange.days30 =>
              max(1.5, (wave / 1000.0) * 5.5 + sin(i * 0.7) * 2.0),
            _ => max(0.05, wave / 1000.0),
          },
        _ => max(0.0, wave),
      };

      final DateTime timestamp = switch (range) {
        TimeRange.today => now.subtract(Duration(hours: count - 1 - i)),
        TimeRange.days7 => now.subtract(Duration(hours: (count - 1 - i) * 6)),
        TimeRange.days30 => now.subtract(Duration(days: count - 1 - i)),
        _ => now.subtract(Duration(minutes: (count - 1 - i) * 5)),
      };

      return ReadingPoint(timestamp, double.parse(v.toStringAsFixed(2)));
    });
  }

  @override
  Future<AnalyticsSummary> analytics({
    required TimeRange range,
    String? roomId,
  }) async {
    final powerSeries = await history(metric: 'power', range: range, roomId: roomId);
    final energySeries = await history(metric: 'energy', range: range, roomId: roomId);
    final peak = powerSeries.isEmpty
        ? null
        : powerSeries.map((p) => p.value).reduce(max);
    final avg = powerSeries.isEmpty
        ? null
        : powerSeries.map((p) => p.value).reduce((a, b) => a + b) /
            powerSeries.length;
    final totalEnergy = energySeries.fold<double>(0.0, (sum, p) => sum + p.value);

    final duration = switch (range) {
      TimeRange.days7 || TimeRange.week => const Duration(days: 7),
      TimeRange.days30 || TimeRange.month => const Duration(days: 30),
      _ => const Duration(hours: 24),
    };
    final cutoff = DateTime.now().subtract(duration);
    final events = engine.optimizationEvents
        .where((e) => e.timestamp.isAfter(cutoff))
        .toList();
    final hasBaseline = events.isNotEmpty;
    final saved = hasBaseline
        ? events.fold<double>(
            0.0,
            (s, e) => s + max(0.0, (e.demandBeforeW - e.demandAfterW) / 1000.0 * 2.0),
          )
        : null;

    final roomBreakdown = engine.rooms
        .where((r) => r.connected && (roomId == null || r.id == roomId))
        .map(
          (r) => RoomBreakdownItem(
            id: r.id,
            name: r.name,
            energyKwh: r.energyKwh,
            powerW: r.powerW,
            avgPowerW: r.powerW,
            connected: r.connected,
          ),
        )
        .toList();

    final loadBreakdown = engine.loads
        .where((l) => roomId == null || l.roomId == roomId)
        .map(
          (l) => LoadBreakdownItem(
            id: l.id,
            roomId: l.roomId,
            name: l.name,
            category: l.category,
            state: l.state,
            sharedCircuit: l.sharedCircuit,
            powerW: l.powerW,
            energyKwh: l.energyKwh,
          ),
        )
        .toList();

    return AnalyticsSummary(
      range: range,
      roomId: roomId,
      hasData: powerSeries.isNotEmpty || energySeries.isNotEmpty,
      sampleCount: powerSeries.length,
      peakDemandW: peak,
      averageDemandW: avg,
      totalEnergyKwh: totalEnergy,
      energySavedKwh: saved,
      baselineAvailable: hasBaseline,
      powerSeries: powerSeries,
      energySeries: energySeries,
      roomBreakdown: roomBreakdown,
      loadBreakdown: loadBreakdown,
    );
  }

  @override
  Future<CommandStatus> controlLoad(String loadId, bool turnOn) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final success = engine.setLoadState(loadId, turnOn);
    if (!success) return CommandStatus.failed;

    _loads.add(engine.loads);
    _rooms.add(engine.rooms);
    _snapshot.add(engine.tickSnapshot());
    return CommandStatus.executed;
  }

  @override
  Future<bool> updateRoom(
    String roomId, {
    required String name,
    required String type,
  }) async {
    final ok = engine.updateRoom(roomId, name: name, type: type);
    if (ok) _rooms.add(engine.rooms);
    return ok;
  }

  @override
  Future<LoadModel?> addLoad(
    String roomId, {
    required String name,
    required LoadCategory category,
    bool essential = false,
    bool controllable = false,
  }) async {
    final created = engine.addLoad(
      roomId,
      name: name,
      category: category,
      essential: essential,
      controllable: controllable,
    );
    if (created != null) {
      _loads.add(engine.loads);
      _rooms.add(engine.rooms);
    }
    return created;
  }

  @override
  Future<bool> updateLoad(
    String loadId, {
    required String name,
    required LoadCategory category,
    required bool essential,
    required bool controllable,
  }) async {
    final ok = engine.updateLoad(
      loadId,
      name: name,
      category: category,
      essential: essential,
      controllable: controllable,
    );
    if (ok) _loads.add(engine.loads);
    return ok;
  }

  @override
  Future<bool> deleteLoad(String loadId) async {
    final ok = engine.deleteLoad(loadId);
    if (ok) {
      _loads.add(engine.loads);
      _rooms.add(engine.rooms);
    }
    return ok;
  }

  @override
  Future<void> markAlertRead(String alertId) async {
    final i = engine.alerts.indexWhere((a) => a.id == alertId);
    if (i >= 0) engine.alerts[i] = engine.alerts[i].copyWith(read: true);
    _alerts.add(List.unmodifiable(engine.alerts));
  }

  @override
  Future<void> markAllRead() async {
    for (var i = 0; i < engine.alerts.length; i++) {
      engine.alerts[i] = engine.alerts[i].copyWith(read: true);
    }
    _alerts.add(List.unmodifiable(engine.alerts));
  }

  @override
  Future<void> refresh() async => _emit();

  void dispose() {
    _timer?.cancel();
    _snapshot.close();
    _rooms.close();
    _loads.close();
    _alerts.close();
    _events.close();
  }
}
