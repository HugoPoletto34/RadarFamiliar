import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/commute_models.dart';

class TrajetoException implements Exception {
  const TrajetoException(this.message);
  final String message;
  @override
  String toString() => message;
}

String trajetoErrorMessage(Object error) {
  if (error is TrajetoException) return error.message;
  final text = error.toString();
  if (text.contains('underage') || text.contains('birth_date_required')) {
    return 'O trajeto automático é só para maiores de 18 anos.';
  }
  if (text.contains('groups_required')) {
    return 'Escolha pelo menos um grupo.';
  }
  if (text.contains('not_a_member')) {
    return 'Você saiu de um dos grupos escolhidos.';
  }
  if (text.contains('invalid_timezone')) {
    return 'Fuso horário inválido.';
  }
  if (text.contains('invalid_radius') || text.contains('invalid_coordinates')) {
    return 'Confira os pontos de Casa e Trabalho.';
  }
  return 'Não foi possível salvar o trajeto automático.';
}

/// RPCs do trajeto. A tela não instancia o cliente.
class TrajetoService {
  TrajetoService(this._client);

  final SupabaseClient _client;

  Future<CommuteState> getState() async {
    final raw = await _client.rpc<dynamic>('commute_get_state');
    if (raw is! Map) return CommuteState.empty;
    return CommuteState.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<CommuteState> saveRule({
    required CommuteDraft draft,
    required String deviceId,
    required String devicePlatform,
  }) async {
    final error = draft.validate();
    if (error != null) throw TrajetoException(error);
    final home = draft.home!;
    final work = draft.work!;
    final raw = await _client.rpc<dynamic>(
      'commute_save_rule',
      params: {
        'p_home_lat': home.lat,
        'p_home_lng': home.lng,
        'p_home_radius_m': home.radiusM,
        'p_work_lat': work.lat,
        'p_work_lng': work.lng,
        'p_work_radius_m': work.radiusM,
        'p_enabled': draft.enabled,
        'p_groups': [for (final g in draft.groups) g.toPayload()],
        'p_weekdays': draft.weekdays,
        'p_outbound_start': draft.useWindows ? draft.outboundStart : null,
        'p_outbound_end': draft.useWindows ? draft.outboundEnd : null,
        'p_inbound_start': draft.useWindows ? draft.inboundStart : null,
        'p_inbound_end': draft.useWindows ? draft.inboundEnd : null,
        'p_timezone': draft.timezone,
        'p_max_duration_minutes': draft.maxDurationMinutes,
        'p_device_id': deviceId,
        'p_device_platform': devicePlatform,
      },
    );
    if (raw is! Map) return CommuteState.empty;
    return CommuteState.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<CommuteState> pauseUntil(DateTime? until) async {
    final raw = await _client.rpc<dynamic>(
      'commute_pause',
      params: {'p_until': until?.toUtc().toIso8601String()},
    );
    if (raw is! Map) return CommuteState.empty;
    return CommuteState.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<Map<String, dynamic>> start({
    required String direction,
    DateTime? eventTime,
    String? deviceId,
  }) async {
    final raw = await _client.rpc<dynamic>(
      'commute_start',
      params: {
        'p_direction': direction,
        'p_event_time': (eventTime ?? DateTime.now()).toUtc().toIso8601String(),
        'p_device_id': deviceId,
      },
    );
    if (raw is! Map) return const {};
    return Map<String, dynamic>.from(raw);
  }

  Future<Map<String, dynamic>> sendLocation({
    required String sessionId,
    required double lat,
    required double lng,
    double? accuracy,
    double? speed,
    int? battery,
  }) async {
    final raw = await _client.rpc<dynamic>(
      'commute_location',
      params: {
        'p_session_id': sessionId,
        'p_lat': lat,
        'p_lng': lng,
        'p_accuracy_m': accuracy,
        'p_speed': speed,
        'p_battery': battery,
        'p_recorded_at': DateTime.now().toUtc().toIso8601String(),
      },
    );
    if (raw is! Map) return const {};
    return Map<String, dynamic>.from(raw);
  }

  Future<void> end({String? sessionId, String reason = 'manual_stop'}) async {
    await _client.rpc<void>(
      'commute_end',
      params: {'p_session_id': sessionId, 'p_reason': reason},
    );
  }

  Future<void> setNotifyTrips(bool value) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    await _client
        .from('profiles')
        .update({'notify_commute_trips': value})
        .eq('id', uid);
  }

  Future<bool> notifyTrips() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return false;
    final row = await _client
        .from('profiles')
        .select('notify_commute_trips')
        .eq('id', uid)
        .maybeSingle();
    return row?['notify_commute_trips'] == true;
  }
}
