import 'package:flutter/widgets.dart';

import '../../features/friends/services/friend_service.dart';
import '../../features/integracoes/services/integracao_service.dart';
import '../../features/radar/services/radar_service.dart';
import '../../features/trajeto/services/trajeto_native.dart';
import '../../features/trajeto/services/trajeto_service.dart';
import '../../features/viagem/services/places_service.dart';
import '../../features/viagem/services/viagem_service.dart';
import '../location/location_service.dart';
import '../location/sharing_coordinator.dart';
import '../push/push_service.dart';

/// Disponibiliza os serviços compartilhados para a árvore de widgets,
/// sem depender de libs de state management.
class AppScope extends InheritedWidget {
  const AppScope({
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
    required super.child,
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

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope não encontrado na árvore de widgets.');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      radarService != oldWidget.radarService ||
      friendService != oldWidget.friendService ||
      integracaoService != oldWidget.integracaoService ||
      trajetoService != oldWidget.trajetoService ||
      trajetoNative != oldWidget.trajetoNative ||
      viagemService != oldWidget.viagemService ||
      placesService != oldWidget.placesService ||
      sharingCoordinator != oldWidget.sharingCoordinator ||
      locationService != oldWidget.locationService ||
      pushService != oldWidget.pushService;
}
