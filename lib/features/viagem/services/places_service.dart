import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/trip_models.dart';

/// Busca de endereços pela Edge Function `places-search` (sem chave no app).
class PlacesService {
  PlacesService(this._client);

  final SupabaseClient _client;

  Future<PlacesResult> search({
    required String query,
    required String action,
    double? lat,
    double? lng,
    String? placeId,
  }) async {
    final response = await _client.functions.invoke(
      'places-search',
      body: {
        'query': query,
        'action': action,
        'lat': ?lat,
        'lng': ?lng,
        if (placeId != null && placeId.isNotEmpty) 'placeId': placeId,
      },
    );
    final data = response.data;
    if (data is! Map) {
      return const PlacesResult(provider: 'nominatim', suggestions: []);
    }
    final map = Map<String, dynamic>.from(data);
    if (map['error'] != null) {
      throw PlacesException(
        map['message']?.toString() ?? 'Busca indisponível.',
      );
    }
    final raw = map['suggestions'];
    final suggestions = raw is List
        ? raw
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => PlaceSuggestion.fromRow(Map<String, dynamic>.from(e)))
              .where((s) => s.label.isNotEmpty)
              .toList()
        : const <PlaceSuggestion>[];
    return PlacesResult(
      provider: map['provider'] as String? ?? 'nominatim',
      suggestions: suggestions,
    );
  }
}

class PlacesException implements Exception {
  const PlacesException(this.message);
  final String message;
  @override
  String toString() => message;
}
