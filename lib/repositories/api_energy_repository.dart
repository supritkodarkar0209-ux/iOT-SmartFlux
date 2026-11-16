import 'dart:async';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../services/api_service.dart';
import 'energy_repository.dart';

class ApiEnergyRepository implements EnergyRepository {
  final ApiService api;

  @override
  final AppConfig config;

  Timer? _timer;
  bool _isPolling = false;
  bool _disposed = false;

  final Map<String, double> _roomEnergy = {
    'room1': 0,
    'room2': 0,
    'room3': 0,
    'room4': 0,
  };

  final Map<String, double> _lastPower = {};
  final Map<String, DateTime> _lastUpdate = {};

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
  }) : api = ApiService(baseUrl) {
    _poll();

    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _poll(),
    );
  }

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  bool? _relayState(dynamic value) {
    if (value == null) return null;

    if (value is bool) return value;

    if (value is num) {
      return value != 0;
    }

    final text = value.toString().toLowerCase().trim();

    if (['on', 'true', '1', 'high'].contains(text)) {
      return true;
    }

    if (['off', 'false', '0', 'low'].contains(text)) {
      return false;
    }

    return null;
  }

  LoadState _loadState(bool? value) {
    if (value == null) return LoadState.unavailable;
    return value ? LoadState.on : LoadState.off;
  }

  double _calculateEnergy(
    String roomId,
    double power,
    DateTime now,
  ) {
    final previousTime = _lastUpdate[roomId];
    final previousPower = _lastPower[roomId];

    if (previousTime != null && previousPower != null) {
      final elapsedHours =
          now.difference(previousTime).inMicroseconds /
              Duration.microsecondsPerHour;

      if (elapsedHours > 0 && elapsedHours < 1) {
        _roomEnergy[roomId] =
            (_roomEnergy[roomId] ?? 0) +
                ((previousPower + power) / 2) *
                    elapsedHours /
                    1000;
      }
    }

    _lastUpdate[roomId] = now;
    _lastPower[roomId] = power;

    return _roomEnergy[roomId] ?? 0;
  }

  bool _ads1115Online(Map<String, dynamic> data) {
    final value = data['ads1115'];

    if (value == null) {
      return data.containsKey('room4Voltage') &&
          data.containsKey('room4Current');
    }

    if (value is bool) return value;

    final text = value.toString().toLowerCase();

    return text == 'online' ||
        text == 'true' ||
        text == '1';
  }

  Future<void> _poll() async {
    if (_isPolling || _disposed) return;

    _isPolling = true;

    try {
      final response = await api.getJson('/api/status');

      if (response is! Map<String, dynamic> ||
          response['status'] != 'online') {
        throw const ApiException(
          'ESP32 is offline or returned an invalid response.',
        );
      }

      final now = DateTime.now();

      // Room 1
      final r1V = _number(response['room1Voltage']);
      final r1A = _number(response['room1Current']);
      final r1P = r1V * r1A;

      // Room 2
      final r2V = _number(response['room2Voltage']);
      final r2A = _number(response['room2Current']);
      final r2P = r2V * r2A;

      // Room 3: current sensor measures combined LED + motor load.
      final r3V = _number(response['room3Voltage']);
      final r3A = _number(response['room3Current']);
      final r3P = r3V * r3A;

      // Room 4: ADS1115 readings.
      final r4V = _number(response['room4Voltage']);
      final r4A = _number(response['room4Current']);
      final r4P = r4V * r4A;

      final room1Connected =
          response.containsKey('room1Voltage') &&
          response.containsKey('room1Current');

      final room2Connected =
          response.containsKey('room2Voltage') &&
          response.containsKey('room2Current');

      final room3Connected =
          response.containsKey('room3Voltage') &&
          response.containsKey('room3Current');

      final room4Connected = _ads1115Online(response);

      final e1 = _calculateEnergy('room1', r1P, now);
      final e2 = _calculateEnergy('room2', r2P, now);
      final e3 = _calculateEnergy('room3', r3P, now);
      final e4 = _calculateEnergy('room4', r4P, now);

      final rooms = <RoomModel>[
        RoomModel(
          id: 'room1',
          name: 'Room 1',
          type: 'Motor Room',
          loadIds: const ['room1_motor'],
          voltageV: r1V,
          currentA: r1A,
          powerW: r1P,
          energyKwh: e1,
          connected: room1Connected,
        ),
        RoomModel(
          id: 'room2',
          name: 'Room 2',
          type: 'Bedroom',
          loadIds: const ['room2_led'],
          voltageV: r2V,
          currentA: r2A,
          powerW: r2P,
          energyKwh: e2,
          connected: room2Connected,
        ),
        RoomModel(
          id: 'room3',
          name: 'Room 3',
          type: 'LED & Motor',
          loadIds: const ['room3_led', 'room3_motor'],
          voltageV: r3V,
          currentA: r3A,
          powerW: r3P,
          energyKwh: e3,
          connected: room3Connected,
        ),
        RoomModel(
          id: 'room4',
          name: 'Room 4',
          type: 'LED Room',
          loadIds: const ['room4_led'],
          voltageV: r4V,
          currentA: r4A,
          powerW: r4P,
          energyKwh: e4,
          connected: room4Connected,
        ),
      ];

      final loads = <LoadModel>[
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
        ),
        LoadModel(
          id: 'room4_led',
          roomId: 'room4',
          name: 'Room 4 LED',
          category: LoadCategory.lighting,
          essential: true,
          controllable: room4Connected,
          state: _loadState(_relayState(response['room4LedRelay'])),
          powerW: r4P,
          energyKwh: e4,
          relayChannel: 5,
          connected: room4Connected,
        ),
      ];

      if (_disposed) return;

      _rooms.add(rooms);
      _loads.add(loads);

      final connectedRooms = rooms.where((r) => r.connected).toList();

      final totalVoltage = connectedRooms.isEmpty
          ? 0.0
          : connectedRooms
                  .map((r) => r.voltageV)
                  .reduce((a, b) => a + b) /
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

      _snapshot.add(
        SystemSnapshot(
          voltageV: totalVoltage,
          currentA: totalCurrent,
          powerW: totalPower,
          energyKwh: totalEnergy,
          status: SystemStatus.normal,
          demoMode: false,
          backendConnected: true,
        ),
      );

      print(
        'SMARTFLUX: '
        'R1=${r1V.toStringAsFixed(1)}V/${r1A.toStringAsFixed(2)}A, '
        'R2=${r2V.toStringAsFixed(1)}V/${r2A.toStringAsFixed(2)}A, '
        'R3=${r3V.toStringAsFixed(1)}V/${r3A.toStringAsFixed(2)}A, '
        'R4=${r4V.toStringAsFixed(1)}V/${r4A.toStringAsFixed(2)}A',
      );
    } catch (e) {
      if (_disposed) return;

      print('SmartFlux API error: $e');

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

  @override
  Stream<SystemSnapshot> watchSnapshot() => _snapshot.stream;

  @override
  Stream<List<RoomModel>> watchRooms() => _rooms.stream;

  @override
  Stream<List<LoadModel>> watchLoads() => _loads.stream;

  @override
  Stream<List<AlertModel>> watchAlerts() => _alerts.stream;

  @override
  Stream<List<OptimizationEvent>> watchOptimizationEvents() =>
      _events.stream;

  @override
  Future<List<ReadingPoint>> history({
    required String metric,
    required TimeRange range,
    String? roomId,
  }) async {
    return const <ReadingPoint>[];
  }

  @override
  Future<CommandStatus> controlLoad(
    String loadId,
    bool turnOn,
  ) async {
    final state = turnOn ? 'on' : 'off';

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

    try {
      await api.getJson(endpoint);

      // Refresh readings and relay states after sending the command.
      await _poll();

      return CommandStatus.executed;
    } catch (e) {
      print('SmartFlux relay command failed: $e');
      return CommandStatus.failed;
    }
  }

  @override
  Future<void> markAlertRead(String alertId) async {
    if (alertId.isEmpty) return;

    await api.postJson(
      '/api/alerts/${Uri.encodeComponent(alertId)}/read',
      {},
    );
  }

  @override
  Future<void> markAllRead() async {
    await api.postJson('/api/alerts/read-all', {});
  }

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