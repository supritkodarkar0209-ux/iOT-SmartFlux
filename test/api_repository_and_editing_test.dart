import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smartflux/core/enums/app_enums.dart';
import 'package:smartflux/core/theme/app_theme.dart';
import 'package:smartflux/models/energy_models.dart';
import 'package:smartflux/providers/app_provider.dart';
import 'package:smartflux/repositories/api_energy_repository.dart';
import 'package:smartflux/screens/analytics/analytics_screen.dart';
import 'package:smartflux/screens/dashboard/dashboard_screen.dart';
import 'package:smartflux/screens/loads/loads_screen.dart';
import 'package:smartflux/services/api_service.dart';

ApiEnergyRepository _esp32MockRepo({
  required List<Map<String, dynamic>> statusSequence,
  List<String>? calledPaths,
  bool failControl = false,
}) {
  int pollIndex = 0;
  final client = MockClient((req) async {
    calledPaths?.add('${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}');
    if (req.url.path == '/api/status') {
      final data = statusSequence[pollIndex.clamp(0, statusSequence.length - 1)];
      if (pollIndex < statusSequence.length - 1) pollIndex++;
      return http.Response(jsonEncode(data), 200);
    }
    if (req.url.path.startsWith('/api/relay') ||
        req.url.path.startsWith('/api/room')) {
      if (failControl) {
        return http.Response(jsonEncode({'error': 'ESP32 busy'}), 500);
      }
      return http.Response(jsonEncode({'status': 'ok'}), 200);
    }
    return http.Response(jsonEncode({'error': 'Not found'}), 404);
  });

  return ApiEnergyRepository(
    baseUrl: 'http://esp32.local',
    apiService: ApiService('http://esp32.local', client: client),
    autoPoll: false,
  );
}

ApiEnergyRepository _backendMockRepo({
  required List<Map<String, dynamic>> rooms,
  required List<Map<String, dynamic>> loads,
  Map<String, dynamic>? analyticsPayload,
  List<String>? calledPaths,
  bool failControl = false,
}) {
  final client = MockClient((req) async {
    calledPaths?.add('${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}');
    if (req.method == 'GET' && req.url.path == '/api/status') {
      return http.Response(
        jsonEncode({
          'status': 'online',
          'mode': 'backend',
          'system_status': 'normal',
          'voltage_v': 230.0,
          'current_a': 2.0,
          'power_w': 460.0,
          'energy_kwh': 0.5,
          'rooms': rooms,
          'loads': loads,
          'alerts': [],
          'optimization_events': [],
        }),
        200,
      );
    }
    if (req.method == 'PUT' && req.url.path.startsWith('/api/rooms/')) {
      final id = req.url.pathSegments.last;
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final idx = rooms.indexWhere((r) => r['id'] == id);
      if (idx < 0) return http.Response(jsonEncode({'error': 'not found'}), 404);
      rooms[idx] = {
        ...rooms[idx],
        'name': body['name'],
        'type': body['type'] ?? rooms[idx]['type'],
      };
      return http.Response(jsonEncode(rooms[idx]), 200);
    }
    if (req.method == 'POST' &&
        req.url.path.startsWith('/api/rooms/') &&
        req.url.path.endsWith('/loads')) {
      final roomId = req.url.pathSegments[2];
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final newLoad = {
        'id': 'load-new-1',
        'room_id': roomId,
        'name': body['name'],
        'category': body['category'],
        'essential': body['essential'] ?? false,
        'controllable': false,
        'relay_channel': null,
        'state': 'unavailable',
        'connected': false,
        'shared_circuit': false,
        'power_w': 0.0,
        'energy_kwh': 0.0,
      };
      loads.add(newLoad);
      final rIdx = rooms.indexWhere((r) => r['id'] == roomId);
      if (rIdx >= 0) {
        final ids = List<String>.from(rooms[rIdx]['load_ids'] as List);
        ids.add(newLoad['id'] as String);
        rooms[rIdx] = {...rooms[rIdx], 'load_ids': ids};
      }
      return http.Response(jsonEncode(newLoad), 201);
    }
    if (req.method == 'PUT' && req.url.path.startsWith('/api/loads/')) {
      final id = req.url.pathSegments.last;
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final idx = loads.indexWhere((l) => l['id'] == id);
      if (idx < 0) return http.Response(jsonEncode({'error': 'not found'}), 404);
      loads[idx] = {...loads[idx], ...body};
      return http.Response(jsonEncode(loads[idx]), 200);
    }
    if (req.method == 'DELETE' && req.url.path.startsWith('/api/loads/')) {
      final id = req.url.pathSegments.last;
      loads.removeWhere((l) => l['id'] == id);
      for (var i = 0; i < rooms.length; i++) {
        final ids = List<String>.from(rooms[i]['load_ids'] as List)
          ..remove(id);
        rooms[i] = {...rooms[i], 'load_ids': ids};
      }
      return http.Response(jsonEncode({'status': 'deleted'}), 200);
    }
    if (req.method == 'POST' && req.url.path.endsWith('/control')) {
      if (failControl) {
        return http.Response(jsonEncode({'error': 'Relay offline'}), 502);
      }
      final id = req.url.pathSegments[2];
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final idx = loads.indexWhere((l) => l['id'] == id);
      if (idx >= 0) {
        // Intentionally do NOT change power_w when toggling relay.
        loads[idx] = {...loads[idx], 'state': body['state']};
      }
      return http.Response(
        jsonEncode({'status': 'acknowledged', 'command_id': 'cmd-1'}),
        202,
      );
    }
    if (req.method == 'GET' && req.url.path == '/api/analytics') {
      return http.Response(
        jsonEncode(
          analyticsPayload ??
              {
                'range': req.url.queryParameters['range'] ?? 'today',
                'room_id': req.url.queryParameters['room_id'],
                'has_data': false,
                'sample_count': 0,
                'peak_demand_w': null,
                'average_demand_w': null,
                'total_energy_kwh': null,
                'energy_saved_kwh': null,
                'baseline_available': false,
                'power_series': [],
                'energy_series': [],
                'rooms': [],
                'loads': [],
              },
        ),
        200,
      );
    }
    return http.Response(jsonEncode({'error': 'Not found'}), 404);
  });

  return ApiEnergyRepository(
    baseUrl: 'http://localhost:5000',
    apiService: ApiService('http://localhost:5000', client: client),
    autoPoll: false,
  );
}

void main() {
  test('ESP32 mode records real polled readings without fake energy saved', () async {
    final repo = _esp32MockRepo(
      statusSequence: [
        {
          'status': 'online',
          'room1Voltage': 230.0,
          'room1Current': 1.0,
          'room1Relay': 'on',
          'room2Voltage': 230.0,
          'room2Current': 0.5,
          'room2Relay': 'on',
          'room3Voltage': 230.0,
          'room3Current': 0.0,
          'room3LedRelay': 'off',
          'room3MotorRelay': 'off',
          'room4Voltage': 0.0,
          'room4Current': 0.0,
          'room4LedRelay': 'off',
          'ads1115': 'online',
        },
      ],
    );

    // Before any reading arrives: empty state with no fake values.
    final empty = await repo.analytics(range: TimeRange.today);
    expect(empty.hasData, isFalse);
    expect(empty.peakDemandW, isNull);
    expect(empty.energySavedKwh, isNull);

    await repo.refresh();
    final afterPoll = await repo.analytics(range: TimeRange.today);
    expect(afterPoll.hasData, isTrue);
    expect(afterPoll.peakDemandW, closeTo(345.0, 0.1));
    expect(afterPoll.averageDemandW, closeTo(345.0, 0.1));
    expect(afterPoll.baselineAvailable, isFalse);
    expect(afterPoll.energySavedKwh, isNull);

    // Room 3 loads should be transparently marked as sharedCircuit.
    final loadsFuture = repo.watchLoads().first;
    await repo.refresh();
    final loads = await loadsFuture;
    expect(loads.firstWhere((l) => l.id == 'room3_led').sharedCircuit, isTrue);
    expect(loads.firstWhere((l) => l.id == 'room3_motor').sharedCircuit, isTrue);

    repo.dispose();
  });

  test('Editing all 4 rooms preserves sensor IDs across polls in ESP32 mode', () async {
    final repo = _esp32MockRepo(
      statusSequence: [
        {
          'status': 'online',
          'room1Voltage': 229.5,
          'room1Current': 0.5,
          'room1Relay': 'off',
          'room2Voltage': 230.0,
          'room2Current': 0.0,
          'room2Relay': 'off',
          'room3Voltage': 230.0,
          'room3Current': 0.0,
          'room3LedRelay': 'off',
          'room3MotorRelay': 'off',
          'ads1115': 'offline',
        },
      ],
    );
    await repo.refresh();

    await repo.updateRoom('room1', name: 'Pump Area', type: 'Motor');
    await repo.updateRoom('room2', name: 'Study', type: 'LED');
    await repo.updateRoom('room3', name: 'Hall', type: 'LED + Motor');
    await repo.updateRoom('room4', name: 'Guest Room', type: 'Spare');

    final added = await repo.addLoad(
      'room4',
      name: 'Ceiling Fan',
      category: LoadCategory.fan,
    );
    expect(added, isNotNull);

    final roomsFuture = repo.watchRooms().first;
    await repo.refresh();
    final rooms = await roomsFuture;

    expect(rooms.firstWhere((r) => r.id == 'room1').name, 'Pump Area');
    expect(rooms.firstWhere((r) => r.id == 'room2').name, 'Study');
    expect(rooms.firstWhere((r) => r.id == 'room3').name, 'Hall');
    expect(rooms.firstWhere((r) => r.id == 'room4').name, 'Guest Room');
    expect(rooms.firstWhere((r) => r.id == 'room4').loadIds, contains(added!.id));

    repo.dispose();
  });

  test('Backend mode persists room/load edits and does not assume power when ON', () async {
    final calls = <String>[];
    final rooms = <Map<String, dynamic>>[
      {
        'id': 'room-1',
        'name': 'Room 1',
        'type': 'Motor',
        'enabled': true,
        'connected': true,
        'load_ids': ['load-motor-1'],
        'voltage_v': 230.0,
        'current_a': 0.0,
        'power_w': 0.0,
        'energy_kwh': 0.0,
      },
      {
        'id': 'room-4',
        'name': 'Room 4',
        'type': 'Reserved',
        'enabled': true,
        'connected': false,
        'load_ids': [],
        'voltage_v': 0.0,
        'current_a': 0.0,
        'power_w': 0.0,
        'energy_kwh': 0.0,
      },
    ];
    final loads = <Map<String, dynamic>>[
      {
        'id': 'load-motor-1',
        'room_id': 'room-1',
        'name': 'Motor',
        'category': 'motor',
        'essential': false,
        'controllable': true,
        'relay_channel': 1,
        'state': 'off',
        'connected': true,
        'shared_circuit': false,
        'power_w': 0.0,
        'energy_kwh': 0.0,
      },
    ];

    final repo = _backendMockRepo(
      rooms: rooms,
      loads: loads,
      calledPaths: calls,
    );
    await repo.refresh();
    expect(repo.persistsToBackend, isTrue);

    final provider = AppProvider(repo);
    final saved = await provider.saveRoomChanges(
      roomId: 'room-4',
      name: 'Balcony',
      type: 'Fan & Light',
      loadDrafts: const [
        LoadDraft(name: 'Fan', category: LoadCategory.fan),
      ],
    );
    expect(saved, isTrue);
    expect(calls.any((c) => c.startsWith('PUT /api/rooms/room-4')), isTrue);
    expect(calls.any((c) => c.startsWith('POST /api/rooms/room-4/loads')), isTrue);

    // Toggle load ON and verify power stays 0.0 W (no fake assumption).
    await Future<void>.delayed(Duration.zero);
    final motor = provider.loads.firstWhere((l) => l.id == 'load-motor-1');
    final cmdOk = await provider.controlLoad(motor, true);
    expect(cmdOk, isTrue);
    await Future<void>.delayed(Duration.zero);
    final motorAfter = provider.loads.firstWhere((l) => l.id == 'load-motor-1');
    expect(motorAfter.state, LoadState.on);
    expect(motorAfter.powerW, 0.0);

    provider.dispose();
    repo.dispose();
  });

  testWidgets('Room edit dialog, Loads, and Analytics render cleanly with real data', (tester) async {
    final now = DateTime.now();
    final rooms = <Map<String, dynamic>>[
      {
        'id': 'room-1',
        'name': 'Room 1',
        'type': 'Motor area',
        'enabled': true,
        'connected': true,
        'load_ids': ['load-motor-1'],
        'voltage_v': 230.0,
        'current_a': 1.0,
        'power_w': 230.0,
        'energy_kwh': 0.25,
      },
      {
        'id': 'room-4',
        'name': 'Room 4',
        'type': 'Reserved',
        'enabled': true,
        'connected': false,
        'load_ids': [],
        'voltage_v': 0.0,
        'current_a': 0.0,
        'power_w': 0.0,
        'energy_kwh': 0.0,
      },
    ];
    final loads = <Map<String, dynamic>>[
      {
        'id': 'load-motor-1',
        'room_id': 'room-1',
        'name': 'Motor',
        'category': 'motor',
        'essential': false,
        'controllable': true,
        'relay_channel': 1,
        'state': 'on',
        'connected': true,
        'shared_circuit': false,
        'power_w': 230.0,
        'energy_kwh': 0.25,
      },
    ];

    final repo = _backendMockRepo(
      rooms: rooms,
      loads: loads,
      analyticsPayload: {
        'range': 'today',
        'room_id': null,
        'has_data': true,
        'sample_count': 2,
        'peak_demand_w': 230.0,
        'average_demand_w': 180.0,
        'total_energy_kwh': 0.25,
        'energy_saved_kwh': null,
        'baseline_available': false,
        'power_series': [
          {'time': now.subtract(const Duration(hours: 2)).toIso8601String(), 'value': 130.0},
          {'time': now.subtract(const Duration(hours: 1)).toIso8601String(), 'value': 230.0},
        ],
        'energy_series': [
          {'time': now.subtract(const Duration(hours: 2)).toIso8601String(), 'value': 0.10},
          {'time': now.subtract(const Duration(hours: 1)).toIso8601String(), 'value': 0.15},
        ],
        'rooms': [
          {
            'id': 'room-1',
            'name': 'Room 1',
            'energy_kwh': 0.25,
            'power_w': 230.0,
            'avg_power_w': 180.0,
            'connected': true,
          },
        ],
        'loads': [
          {
            'id': 'load-motor-1',
            'room_id': 'room-1',
            'name': 'Motor',
            'category': 'motor',
            'state': 'on',
            'shared_circuit': false,
            'power_w': 230.0,
            'energy_kwh': 0.25,
          },
        ],
      },
    );

    final provider = AppProvider(repo);
    await tester.runAsync(() async {
      await provider.refresh();
      await Future<void>.delayed(Duration.zero);
    });

    // Test Dashboard & RoomCard menu
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: provider,
            builder: (_, __) => DashboardScreen(provider: provider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Room 1'), findsOneWidget);
    expect(find.byTooltip('Room options'), findsWidgets);

    // Open room edit dialog via three-dot menu and verify Save/Cancel flow.
    await tester.tap(find.byTooltip('Room options').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit room & appliances'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Room & Appliances'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Room 1'), 'Workshop');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Workshop'), findsOneWidget);

    // Test LoadsScreen
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: provider,
            builder: (_, __) => LoadsScreen(provider: provider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Motor'), findsOneWidget);
    expect(find.text('No appliances added to Room 4.'), findsOneWidget);

    // Test AnalyticsScreen across filters & chart types
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: AnimatedBuilder(
            animation: provider,
            builder: (_, __) => AnalyticsScreen(provider: provider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('230 W'), findsOneWidget);
    expect(find.text('180 W'), findsOneWidget);
    expect(find.text('0.2500 kWh'), findsOneWidget);
    expect(find.text('No baseline available'), findsOneWidget);

    await tester.tap(find.text('Bar'));
    await tester.pumpAndSettle();
    expect(find.text('Recorded Energy Consumption (kWh)'), findsOneWidget);

    await tester.tap(find.text('Donut'));
    await tester.pumpAndSettle();
    expect(find.text('Recorded Power Share (W)'), findsOneWidget);

    await tester.tap(find.text('7 Days'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('30 Days'));
    await tester.pumpAndSettle();

    provider.dispose();
    repo.dispose();
  });
}
