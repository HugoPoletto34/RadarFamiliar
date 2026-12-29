import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/radar/services/radar_service.dart';
import '../../features/trajeto/models/commute_models.dart';
import '../../features/trajeto/services/trajeto_native.dart';
import '../../features/trajeto/services/trajeto_service.dart';
import '../../features/viagem/models/trip_models.dart';
import '../../features/viagem/services/viagem_service.dart';
import '../config/env.dart';
import 'location_service.dart';

/// Dono do rastreamento em segundo plano: vive com a sessão, não com o mapa.
/// O GPS do mapa continua na tela; o serviço em primeiro plano e o trajeto
/// automático não dependem dela estar aberta.
class SharingCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  SharingCoordinator({
    required this.radarService,
    required this.trajetoService,
    required this.viagemService,
    required this.locationService,
    required this.native,
    required this.client,
  });

  final RadarService radarService;
  final TrajetoService trajetoService;
  final ViagemService viagemService;
  final LocationService locationService;
  final TrajetoNative native;
  final SupabaseClient client;

  CommuteState commute = CommuteState.empty;
  DestinationTrip destTrip = DestinationTrip.empty;
  List<DestinationTrip> visibleTrips = const [];
  Position? lastPosition;
  bool commuteUnavailable = false;

  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<Position>? _positions;
  Timer? _poll;
  Future<void> _chain = Future<void>.value();
  DateTime? _lastSent;
  bool _started = false;
  bool _disposed = false;
  bool _wantBackground = false;

  static const _deviceKey = 'pino_device_id';
  static const _minSend = Duration(seconds: 20);

  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _authSub = client.auth.onAuthStateChange.listen((_) {
      unawaited(_sync());
    });
    await _sync();
    _poll = Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(_sync());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(native.flutterForeground(true));
        unawaited(_sync());
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        unawaited(native.flutterForeground(false));
      default:
        break;
    }
  }

  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceKey);
    if (id == null || id.isEmpty) {
      id = 'pino-${DateTime.now().microsecondsSinceEpoch}';
      await prefs.setString(_deviceKey, id);
    }
    return id;
  }

  String get devicePlatform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  Future<void> sync() => _sync();

  Future<void> startDestFromPush(Map<String, String> data) async {
    final tripId = data['trip_id'];
    final lat = double.tryParse(data['dest_lat'] ?? '');
    final lng = double.tryParse(data['dest_lng'] ?? '');
    if (tripId == null || tripId.isEmpty || lat == null || lng == null) {
      await _sync();
      return;
    }
    await native.startDestTrip(
      tripId: tripId,
      lat: lat,
      lng: lng,
      radiusM: int.tryParse(data['dest_radius_m'] ?? '') ?? 200,
      label: data['dest_label'] ?? '',
      expiresAt: data['expires_at'] ?? '',
    );
    await _sync();
  }

  Future<void> applyCommute(CommuteState state) async {
    commute = state;
    notifyListeners();
    await _pushNative(state);
    await _applyTracking();
  }

  Future<void> onSignOut() async {
    await native.clear();
    await locationService.setBackgroundActive(false);
    await _positions?.cancel();
    _positions = null;
    commute = CommuteState.empty;
    destTrip = DestinationTrip.empty;
    visibleTrips = const [];
    notifyListeners();
  }

  Future<void> _sync() async {
    final run = _chain.then((_) async {
      if (_disposed) return;
      await _pushSession();
      if (client.auth.currentSession == null) {
        await onSignOut();
        return;
      }
      try {
        commute = await trajetoService.getState();
        commuteUnavailable = false;
      } on Object catch (e) {
        debugPrint('estado do trajeto: $e');
      }
      try {
        destTrip = await viagemService.current();
        visibleTrips = await viagemService.visible();
      } on Object catch (e) {
        debugPrint('estado da viagem: $e');
      }
      if (_disposed) return;
      notifyListeners();
      await _pushNative(commute);
      await _pushDestNative(destTrip);
      await _applyTracking();
    });
    _chain = run.catchError((Object e) {
      debugPrint('coordenador: $e');
    });
    return _chain;
  }

  Future<void> _pushSession() async {
    final session = client.auth.currentSession;
    if (session == null || !Env.hasSupabase) return;
    await native.syncSession(
      supabaseUrl: Env.supabaseUrl,
      anonKey: Env.supabasePublishableKey,
      accessToken: session.accessToken,
      refreshToken: session.refreshToken ?? '',
      expiresAt: session.expiresAt ?? 0,
    );
  }

  Future<void> _pushNative(CommuteState state) async {
    if (!state.enabled || state.paused) {
      await native.clear();
      return;
    }
    await native.registerGeofences(state, await deviceId());
  }

  Future<void> _pushDestNative(DestinationTrip trip) async {
    if (!trip.active || !trip.isTraveler || !trip.isLive || !trip.hasDest) {
      if (await native.isDestTripActive()) {
        await native.stopDestTrip(endOnServer: false);
      }
      return;
    }
    await native.startDestTrip(
      tripId: trip.id!,
      lat: trip.destLat!,
      lng: trip.destLng!,
      radiusM: trip.destRadiusM,
      label: trip.destLabel ?? '',
      expiresAt: trip.expiresAt?.toUtc().toIso8601String() ?? '',
    );
  }

  Future<void> _applyTracking() async {
    if (_disposed) return;
    final sharing = await _anyManualSharing();
    final commuteTrip =
        commute.tripActive || destTrip.isLive || await native.isTripActive();
    final want = sharing && !commuteTrip;
    _wantBackground = want;

    if (!want) {
      await locationService.setBackgroundActive(false);
      await _positions?.cancel();
      _positions = null;
      return;
    }

    final access = await locationService.ensureBackgroundAccess();
    if (_disposed || !_wantBackground) return;
    if (access != LocationAccess.granted &&
        access != LocationAccess.backgroundDenied) {
      await locationService.setBackgroundActive(false);
      return;
    }

    await locationService.setBackgroundActive(access == LocationAccess.granted);
    if (_positions != null) return;

    _positions = locationService
        .positions(background: access == LocationAccess.granted)
        .listen(
          _onPosition,
          onError: (Object e) => debugPrint('gps coordenador: $e'),
        );
  }

  Future<bool> _anyManualSharing() async {
    try {
      final groups = await radarService.myGroups();
      for (final group in groups) {
        final sharing = await radarService.mySharing(group.id);
        if (sharing.on && !sharing.expired) return true;
      }
    } on Object catch (e) {
      debugPrint('consulta de compartilhamento: $e');
    }
    return false;
  }

  void _onPosition(Position p) {
    lastPosition = p;
    unawaited(_send(p));
  }

  Future<void> _send(Position p) async {
    final now = DateTime.now();
    if (_lastSent != null && now.difference(_lastSent!) < _minSend) return;
    _lastSent = now;
    await locationService.beginUpload();
    try {
      await radarService.sendLocation(
        lat: p.latitude,
        lng: p.longitude,
        accuracy: p.accuracy,
        speed: p.speed,
        recordedAt: now,
      );
    } on Object catch (e) {
      debugPrint('envio do coordenador: $e');
    } finally {
      await locationService.endUpload();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    unawaited(_authSub?.cancel());
    unawaited(_positions?.cancel());
    super.dispose();
  }
}
