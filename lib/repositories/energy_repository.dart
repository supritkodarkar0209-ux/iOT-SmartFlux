import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';

abstract class EnergyRepository {
  Stream<SystemSnapshot> watchSnapshot();
  Stream<List<RoomModel>> watchRooms();
  Stream<List<LoadModel>> watchLoads();
  Stream<List<AlertModel>> watchAlerts();
  Stream<List<OptimizationEvent>> watchOptimizationEvents();
  Future<List<ReadingPoint>> history({
    required String metric,
    required TimeRange range,
    String? roomId,
  });
  Future<AnalyticsSummary> analytics({
    required TimeRange range,
    String? roomId,
  });
  Future<CommandStatus> controlLoad(String loadId, bool turnOn);
  Future<bool> updateRoom(
    String roomId, {
    required String name,
    required String type,
  });
  Future<LoadModel?> addLoad(
    String roomId, {
    required String name,
    required LoadCategory category,
    bool essential = false,
    bool controllable = false,
  });
  Future<bool> updateLoad(
    String loadId, {
    required String name,
    required LoadCategory category,
    required bool essential,
    required bool controllable,
  });
  Future<bool> deleteLoad(String loadId);
  Future<void> markAlertRead(String alertId);
  Future<void> markAllRead();
  Future<void> refresh();
  AppConfig get config;

  /// Indicates whether edits are persisted to the backend database.
  bool get persistsToBackend => true;
}
