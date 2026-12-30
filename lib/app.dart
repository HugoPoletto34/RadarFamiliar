import 'package:flutter/material.dart';

import 'core/config/env.dart';
import 'core/di/app_scope.dart';
import 'core/location/location_service.dart';
import 'core/location/sharing_coordinator.dart';
import 'core/push/push_service.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/screens/auth_gate.dart';
import 'features/friends/services/friend_service.dart';
import 'features/integracoes/services/integracao_service.dart';
import 'features/radar/services/radar_service.dart';
import 'features/trajeto/services/trajeto_native.dart';
import 'features/trajeto/services/trajeto_service.dart';
import 'features/viagem/services/places_service.dart';
import 'features/viagem/services/viagem_service.dart';

/// Widget raiz da aplicação.
class RadarFamiliarApp extends StatelessWidget {
  const RadarFamiliarApp({
    super.key,
    required this.radarService,
    required this.friendService,
    required this.integracaoService,
    required this.trajetoService,
    required this.trajetoNative,
    required this.viagemService,
    required this.placesService,
    required this.sharingCoordinator,
    required this.locationService,
    this.pushService,
  });

  final RadarService radarService;
  final FriendService friendService;
  final IntegracaoService integracaoService;
  final TrajetoService trajetoService;
  final TrajetoNative trajetoNative;
  final ViagemService viagemService;
  final PlacesService placesService;
  final SharingCoordinator sharingCoordinator;
  final LocationService locationService;
  final PushService? pushService;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      radarService: radarService,
      friendService: friendService,
      integracaoService: integracaoService,
      trajetoService: trajetoService,
      trajetoNative: trajetoNative,
      viagemService: viagemService,
      placesService: placesService,
      sharingCoordinator: sharingCoordinator,
      locationService: locationService,
      pushService: pushService,
      child: MaterialApp(
        title: 'Pino',
        debugShowCheckedModeBanner: !Env.isProd,
        theme: AppTheme.light,
        home: const AuthGate(),
      ),
    );
  }
}
