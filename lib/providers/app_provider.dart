
import 'dart:async';

import 'package:flutter/material.dart';

import '../core/enums/app_enums.dart';
import '../models/energy_models.dart';
import '../repositories/energy_repository.dart';

class AppProvider extends ChangeNotifier {
  final EnergyRepository repository;

  ThemePreference themePreference = ThemePreference.system;

  SystemSnapshot? snapshot;
  List<RoomModel> rooms = const [];
  List<LoadModel> loads = const [];
  List<AlertModel> alerts = const [];
  List<OptimizationEvent> optimizationEvents = const [];

  bool busy = false;
  String? error;

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  AppProvider(this.repository) {
    _subscriptions.add(
      repository.watchSnapshot().listen((value) {
        snapshot = value;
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

  Future<bool> controlLoad(LoadModel load, bool state) async {
    busy = true;
    error = null;
    notifyListeners();

    try {
      final result = await repository.controlLoad(load.id, state);

      if (result == CommandStatus.failed ||
          result == CommandStatus.timeout) {
        error = 'The command could not be completed.';
      }

      return result == CommandStatus.executed ||
          result == CommandStatus.acknowledged;
    } catch (_) {
      error = 'Unable to reach the ESP32. Check the connection.';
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
