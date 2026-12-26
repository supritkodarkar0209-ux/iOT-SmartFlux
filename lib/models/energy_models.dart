import '../core/enums/app_enums.dart';

class SensorChannel {
  final String id, roomId;
  final int? voltageAdc, currentAdc, relayChannel;
  final bool connected;
  const SensorChannel({
    required this.id,
    required this.roomId,
    this.voltageAdc,
    this.currentAdc,
    this.relayChannel,
    this.connected = false,
  });
}

class LoadModel {
  final String id, roomId, name;
  final LoadCategory category;
  final bool essential, controllable;
  final LoadState state;
  final double powerW, energyKwh;
  final int? relayChannel;
  final bool connected;
  final bool sharedCircuit;

  const LoadModel({
    required this.id,
    required this.roomId,
    required this.name,
    required this.category,
    required this.essential,
    required this.controllable,
    required this.state,
    required this.powerW,
    required this.energyKwh,
    this.relayChannel,
    this.connected = true,
    this.sharedCircuit = false,
  });

  bool get isOn => state == LoadState.on;
  double get powerWatts => powerW;

  LoadModel copyWith({
    String? name,
    LoadCategory? category,
    bool? essential,
    bool? controllable,
    LoadState? state,
    double? powerW,
    double? energyKwh,
    int? relayChannel,
    bool? connected,
    bool? sharedCircuit,
  }) =>
      LoadModel(
        id: id,
        roomId: roomId,
        name: name ?? this.name,
        category: category ?? this.category,
        essential: essential ?? this.essential,
        controllable: controllable ?? this.controllable,
        state: state ?? this.state,
        powerW: powerW ?? this.powerW,
        energyKwh: energyKwh ?? this.energyKwh,
        relayChannel: relayChannel ?? this.relayChannel,
        connected: connected ?? this.connected,
        sharedCircuit: sharedCircuit ?? this.sharedCircuit,
      );
}

class RoomModel {
  final String id, name, type;
  final bool enabled;
  final List<String> loadIds;
  final double voltageV, currentA, powerW, energyKwh;
  final bool connected;
  final String? sensorHint;

  const RoomModel({
    required this.id,
    required this.name,
    required this.type,
    this.enabled = true,
    this.loadIds = const [],
    this.voltageV = 0,
    this.currentA = 0,
    this.powerW = 0,
    this.energyKwh = 0,
    this.connected = true,
    this.sensorHint,
  });

  RoomModel copyWith({
    String? name,
    String? type,
    bool? enabled,
    List<String>? loadIds,
    double? voltageV,
    double? currentA,
    double? powerW,
    double? energyKwh,
    bool? connected,
    String? sensorHint,
  }) =>
      RoomModel(
        id: id,
        name: name ?? this.name,
        type: type ?? this.type,
        enabled: enabled ?? this.enabled,
        loadIds: loadIds ?? this.loadIds,
        voltageV: voltageV ?? this.voltageV,
        currentA: currentA ?? this.currentA,
        powerW: powerW ?? this.powerW,
        energyKwh: energyKwh ?? this.energyKwh,
        connected: connected ?? this.connected,
        sensorHint: sensorHint ?? this.sensorHint,
      );
}

class ReadingPoint {
  final DateTime time;
  final double value;
  const ReadingPoint(this.time, this.value);
}

class RoomBreakdownItem {
  final String id;
  final String name;
  final double energyKwh;
  final double powerW;
  final double avgPowerW;
  final bool connected;

  const RoomBreakdownItem({
    required this.id,
    required this.name,
    required this.energyKwh,
    required this.powerW,
    required this.avgPowerW,
    required this.connected,
  });
}

class LoadBreakdownItem {
  final String id;
  final String roomId;
  final String name;
  final LoadCategory category;
  final LoadState state;
  final bool sharedCircuit;
  final double powerW;
  final double energyKwh;

  const LoadBreakdownItem({
    required this.id,
    required this.roomId,
    required this.name,
    required this.category,
    required this.state,
    required this.sharedCircuit,
    required this.powerW,
    required this.energyKwh,
  });
}

class AnalyticsSummary {
  final TimeRange range;
  final String? roomId;
  final bool hasData;
  final int sampleCount;
  final double? peakDemandW;
  final double? averageDemandW;
  final double? totalEnergyKwh;
  final double? energySavedKwh;
  final bool baselineAvailable;
  final List<ReadingPoint> powerSeries;
  final List<ReadingPoint> energySeries;
  final List<RoomBreakdownItem> roomBreakdown;
  final List<LoadBreakdownItem> loadBreakdown;

  const AnalyticsSummary({
    required this.range,
    this.roomId,
    required this.hasData,
    required this.sampleCount,
    this.peakDemandW,
    this.averageDemandW,
    this.totalEnergyKwh,
    this.energySavedKwh,
    this.baselineAvailable = false,
    this.powerSeries = const [],
    this.energySeries = const [],
    this.roomBreakdown = const [],
    this.loadBreakdown = const [],
  });

  factory AnalyticsSummary.empty(TimeRange range, {String? roomId}) =>
      AnalyticsSummary(
        range: range,
        roomId: roomId,
        hasData: false,
        sampleCount: 0,
        baselineAvailable: false,
      );
}

class LoadDraft {
  final String? existingId;
  final String name;
  final LoadCategory category;
  final bool essential;
  final bool controllable;
  final int? relayChannel;
  final bool deleted;

  const LoadDraft({
    this.existingId,
    required this.name,
    required this.category,
    this.essential = false,
    this.controllable = false,
    this.relayChannel,
    this.deleted = false,
  });
}

class AlertModel {
  final String id, title, description;
  final AlertSeverity severity;
  final DateTime timestamp;
  final String? roomId, loadId;
  final bool read;
  const AlertModel({
    required this.id,
    required this.title,
    required this.description,
    required this.severity,
    required this.timestamp,
    this.roomId,
    this.loadId,
    this.read = false,
  });
  AlertModel copyWith({bool? read}) => AlertModel(
        id: id,
        title: title,
        description: description,
        severity: severity,
        timestamp: timestamp,
        roomId: roomId,
        loadId: loadId,
        read: read ?? this.read,
      );
}

class OptimizationEvent {
  final String id, reason, action;
  final DateTime timestamp;
  final double demandBeforeW, demandAfterW;
  final String? loadId;
  const OptimizationEvent({
    required this.id,
    required this.reason,
    required this.action,
    required this.timestamp,
    required this.demandBeforeW,
    required this.demandAfterW,
    this.loadId,
  });
}

class SystemSnapshot {
  final double voltageV, currentA, powerW, energyKwh;
  final SystemStatus status;
  final bool demoMode, backendConnected;
  final bool? hardwareConnected;
  const SystemSnapshot({
    required this.voltageV,
    required this.currentA,
    required this.powerW,
    required this.energyKwh,
    required this.status,
    required this.demoMode,
    required this.backendConnected,
    this.hardwareConnected,
  });
}

class AppConfig {
  final double highDemandW, overloadW;
  const AppConfig({this.highDemandW = 1800, this.overloadW = 2400});
}
