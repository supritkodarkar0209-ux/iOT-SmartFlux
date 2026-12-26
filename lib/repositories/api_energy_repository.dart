import 'dart:async';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../services/api_service.dart';
import 'energy_repository.dart';

class _TelemetrySample {
  final DateTime time;
  final String roomId;
  final double voltageV;
  final double currentA;
  final double powerW;
  final double energyDeltaKwh;

  const _TelemetrySample({
    required this.time,
    required this.roomId,
    required this.voltageV,
    required this.currentA,
    required this.powerW,
    required this.energyDeltaKwh,
  });
}

class _RoomOverride {
  final String name;
  final String type;
  const _RoomOverride({required this.name, required this.type});
}

class _LoadOverride {
  final String name;
  final LoadCategory category;
  final bool essential;
  final bool controllable;
  const _LoadOverride({
    required this.name,
    required this.category,
    required this.essential,
    required this.controllable,
  });
}

class ApiEnergyRepository implements EnergyRepository {
  final ApiService api;

  @override
  final AppConfig config;

  final bool autoPoll;

  Timer? _timer;
  bool _isPolling = false;
  bool _disposed = false;
  bool _backendMode = false;

  static const int _maxSamples = 5000;
  final List<_TelemetrySample> _recordedSamples = [];

  final Map<String, double> _roomEnergy = {
    'room1': 0,
    'room2': 0,
    'room3': 0,
    'room4': 0,
  };

  final Map<String, double> _lastPower = {};
  final Map<String, DateTime> _lastUpdate = {};

  // Session overlay used when connected directly to an ESP32 without a DB backend.
  final Map<String, _RoomOverride> _roomOverrides = {};
  final Map<String, _LoadOverride> _loadOverrides = {};
  final List<LoadModel> _customLoads = [];
  final Set<String> _deletedLoadIds = {};
  int _customLoadSeq = 1;

  List<RoomModel> _latestRooms = const [];
  List<LoadModel> _latestLoads = const [];
  List<AlertModel> _latestAlerts = const [];
  List<OptimizationEvent> _latestEvents = const [];

  final StreamController<SystemSnapshot> _snapshot =
      StreamController<SystemSnapshot>.broadcast();
  final StreamController<List<RoomModel>> _rooms =
      StreamController<List<RoomModel>>.broadcast();
  final StreamController<List<LoadModel>> _loads =
      StreamController<List<LoadModel>>.broadcast();
  final StreamController<List<AlertModel>> _alerts =
      StreamController<List<AlertModel>>.broadcast();
  final StreamController<List<OptimizationEvent>> _events =
      StreamController<List<OptimizationEvent>>.broadcast();

  ApiEnergyRepository({
    required String baseUrl,
    this.config = const AppConfig(),
    ApiService? apiService,
    this.autoPoll = true,
  }) : api = apiService ?? ApiService(baseUrl) {
    if (autoPoll) {
      _poll();
      _timer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _poll(),
      );
    }
  }

  @override
  bool get persistsToBackend => _backendMode;

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  bool? _relayState(dynamic value) {
    if (value == null) return null;
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value.toString().toLowerCase().trim();
    if (['on', 'true', '1', 'high'].contains(text)) return true;
    if (['off', 'false', '0', 'low'].contains(text)) return false;
    return null;
  }

  LoadState _loadState(bool? value) {
    if (value == null) return LoadState.unavailable;
    return value ? LoadState.on : LoadState.off;
  }

  double _calculateEnergyDelta(
    String roomId,
    double power,
    DateTime now,
  ) {
    final previousTime = _lastUpdate[roomId];
    final previousPower = _lastPower[roomId];
    double deltaKwh = 0.0;

    if (previousTime != null && previousPower != null) {
      final elapsedHours =
          now.difference(previousTime).inMicroseconds /
              Duration.microsecondsPerHour;

      if (elapsedHours > 0 && elapsedHours < 1) {
        deltaKwh = ((previousPower + power) / 2) * elapsedHours / 1000;
        _roomEnergy[roomId] = (_roomEnergy[roomId] ?? 0) + deltaKwh;
      }
    }

    _lastUpdate[roomId] = now;
    _lastPower[roomId] = power;
    return deltaKwh;
  }

  void _recordSample({
    required DateTime now,
    required String roomId,
    required double voltageV,
    required double currentA,
    required double powerW,
    required double energyDeltaKwh,
  }) {
    _recordedSamples.add(
      _TelemetrySample(
        time: now,
        roomId: roomId,
        voltageV: voltageV,
        currentA: currentA,
        powerW: powerW,
        energyDeltaKwh: energyDeltaKwh,
      ),
    );
    if (_recordedSamples.length > _maxSamples) {
      _recordedSamples.removeRange(0, _recordedSamples.length - _maxSamples);
    }
  }

  bool _ads1115Online(Map<String, dynamic> data) {
    final value = data['ads1115'];
    if (value == null) {
      return data.containsKey('room4Voltage') &&
          data.containsKey('room4Current');
    }
    if (value is bool) return value;
    final text = value.toString().toLowerCase();
    return text == 'online' || text == 'true' || text == '1';
  }

  DateTime _parseTime(dynamic raw) {
    if (raw is String) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.toLocal();
    }
    if (raw is num) {
      return DateTime.fromMillisecondsSinceEpoch((raw * 1000).round());
    }
    return DateTime.now();
  }

  RoomModel _parseBackendRoom(Map<String, dynamic> m) {
    final rawIds = m['load_ids'];
    final loadIds = rawIds is List
        ? rawIds.map((e) => e.toString()).toList()
        : const <String>[];
    return RoomModel(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      type: m['type']?.toString() ?? '',
      enabled: m['enabled'] is bool ? m['enabled'] as bool : true,
      loadIds: loadIds,
      voltageV: _number(m['voltage_v']),
      currentA: _number(m['current_a']),
      powerW: _number(m['power_w']),
      energyKwh: _number(m['energy_kwh']),
      connected: m['connected'] is bool ? m['connected'] as bool : false,
      sensorHint: m['sensor_hint']?.toString(),
    );
  }

  LoadModel _parseBackendLoad(Map<String, dynamic> m) {
    final relayRaw = m['relay_channel'];
    final relayChannel = relayRaw is num ? relayRaw.toInt() : null;
    final state = _loadState(_relayState(m['state']));
    return LoadModel(
      id: m['id']?.toString() ?? '',
      roomId: m['room_id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      category: LoadCategoryX.fromName(m['category']?.toString()),
      essential: m['essential'] is bool ? m['essential'] as bool : false,
      controllable:
          m['controllable'] is bool ? m['controllable'] as bool : false,
      state: state,
      powerW: _number(m['power_w']),
      energyKwh: _number(m['energy_kwh']),
      relayChannel: relayChannel,
      connected: m['connected'] is bool ? m['connected'] as bool : true,
      sharedCircuit:
          m['shared_circuit'] is bool ? m['shared_circuit'] as bool : false,
    );
  }

  AlertModel _parseBackendAlert(Map<String, dynamic> m) {
    final sev = switch ((m['severity'] ?? '').toString().toLowerCase()) {
      'critical' => AlertSeverity.critical,
      'warning' => AlertSeverity.warning,
      _ => AlertSeverity.info,
    };
    return AlertModel(
      id: m['id']?.toString() ?? '',
      title: m['title']?.toString() ?? '',
      description: m['description']?.toString() ?? '',
      severity: sev,
      timestamp: _parseTime(m['timestamp']),
      roomId: m['room_id']?.toString(),
      loadId: m['load_id']?.toString(),
      read: m['read'] is bool ? m['read'] as bool : false,
    );
  }

  OptimizationEvent _parseBackendEvent(Map<String, dynamic> m) {
    return OptimizationEvent(
      id: m['id']?.toString() ?? '',
      reason: m['reason']?.toString() ?? '',
      action: m['action']?.toString() ?? '',
      timestamp: _parseTime(m['timestamp']),
      demandBeforeW: _number(m['demand_before_w']),
      demandAfterW: _number(m['demand_after_w']),
      loadId: m['load_id']?.toString(),
    );
  }

  Future<void> _poll() async {
    if (_isPolling || _disposed) return;
    _isPolling = true;

    try {
      final response = await api.getJson('/api/status');
      if (response is! Map<String, dynamic> ||
          response['status'] != 'online') {
        throw const ApiException(
          'SmartFlux device is offline or returned an invalid response.',
        );
      }

      if (response['mode'] == 'backend' || response['rooms'] is List) {
        _backendMode = true;
        _handleBackendStatus(response);
      } else {
        _backendMode = false;
        _handleEsp32Status(response);
      }
    } catch (e) {
      if (_disposed) return;
      _rooms.add(const <RoomModel>[]);
      _loads.add(const <LoadModel>[]);
      _snapshot.add(
        const SystemSnapshot(
          voltageV: 0,
          currentA: 0,
          powerW: 0,
          energyKwh: 0,
          status: SystemStatus.offline,
          demoMode: false,
          backendConnected: false,
        ),
      );
    } finally {
      _isPolling = false;
    }
  }

  void _handleBackendStatus(Map<String, dynamic> response) {
    final rawRooms = response['rooms'];
    final rawLoads = response['loads'];
    final rawAlerts = response['alerts'];
    final rawEvents = response['optimization_events'];

    final rooms = rawRooms is List
        ? rawRooms
            .whereType<Map<String, dynamic>>()
            .map(_parseBackendRoom)
            .toList()
        : <RoomModel>[];

    final loads = rawLoads is List
        ? rawLoads
            .whereType<Map<String, dynamic>>()
            .map(_parseBackendLoad)
            .toList()
        : <LoadModel>[];

    final alerts = rawAlerts is List
        ? rawAlerts
            .whereType<Map<String, dynamic>>()
            .map(_parseBackendAlert)
            .toList()
        : <AlertModel>[];

    final events = rawEvents is List
        ? rawEvents
            .whereType<Map<String, dynamic>>()
            .map(_parseBackendEvent)
            .toList()
        : <OptimizationEvent>[];

    final status = switch ((response['system_status'] ?? '').toString()) {
      'overload' => SystemStatus.overload,
      'highDemand' => SystemStatus.highDemand,
      'offline' => SystemStatus.offline,
      _ => SystemStatus.normal,
    };

    if (_disposed) return;
    _latestRooms = rooms;
    _latestLoads = loads;
    _latestAlerts = alerts;
    _latestEvents = events;

    _rooms.add(rooms);
    _loads.add(loads);
    _alerts.add(alerts);
    _events.add(events);
    final bool? esp32Online = response.containsKey('esp32_online')
        ? response['esp32_online'] == true
        : null;

    _snapshot.add(
      SystemSnapshot(
        voltageV: _number(response['voltage_v']),
        currentA: _number(response['current_a']),
        powerW: _number(response['power_w']),
        energyKwh: _number(response['energy_kwh']),
        status: esp32Online == false ? SystemStatus.offline : status,
        demoMode: false,
        backendConnected: true,
        hardwareConnected: esp32Online,
      ),
    );
  }

  void _handleEsp32Status(Map<String, dynamic> response) {
    final now = DateTime.now();

    final r1V = _number(response['room1Voltage']);
    final r1A = _number(response['room1Current']);
    final r1P = r1V * r1A;

    final r2V = _number(response['room2Voltage']);
    final r2A = _number(response['room2Current']);
    final r2P = r2V * r2A;

    final r3V = _number(response['room3Voltage']);
    final r3A = _number(response['room3Current']);
    final r3P = r3V * r3A;

    final r4V = _number(response['room4Voltage']);
    final r4A = _number(response['room4Current']);
    final r4P = r4V * r4A;

    final room1Connected = response.containsKey('room1Voltage') &&
        response.containsKey('room1Current');
    final room2Connected = response.containsKey('room2Voltage') &&
        response.containsKey('room2Current');
    final room3Connected = response.containsKey('room3Voltage') &&
        response.containsKey('room3Current');
    final room4Connected = _ads1115Online(response);

    final d1 = room1Connected ? _calculateEnergyDelta('room1', r1P, now) : 0.0;
    final d2 = room2Connected ? _calculateEnergyDelta('room2', r2P, now) : 0.0;
    final d3 = room3Connected ? _calculateEnergyDelta('room3', r3P, now) : 0.0;
    final d4 = room4Connected ? _calculateEnergyDelta('room4', r4P, now) : 0.0;

    if (room1Connected) {
      _recordSample(
        now: now,
        roomId: 'room1',
        voltageV: r1V,
        currentA: r1A,
        powerW: r1P,
        energyDeltaKwh: d1,
      );
    }
    if (room2Connected) {
      _recordSample(
        now: now,
        roomId: 'room2',
        voltageV: r2V,
        currentA: r2A,
        powerW: r2P,
        energyDeltaKwh: d2,
      );
    }
    if (room3Connected) {
      _recordSample(
        now: now,
        roomId: 'room3',
        voltageV: r3V,
        currentA: r3A,
        powerW: r3P,
        energyDeltaKwh: d3,
      );
    }
    if (room4Connected) {
      _recordSample(
        now: now,
        roomId: 'room4',
        voltageV: r4V,
        currentA: r4A,
        powerW: r4P,
        energyDeltaKwh: d4,
      );
    }

    final e1 = _roomEnergy['room1'] ?? 0;
    final e2 = _roomEnergy['room2'] ?? 0;
    final e3 = _roomEnergy['room3'] ?? 0;
    final e4 = _roomEnergy['room4'] ?? 0;

    final baseLoads = <LoadModel>[
      LoadModel(
        id: 'room1_motor',
        roomId: 'room1',
        name: 'Room 1 Motor',
        category: LoadCategory.motor,
        essential: true,
        controllable: room1Connected,
        state: _loadState(_relayState(response['room1Relay'])),
        powerW: r1P,
        energyKwh: e1,
        relayChannel: 1,
        connected: room1Connected,
      ),
      LoadModel(
        id: 'room2_led',
        roomId: 'room2',
        name: 'Room 2 LED',
        category: LoadCategory.lighting,
        essential: true,
        controllable: room2Connected,
        state: _loadState(_relayState(response['room2Relay'])),
        powerW: r2P,
        energyKwh: e2,
        relayChannel: 2,
        connected: room2Connected,
      ),
      LoadModel(
        id: 'room3_led',
        roomId: 'room3',
        name: 'Room 3 LED',
        category: LoadCategory.lighting,
        essential: true,
        controllable: room3Connected,
        state: _loadState(_relayState(response['room3LedRelay'])),
        powerW: r3P,
        energyKwh: e3,
        relayChannel: 3,
        connected: room3Connected,
        sharedCircuit: true,
      ),
      LoadModel(
        id: 'room3_motor',
        roomId: 'room3',
        name: 'Room 3 Motor',
        category: LoadCategory.motor,
        essential: true,
        controllable: room3Connected,
        state: _loadState(_relayState(response['room3MotorRelay'])),
        powerW: r3P,
        energyKwh: e3,
        relayChannel: 4,
        connected: room3Connected,
        sharedCircuit: true,
      ),
      LoadModel(
        id: 'room4_led',
        roomId: 'room4',
        name: 'Room 4 LED',
        category: LoadCategory.lighting,
        essential: false,
        controllable: room4Connected || response.containsKey('room4LedRelay'),
        state: _loadState(_relayState(response['room4LedRelay'])),
        powerW: r4P,
        energyKwh: e4,
        relayChannel: 5,
        connected: room4Connected || response.containsKey('room4LedRelay'),
      ),
    ];

    final loads = <LoadModel>[
      for (final load in baseLoads)
        if (!_deletedLoadIds.contains(load.id))
          _applyLoadOverride(load),
      for (final custom in _customLoads)
        if (!_deletedLoadIds.contains(custom.id))
          _syncCustomLoadWithRoom(
            custom,
            room1Connected: room1Connected,
            room2Connected: room2Connected,
            room3Connected: room3Connected,
            room4Connected: room4Connected,
          ),
    ];

    final roomLoadIds = <String, List<String>>{};
    for (final load in loads) {
      roomLoadIds.putIfAbsent(load.roomId, () => []).add(load.id);
    }

    final baseRooms = <RoomModel>[
      RoomModel(
        id: 'room1',
        name: 'Room 1',
        type: 'Motor Room',
        loadIds: roomLoadIds['room1'] ?? const [],
        voltageV: r1V,
        currentA: r1A,
        powerW: r1P,
        energyKwh: e1,
        connected: room1Connected,
        sensorHint: 'ZMPT101B / ACS712',
      ),
      RoomModel(
        id: 'room2',
        name: 'Room 2',
        type: 'Bedroom',
        loadIds: roomLoadIds['room2'] ?? const [],
        voltageV: r2V,
        currentA: r2A,
        powerW: r2P,
        energyKwh: e2,
        connected: room2Connected,
        sensorHint: 'ZMPT101B / ACS712',
      ),
      RoomModel(
        id: 'room3',
        name: 'Room 3',
        type: 'LED & Motor',
        loadIds: roomLoadIds['room3'] ?? const [],
        voltageV: r3V,
        currentA: r3A,
        powerW: r3P,
        energyKwh: e3,
        connected: room3Connected,
        sensorHint: 'ZMPT101B / ACS712 (Shared)',
      ),
      RoomModel(
        id: 'room4',
        name: 'Room 4',
        type: 'LED Room',
        loadIds: roomLoadIds['room4'] ?? const [],
        voltageV: r4V,
        currentA: r4A,
        powerW: r4P,
        energyKwh: e4,
        connected: room4Connected,
        sensorHint: room4Connected ? 'ADS1115 (online)' : 'ADS1115 (offline)',
      ),
    ];

    final rooms = baseRooms.map(_applyRoomOverride).toList();

    if (_disposed) return;
    _latestRooms = rooms;
    _latestLoads = loads;
    _rooms.add(rooms);
    _loads.add(loads);
    _alerts.add(_latestAlerts);
    _events.add(_latestEvents);

    final connectedRooms = rooms.where((r) => r.connected).toList();
    final totalVoltage = connectedRooms.isEmpty
        ? 0.0
        : connectedRooms.map((r) => r.voltageV).reduce((a, b) => a + b) /
            connectedRooms.length;
    final totalCurrent = connectedRooms.fold<double>(
      0,
      (sum, room) => sum + room.currentA,
    );
    final totalPower = connectedRooms.fold<double>(
      0,
      (sum, room) => sum + room.powerW,
    );
    final totalEnergy = connectedRooms.fold<double>(
      0,
      (sum, room) => sum + room.energyKwh,
    );

    final SystemStatus status = totalPower >= config.overloadW
        ? SystemStatus.overload
        : totalPower >= config.highDemandW
            ? SystemStatus.highDemand
            : SystemStatus.normal;

    _snapshot.add(
      SystemSnapshot(
        voltageV: totalVoltage,
        currentA: totalCurrent,
        powerW: totalPower,
        energyKwh: totalEnergy,
        status: status,
        demoMode: false,
        backendConnected: true,
        hardwareConnected: true,
      ),
    );
  }

  RoomModel _applyRoomOverride(RoomModel room) {
    final ov = _roomOverrides[room.id];
    if (ov == null) return room;
    return room.copyWith(name: ov.name, type: ov.type);
  }

  LoadModel _applyLoadOverride(LoadModel load) {
    final ov = _loadOverrides[load.id];
    if (ov == null) return load;
    return load.copyWith(
      name: ov.name,
      category: ov.category,
      essential: ov.essential,
      controllable: ov.controllable && load.relayChannel != null,
    );
  }

  LoadModel _syncCustomLoadWithRoom(
    LoadModel custom, {
    required bool room1Connected,
    required bool room2Connected,
    required bool room3Connected,
    required bool room4Connected,
  }) {
    final isConnected = switch (custom.roomId) {
      'room1' => room1Connected,
      'room2' => room2Connected,
      'room3' => room3Connected,
      'room4' => room4Connected,
      _ => false,
    };
    return _applyLoadOverride(
      custom.copyWith(connected: isConnected),
    );
  }

  void _emitCurrentEsp32State() {
    if (_disposed) return;
    final roomMap = <String, List<String>>{};
    final visibleLoads = _latestLoads
        .where((l) => !_deletedLoadIds.contains(l.id))
        .map(_applyLoadOverride)
        .toList();
    for (final custom in _customLoads) {
      if (!_deletedLoadIds.contains(custom.id) &&
          !visibleLoads.any((l) => l.id == custom.id)) {
        visibleLoads.add(_applyLoadOverride(custom));
      }
    }
    for (final l in visibleLoads) {
      roomMap.putIfAbsent(l.roomId, () => []).add(l.id);
    }
    final updatedRooms = _latestRooms
        .map((r) => _applyRoomOverride(
              r.copyWith(loadIds: roomMap[r.id] ?? const []),
            ))
        .toList();
    _latestLoads = visibleLoads;
    _latestRooms = updatedRooms;
    _rooms.add(updatedRooms);
    _loads.add(visibleLoads);
  }

  Duration _durationForRange(TimeRange range) => switch (range) {
        TimeRange.hour1 => const Duration(hours: 1),
        TimeRange.hour6 => const Duration(hours: 6),
        TimeRange.hour24 || TimeRange.today => const Duration(hours: 24),
        TimeRange.days7 || TimeRange.week => const Duration(days: 7),
        TimeRange.days30 || TimeRange.month => const Duration(days: 30),
      };

  Duration _bucketForRange(TimeRange range) => switch (range) {
        TimeRange.hour1 => const Duration(minutes: 5),
        TimeRange.hour6 => const Duration(minutes: 15),
        TimeRange.hour24 || TimeRange.today => const Duration(minutes: 5),
        TimeRange.days7 || TimeRange.week => const Duration(hours: 6),
        TimeRange.days30 || TimeRange.month => const Duration(days: 1),
      };

  DateTime _bucketFloor(DateTime dt, Duration size) {
    final ms = size.inMilliseconds;
    final floored = (dt.millisecondsSinceEpoch ~/ ms) * ms;
    return DateTime.fromMillisecondsSinceEpoch(floored);
  }

  List<ReadingPoint> _seriesFromLocalSamples({
    required String metric,
    required TimeRange range,
    String? roomId,
  }) {
    final cutoff = DateTime.now().subtract(_durationForRange(range));
    final filtered = _recordedSamples.where((s) {
      if (s.time.isBefore(cutoff)) return false;
      if (roomId != null && s.roomId != roomId) return false;
      return true;
    }).toList();
    if (filtered.isEmpty) return const [];

    final bucketSize = _bucketForRange(range);

    if (metric == 'energy') {
      final buckets = <DateTime, double>{};
      for (final s in filtered) {
        final b = _bucketFloor(s.time, bucketSize);
        buckets[b] = (buckets[b] ?? 0.0) + s.energyDeltaKwh;
      }
      final sorted = buckets.keys.toList()..sort();
      return sorted
          .map((t) => ReadingPoint(t, double.parse(buckets[t]!.toStringAsFixed(6))))
          .toList();
    }

    final byBucketRoom = <DateTime, Map<String, List<double>>>{};
    for (final s in filtered) {
      final b = _bucketFloor(s.time, bucketSize);
      final value = switch (metric) {
        'voltage' => s.voltageV,
        'current' => s.currentA,
        _ => s.powerW,
      };
      byBucketRoom
          .putIfAbsent(b, () => {})
          .putIfAbsent(s.roomId, () => [])
          .add(value);
    }

    final sorted = byBucketRoom.keys.toList()..sort();
    return sorted.map((t) {
      final roomAvgs = byBucketRoom[t]!
          .values
          .map((vals) => vals.reduce((a, b) => a + b) / vals.length)
          .toList();
      final agg = metric == 'voltage'
          ? roomAvgs.reduce((a, b) => a + b) / roomAvgs.length
          : roomAvgs.reduce((a, b) => a + b);
      return ReadingPoint(t, double.parse(agg.toStringAsFixed(4)));
    }).toList();
  }

  AnalyticsSummary _localAnalytics({
    required TimeRange range,
    String? roomId,
  }) {
    final cutoff = DateTime.now().subtract(_durationForRange(range));
    final filtered = _recordedSamples.where((s) {
      if (s.time.isBefore(cutoff)) return false;
      if (roomId != null && s.roomId != roomId) return false;
      return true;
    }).toList();

    if (filtered.isEmpty) {
      return AnalyticsSummary.empty(range, roomId: roomId);
    }

    final powerSeries = _seriesFromLocalSamples(
      metric: 'power',
      range: range,
      roomId: roomId,
    );
    final energySeries = _seriesFromLocalSamples(
      metric: 'energy',
      range: range,
      roomId: roomId,
    );

    final powerValues = powerSeries.map((p) => p.value).toList();
    final peakDemand = powerValues.isEmpty
        ? 0.0
        : powerValues.reduce((a, b) => a > b ? a : b);
    final avgDemand = powerValues.isEmpty
        ? 0.0
        : powerValues.reduce((a, b) => a + b) / powerValues.length;

    final roomEnergy = <String, double>{};
    final roomPowerLatest = <String, double>{};
    final roomPowerSums = <String, double>{};
    final roomPowerCounts = <String, int>{};
    for (final s in filtered) {
      roomEnergy[s.roomId] = (roomEnergy[s.roomId] ?? 0.0) + s.energyDeltaKwh;
      roomPowerLatest[s.roomId] = s.powerW;
      roomPowerSums[s.roomId] = (roomPowerSums[s.roomId] ?? 0.0) + s.powerW;
      roomPowerCounts[s.roomId] = (roomPowerCounts[s.roomId] ?? 0) + 1;
    }

    final totalEnergy = roomEnergy.values.fold<double>(0.0, (a, b) => a + b);

    final roomBreakdown = <RoomBreakdownItem>[];
    for (final r in _latestRooms) {
      if (roomId != null && r.id != roomId) continue;
      if (!roomPowerCounts.containsKey(r.id)) continue;
      roomBreakdown.add(
        RoomBreakdownItem(
          id: r.id,
          name: r.name,
          energyKwh: roomEnergy[r.id] ?? 0.0,
          powerW: roomPowerLatest[r.id] ?? 0.0,
          avgPowerW: (roomPowerSums[r.id] ?? 0.0) / roomPowerCounts[r.id]!,
          connected: r.connected,
        ),
      );
    }

    final loadBreakdown = <LoadBreakdownItem>[];
    for (final l in _latestLoads) {
      if (roomId != null && l.roomId != roomId) continue;
      if (!roomPowerCounts.containsKey(l.roomId)) continue;
      loadBreakdown.add(
        LoadBreakdownItem(
          id: l.id,
          roomId: l.roomId,
          name: l.name,
          category: l.category,
          state: l.state,
          sharedCircuit: l.sharedCircuit,
          powerW: l.powerW,
          energyKwh: l.energyKwh,
        ),
      );
    }

    return AnalyticsSummary(
      range: range,
      roomId: roomId,
      hasData: true,
      sampleCount: filtered.length,
      peakDemandW: peakDemand,
      averageDemandW: avgDemand,
      totalEnergyKwh: totalEnergy,
      energySavedKwh: null,
      baselineAvailable: false,
      powerSeries: powerSeries,
      energySeries: energySeries,
      roomBreakdown: roomBreakdown,
      loadBreakdown: loadBreakdown,
    );
  }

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
    if (_backendMode) {
      final params = <String, String>{
        'metric': metric,
        'range': range.name,
        if (roomId != null && roomId.isNotEmpty) 'room_id': roomId,
      };
      final query = Uri(queryParameters: params).query;
      final response = await api.getJson('/api/history?$query');
      if (response is! List) return const [];
      return response.whereType<Map<String, dynamic>>().map((m) {
        return ReadingPoint(_parseTime(m['time']), _number(m['value']));
      }).toList();
    }
    return _seriesFromLocalSamples(
      metric: metric,
      range: range,
      roomId: roomId,
    );
  }

  @override
  Future<AnalyticsSummary> analytics({
    required TimeRange range,
    String? roomId,
  }) async {
    if (_backendMode) {
      final params = <String, String>{
        'range': range.name,
        if (roomId != null && roomId.isNotEmpty) 'room_id': roomId,
      };
      final query = Uri(queryParameters: params).query;
      final response = await api.getJson('/api/analytics?$query');
      if (response is! Map<String, dynamic>) {
        return AnalyticsSummary.empty(range, roomId: roomId);
      }

      List<ReadingPoint> parseSeries(dynamic raw) {
        if (raw is! List) return const [];
        return raw
            .whereType<Map<String, dynamic>>()
            .map((m) => ReadingPoint(_parseTime(m['time']), _number(m['value'])))
            .toList();
      }

      final rawRooms = response['rooms'];
      final roomBreakdown = rawRooms is List
          ? rawRooms
              .whereType<Map<String, dynamic>>()
              .map(
                (m) => RoomBreakdownItem(
                  id: m['id']?.toString() ?? '',
                  name: m['name']?.toString() ?? '',
                  energyKwh: _number(m['energy_kwh']),
                  powerW: _number(m['power_w']),
                  avgPowerW: _number(m['avg_power_w']),
                  connected:
                      m['connected'] is bool ? m['connected'] as bool : false,
                ),
              )
              .toList()
          : const <RoomBreakdownItem>[];

      final rawLoads = response['loads'];
      final loadBreakdown = rawLoads is List
          ? rawLoads
              .whereType<Map<String, dynamic>>()
              .map(
                (m) => LoadBreakdownItem(
                  id: m['id']?.toString() ?? '',
                  roomId: m['room_id']?.toString() ?? '',
                  name: m['name']?.toString() ?? '',
                  category: LoadCategoryX.fromName(m['category']?.toString()),
                  state: _loadState(_relayState(m['state'])),
                  sharedCircuit: m['shared_circuit'] is bool
                      ? m['shared_circuit'] as bool
                      : false,
                  powerW: _number(m['power_w']),
                  energyKwh: _number(m['energy_kwh']),
                ),
              )
              .toList()
          : const <LoadBreakdownItem>[];

      return AnalyticsSummary(
        range: range,
        roomId: roomId,
        hasData: response['has_data'] is bool
            ? response['has_data'] as bool
            : false,
        sampleCount: (response['sample_count'] is num)
            ? (response['sample_count'] as num).toInt()
            : 0,
        peakDemandW: response['peak_demand_w'] is num
            ? (response['peak_demand_w'] as num).toDouble()
            : null,
        averageDemandW: response['average_demand_w'] is num
            ? (response['average_demand_w'] as num).toDouble()
            : null,
        totalEnergyKwh: response['total_energy_kwh'] is num
            ? (response['total_energy_kwh'] as num).toDouble()
            : null,
        energySavedKwh: response['energy_saved_kwh'] is num
            ? (response['energy_saved_kwh'] as num).toDouble()
            : null,
        baselineAvailable: response['baseline_available'] is bool
            ? response['baseline_available'] as bool
            : false,
        powerSeries: parseSeries(response['power_series']),
        energySeries: parseSeries(response['energy_series']),
        roomBreakdown: roomBreakdown,
        loadBreakdown: loadBreakdown,
      );
    }

    return _localAnalytics(range: range, roomId: roomId);
  }

  @override
  Future<CommandStatus> controlLoad(
    String loadId,
    bool turnOn,
  ) async {
    final state = turnOn ? 'on' : 'off';

    if (_backendMode) {
      await api.postJson(
        '/api/loads/${Uri.encodeComponent(loadId)}/control',
        {'state': state},
      );
      // Immediately reflect confirmed relay state without blocking on another poll.
      // Power/energy stay strictly from real sensor readings.
      final targetState = turnOn ? LoadState.on : LoadState.off;
      _latestLoads = _latestLoads
          .map((l) => l.id == loadId ? l.copyWith(state: targetState) : l)
          .toList();
      if (!_disposed) {
        _loads.add(_latestLoads);
      }
      return CommandStatus.executed;
    }

    final endpoints = <String, String>{
      'room1_motor': '/api/relay1?state=$state',
      'room2_led': '/api/relay2?state=$state',
      'room3_led': '/api/room3/led?state=$state',
      'room3_motor': '/api/room3/motor?state=$state',
      'room4_led': '/api/room4/led?state=$state',
    };

    final endpoint = endpoints[loadId];
    if (endpoint == null) {
      return CommandStatus.failed;
    }

    await api.getJson(endpoint);
    await _poll();
    return CommandStatus.executed;
  }

  @override
  Future<bool> updateRoom(
    String roomId, {
    required String name,
    required String type,
  }) async {
    if (_backendMode) {
      await api.putJson(
        '/api/rooms/${Uri.encodeComponent(roomId)}',
        {'name': name.trim(), 'type': type.trim()},
      );
      await _poll();
      return true;
    }
    _roomOverrides[roomId] = _RoomOverride(
      name: name.trim(),
      type: type.trim(),
    );
    _emitCurrentEsp32State();
    return true;
  }

  @override
  Future<LoadModel?> addLoad(
    String roomId, {
    required String name,
    required LoadCategory category,
    bool essential = false,
    bool controllable = false,
  }) async {
    if (_backendMode) {
      final response = await api.postJson(
        '/api/rooms/${Uri.encodeComponent(roomId)}/loads',
        {
          'name': name.trim(),
          'category': category.name,
          'essential': essential,
          'controllable': false,
        },
      );
      await _poll();
      if (response is Map<String, dynamic>) {
        return _parseBackendLoad(response);
      }
      return null;
    }

    final newId = '${roomId}_custom_${_customLoadSeq++}';
    final room = _latestRooms.firstWhere(
      (r) => r.id == roomId,
      orElse: () => RoomModel(id: roomId, name: roomId, type: ''),
    );
    final created = LoadModel(
      id: newId,
      roomId: roomId,
      name: name.trim(),
      category: category,
      essential: essential,
      controllable: false,
      state: LoadState.unavailable,
      powerW: 0.0,
      energyKwh: 0.0,
      relayChannel: null,
      connected: room.connected,
    );
    _customLoads.add(created);
    _emitCurrentEsp32State();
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
    if (_backendMode) {
      await api.putJson(
        '/api/loads/${Uri.encodeComponent(loadId)}',
        {
          'name': name.trim(),
          'category': category.name,
          'essential': essential,
          'controllable': controllable,
        },
      );
      await _poll();
      return true;
    }

    _loadOverrides[loadId] = _LoadOverride(
      name: name.trim(),
      category: category,
      essential: essential,
      controllable: controllable,
    );
    _emitCurrentEsp32State();
    return true;
  }

  @override
  Future<bool> deleteLoad(String loadId) async {
    if (_backendMode) {
      await api.deleteJson('/api/loads/${Uri.encodeComponent(loadId)}');
      await _poll();
      return true;
    }
    _deletedLoadIds.add(loadId);
    _customLoads.removeWhere((l) => l.id == loadId);
    _emitCurrentEsp32State();
    return true;
  }

  @override
  Future<void> markAlertRead(String alertId) async {
    if (alertId.isEmpty) return;
    await api.postJson(
      '/api/alerts/${Uri.encodeComponent(alertId)}/read',
      {},
    );
    if (_backendMode) await _poll();
  }

  @override
  Future<void> markAllRead() async {
    await api.postJson('/api/alerts/read-all', {});
    if (_backendMode) await _poll();
  }

  @override
  Future<void> refresh() => _poll();

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _snapshot.close();
    _rooms.close();
    _loads.close();
    _alerts.close();
    _events.close();
    api.dispose();
  }
}
