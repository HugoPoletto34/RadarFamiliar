import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/trip_models.dart';

/// RPCs da viagem de destino e recortes locais (destinos recentes).
class ViagemService {
  ViagemService(this._client);

  static const _recentsKey = 'pino_dest_recents';
  static const _maxRecents = 8;

  final SupabaseClient _client;

  Future<List<ShareContact>> contacts() async {
    final rows = await _client.rpc<List<dynamic>>('list_share_contacts');
    return rows
        .cast<Map<String, dynamic>>()
        .map(ShareContact.fromRow)
        .where((c) => c.userId.isNotEmpty)
        .toList();
  }

  Future<DestinationTrip> current() async {
    final row = await _client.rpc<Map<String, dynamic>>('destination_trip_get');
    return DestinationTrip.fromJson(row);
  }

  Future<List<DestinationTrip>> visible() async {
    final rows = await _client.rpc<List<dynamic>>('list_visible_trips');
    return rows
        .cast<Map<String, dynamic>>()
        .map(DestinationTrip.fromVisibleRow)
        .where((t) => t.active)
        .toList();
  }

  Future<DestinationTrip> start({
    required double lat,
    required double lng,
    required String label,
    required List<String> recipientIds,
    int maxMinutes = DestinationTrip.defaultMinutes,
    int radiusM = DestinationTrip.defaultRadiusM,
    DateTime? etaAt,
    String? deviceId,
  }) async {
    final row = await _client.rpc<Map<String, dynamic>>(
      'destination_trip_start',
      params: {
        'p_dest_lat': lat,
        'p_dest_lng': lng,
        'p_dest_label': label,
        'p_recipient_ids': recipientIds,
        'p_max_minutes': maxMinutes,
        'p_radius_m': radiusM,
        'p_device_id': deviceId,
        'p_source': 'app',
        'p_eta_at': etaAt?.toUtc().toIso8601String(),
      },
    );
    return DestinationTrip.fromJson(row);
  }

  Future<void> end({String? tripId, String reason = 'manual_stop'}) async {
    await _client.rpc<Map<String, dynamic>>(
      'destination_trip_end',
      params: {'p_trip_id': tripId, 'p_reason': reason},
    );
  }

  Future<List<PlaceSuggestion>> recents() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_recentsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => PlaceSuggestion.fromRow(Map<String, dynamic>.from(e)))
          .where((p) => p.hasCoords && p.label.isNotEmpty)
          .toList();
    } on Object {
      return const [];
    }
  }

  Future<void> remember(PlaceSuggestion place) async {
    if (!place.hasCoords || place.label.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final current = await recents();
    final next = [
      place,
      ...current.where((p) => p.label != place.label),
    ].take(_maxRecents).toList();
    await prefs.setString(
      _recentsKey,
      jsonEncode([
        for (final p in next) {'label': p.label, 'lat': p.lat, 'lng': p.lng},
      ]),
    );
  }
}
