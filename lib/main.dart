import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config/env.dart';
import 'core/config/missing_config_app.dart';
import 'core/location/location_service.dart';
import 'core/location/sharing_coordinator.dart';
import 'core/push/push_bootstrap.dart';
import 'core/push/push_service.dart';
import 'core/supabase/supabase_bootstrap.dart';
import 'features/friends/services/friend_service.dart';
import 'features/integracoes/services/integracao_service.dart';
import 'features/radar/services/radar_service.dart';
import 'features/trajeto/services/trajeto_native.dart';
import 'features/trajeto/services/trajeto_service.dart';
import 'features/viagem/services/places_service.dart';
import 'features/viagem/services/viagem_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Env.hasSupabase) {
    runApp(const MissingConfigApp());
    return;
  }
  await initSupabase();
  final pushOn = await initPush();

  final client = Supabase.instance.client;
  final push = pushOn ? PushService(client) : null;
  if (push != null) await push.start();
  final location = LocationService();
  final radar = RadarService(client);
  final trajeto = TrajetoService(client);
  final native = TrajetoNative();
  final viagem = ViagemService(client);
  final places = PlacesService(client);
  final coordinator = SharingCoordinator(
    radarService: radar,
    trajetoService: trajeto,
    viagemService: viagem,
    locationService: location,
    native: native,
    client: client,
  );
  runApp(
    RadarFamiliarApp(
      radarService: radar,
      friendService: FriendService(client),
      integracaoService: IntegracaoService(client),
      trajetoService: trajeto,
      trajetoNative: native,
      viagemService: viagem,
      placesService: places,
      sharingCoordinator: coordinator,
      locationService: location,
      pushService: push,
    ),
  );
}
