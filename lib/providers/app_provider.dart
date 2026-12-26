import 'dart:async';

import 'package:flutter/material.dart';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../repositories/energy_repository.dart';
import '../services/api_service.dart';

class AppProvider extends ChangeNotifier {
  final EnergyRepository repository;

  ThemePreference themePreference = ThemePreference.system;

  SystemSnapshot? snapshot;
  List<RoomModel> rooms = const [];
  List<LoadModel> loads = const [];
  List<AlertModel> alerts = const [];
  List<OptimizationEvent> optimizationEvents = const [];
  DateTime? lastUpdated;

  bool busy = false;
  String? error;

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  AppProvider(this.repository) {
    _subscriptions.add(
      repository.watchSnapshot().listen((value) {
        snapshot = value;
        lastUpdated = DateTime.now();
        notifyListeners();
      }),
    );

    _subscriptions.add(
      repository.watchRooms().listen((value) {
        rooms = value;
        notifyListeners();
      }),
    );

    _subscriptions.add(
      repository.watchLoads().listen((value) {
        loads = value;
        notifyListeners();
      }),
    );

    _subscriptions.add(
      repository.watchAlerts().listen((value) {
        alerts = value;
        notifyListeners();
      }),
    );

    _subscriptions.add(
      repository.watchOptimizationEvents().listen((value) {
        optimizationEvents = value;
        notifyListeners();
      }),
    );
  }

  void setTheme(ThemePreference value) {
    themePreference = value;
    notifyListeners();
  }

  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  Future<void> refresh() async {
    try {
      await repository.refresh();
    } catch (e) {
      error = e is ApiException ? e.message : 'Unable to refresh data.';
      notifyListeners();
    }
  }

  Future<bool> controlLoad(LoadModel load, bool state) async {
    busy = true;
    error = null;
    notifyListeners();

    try {
      final result = await repository.controlLoad(load.id, state);

      if (result == CommandStatus.failed ||
          result == CommandStatus.timeout) {
        error = 'The command for ${load.name} could not be completed.';
      }

      return result == CommandStatus.executed ||
          result == CommandStatus.acknowledged;
    } on ApiException catch (e) {
      error = e.message;
      return false;
    } catch (_) {
      error = 'Unable to reach SmartFlux. Check the connection.';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> saveRoomChanges({
    required String roomId,
    required String name,
    required String type,
    required List<LoadDraft> loadDrafts,
  }) async {
    busy = true;
    error = null;
    notifyListeners();

    try {
      final roomOk = await repository.updateRoom(
        roomId,
        name: name.trim(),
        type: type.trim(),
      );
      if (!roomOk) {
        error = 'Could not save room changes.';
        return false;
      }

      for (final draft in loadDrafts) {
        if (draft.deleted) {
          if (draft.existingId != null) {
            await repository.deleteLoad(draft.existingId!);
          }
          continue;
        }
        if (draft.existingId == null) {
          await repository.addLoad(
            roomId,
            name: draft.name.trim(),
            category: draft.category,
            essential: draft.essential,
            controllable: draft.controllable,
          );
        } else {
          await repository.updateLoad(
            draft.existingId!,
            name: draft.name.trim(),
            category: draft.category,
            essential: draft.essential,
            controllable: draft.controllable,
          );
        }
      }
      return true;
    } on ApiException catch (e) {
      error = e.message;
      return false;
    } catch (_) {
      error = 'Could not save room and appliance changes.';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> markAlertRead(String id) async {
    try {
      await repository.markAlertRead(id);
    } catch (_) {
      error = 'Unable to update the alert.';
      notifyListeners();
    }
  }

  Future<void> markAllRead() async {
    try {
      await repository.markAllRead();
    } catch (_) {
      error = 'Unable to update alerts.';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }
}
