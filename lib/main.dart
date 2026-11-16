import 'package:flutter/material.dart';
import 'app/app.dart';
import 'providers/app_provider.dart';
import 'repositories/api_energy_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final repository = ApiEnergyRepository(
    baseUrl: 'http://10.181.31.144',
  );

  runApp(
    SmartFluxApp(
      provider: AppProvider(repository),
    ),
  );
}