import 'package:flutter/material.dart';
import 'app/app.dart';
import 'providers/app_provider.dart';
import 'repositories/api_energy_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  const apiBaseUrl = String.fromEnvironment(
    'SMARTFLUX_API_URL',
    defaultValue: 'http://192.168.238.144',
  );

  final repository = ApiEnergyRepository(
    baseUrl: apiBaseUrl,
  );

  runApp(
    SmartFluxApp(
      provider: AppProvider(repository),
    ),
  );
}