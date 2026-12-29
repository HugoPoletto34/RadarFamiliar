import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/commute_models.dart';

const trajetoChannelName = 'br.com.radarfamiliar/commute';

/// Canal nativo: cercas, serviço do trajeto e sessão com o aparelho bloqueado.
class TrajetoNative {
  TrajetoNative({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(trajetoChannelName);

  final MethodChannel _channel;

  Future<void> syncSession({
    required String supabaseUrl,
    required String anonKey,
    required String accessToken,
    required String refreshToken,
    required int expiresAt,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('syncSession', {
        'supabaseUrl': supabaseUrl,
        'anonKey': anonKey,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt,
      });
    } on Object catch (e) {
      debugPrint('trajeto sessão nativa: $e');
    }
  }

  Future<void> registerGeofences(CommuteState state, String deviceId) async {
    if (!_supported) return;
    final home = state.home;
    final work = state.work;
    if (home == null || work == null || !state.enabled) {
      await clear();
      return;
    }
    try {
      await _channel.invokeMethod<void>('registerGeofences', {
        'deviceId': deviceId,
        'home': {'lat': home.lat, 'lng': home.lng, 'radiusM': home.radiusM},
        'work': {'lat': work.lat, 'lng': work.lng, 'radiusM': work.radiusM},
      });
    } on Object catch (e) {
      debugPrint('registro de cercas: $e');
    }
  }

  Future<void> clear() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('clear');
    } on Object catch (e) {
      debugPrint('limpar trajeto nativo: $e');
    }
  }

  Future<bool> isTripActive() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isTripActive') ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> stopTrip() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('stopTrip');
    } on Object catch (e) {
      debugPrint('parar trajeto nativo: $e');
    }
  }

  Future<void> startDestTrip({
    required String tripId,
    required double lat,
    required double lng,
    required int radiusM,
    required String label,
    required String expiresAt,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('startDestTrip', {
        'tripId': tripId,
        'lat': lat,
        'lng': lng,
        'radiusM': radiusM,
        'label': label,
        'expiresAt': expiresAt,
      });
    } on Object catch (e) {
      debugPrint('iniciar viagem nativa: $e');
    }
  }

  Future<void> stopDestTrip({bool endOnServer = true}) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('stopDestTrip', {
        'endOnServer': endOnServer,
      });
    } on Object catch (e) {
      debugPrint('parar viagem nativa: $e');
    }
  }

  Future<bool> isDestTripActive() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isDestTripActive') ?? false;
    } on Object {
      return false;
    }
  }

  Future<String> manufacturer() async {
    if (!_isAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('manufacturer') ?? '';
    } on Object {
      return '';
    }
  }

  Future<String?> requestBackgroundLocation() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<String>('requestBackgroundLocation');
    } on Object catch (e) {
      debugPrint('permissão de segundo plano: $e');
      return null;
    }
  }

  Future<void> flutterForeground(bool active) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('flutterForeground', {
        'active': active,
      });
    } on Object catch (e) {
      debugPrint('heartbeat nativo: $e');
    }
  }

  bool get _supported => _isAndroid || _isIos;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
}
