import 'dart:math' as math;

/// Pessoa com quem dá para compartilhar (membro de grupo ou amigo aceito).
class ShareContact {
  const ShareContact({required this.userId, required this.displayName});

  factory ShareContact.fromRow(Map<String, dynamic> row) => ShareContact(
    userId: row['user_id'] as String? ?? '',
    displayName: (row['display_name'] as String?)?.trim().isNotEmpty == true
        ? row['display_name'] as String
        : 'Sem nome',
  );

  final String userId;
  final String displayName;
}

/// Sugestão de endereço (Places ou Nominatim).
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.label,
    this.lat,
    this.lng,
    this.placeId,
  });

  factory PlaceSuggestion.fromRow(Map<String, dynamic> row) => PlaceSuggestion(
    label: (row['label'] as String?)?.trim() ?? '',
    lat: (row['lat'] as num?)?.toDouble(),
    lng: (row['lng'] as num?)?.toDouble(),
    placeId: (row['placeId'] as String?)?.trim().isNotEmpty == true
        ? row['placeId'] as String
        : (row['place_id'] as String?)?.trim().isNotEmpty == true
        ? row['place_id'] as String
        : null,
  );

  final String label;
  final double? lat;
  final double? lng;
  final String? placeId;

  bool get hasCoords => lat != null && lng != null;
}

class PlacesResult {
  const PlacesResult({required this.provider, required this.suggestions});

  final String provider;
  final List<PlaceSuggestion> suggestions;

  bool get isNominatim => provider == 'nominatim';
}

/// Viagem “até chegar”: uma sessão, sem histórico.
class DestinationTrip {
  const DestinationTrip({
    required this.active,
    this.id,
    this.travelerId,
    this.isTraveler = false,
    this.destLat,
    this.destLng,
    this.destLabel,
    this.destRadiusM = defaultRadiusM,
    this.maxMinutes = defaultMinutes,
    this.startedAt,
    this.expiresAt,
    this.waitingUntil,
    this.etaAt,
    this.status = '',
    this.source = 'app',
    this.recipients = const [],
    this.lat,
    this.lng,
  });

  static const empty = DestinationTrip(active: false);

  static const defaultMinutes = 180;
  static const minMinutes = 15;
  static const maxDurationMinutes = 360;
  static const defaultRadiusM = 200;
  static const minRadiusM = 100;
  static const maxRadiusM = 500;

  factory DestinationTrip.fromJson(Map<String, dynamic> json) {
    if (json['active'] != true) return empty;
    return DestinationTrip(
      active: true,
      id: json['id'] as String?,
      travelerId: json['traveler_id'] as String?,
      isTraveler: json['is_traveler'] == true,
      destLat: (json['dest_lat'] as num?)?.toDouble(),
      destLng: (json['dest_lng'] as num?)?.toDouble(),
      destLabel: json['dest_label'] as String?,
      destRadiusM: (json['dest_radius_m'] as num?)?.toInt() ?? defaultRadiusM,
      maxMinutes:
          (json['max_duration_minutes'] as num?)?.toInt() ?? defaultMinutes,
      startedAt: dateOf(json['started_at']),
      expiresAt: dateOf(json['expires_at']),
      waitingUntil: dateOf(json['waiting_until']),
      etaAt: dateOf(json['eta_at']),
      status: json['status'] as String? ?? '',
      source: json['source'] as String? ?? 'app',
      recipients: contactsOf(json['recipients']),
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
    );
  }

  factory DestinationTrip.fromVisibleRow(Map<String, dynamic> row) =>
      DestinationTrip(
        active: true,
        id: row['trip_id'] as String?,
        travelerId: row['traveler_id'] as String?,
        isTraveler: row['is_traveler'] == true,
        destLat: (row['dest_lat'] as num?)?.toDouble(),
        destLng: (row['dest_lng'] as num?)?.toDouble(),
        destLabel: row['dest_label'] as String?,
        etaAt: dateOf(row['eta_at']),
        status: row['status'] as String? ?? '',
        expiresAt: dateOf(row['expires_at']),
        lat: (row['lat'] as num?)?.toDouble(),
        lng: (row['lng'] as num?)?.toDouble(),
      );

  final bool active;
  final String? id;
  final String? travelerId;
  final bool isTraveler;
  final double? destLat;
  final double? destLng;
  final String? destLabel;
  final int destRadiusM;
  final int maxMinutes;
  final DateTime? startedAt;
  final DateTime? expiresAt;
  final DateTime? waitingUntil;
  final DateTime? etaAt;
  final String status;
  final String source;
  final List<ShareContact> recipients;
  final double? lat;
  final double? lng;

  bool get waitingDevice => status == 'waiting_device';
  bool get isLive => active && status == 'active';
  bool get hasDest => destLat != null && destLng != null;

  String etaLabel({DateTime? now}) => formatEtaClock(etaAt, now: now);
}

List<ShareContact> contactsOf(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map<Object?, Object?>>()
      .map((e) => ShareContact.fromRow(Map<String, dynamic>.from(e)))
      .where((c) => c.userId.isNotEmpty)
      .toList();
}

DateTime? dateOf(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw.toLocal();
  if (raw is String) return DateTime.tryParse(raw)?.toLocal();
  return null;
}

/// Relógio `HH:MM` local.
String formatEtaClock(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final local = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

/// Distância / velocidade recente; 8,33 m/s (~30 km/h) se parado.
DateTime estimateArrival({
  required double fromLat,
  required double fromLng,
  required double destLat,
  required double destLng,
  double? speedMps,
  DateTime? now,
}) {
  final meters = haversineMeters(fromLat, fromLng, destLat, destLng);
  final speed = (speedMps != null && speedMps >= 1) ? speedMps : 8.33;
  final seconds = math.max(30, meters / speed).round();
  return (now ?? DateTime.now()).add(Duration(seconds: seconds));
}

double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final dLat = _rad(lat2 - lat1);
  final dLng = _rad(lng2 - lng1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_rad(lat1)) *
          math.cos(_rad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

double _rad(double deg) => deg * math.pi / 180;

String viagemErrorMessage(Object e) {
  final text = e.toString().toLowerCase();
  if (text.contains('trip_active')) {
    return 'Já existe uma viagem ou trajeto em andamento.';
  }
  if (text.contains('not_a_contact')) {
    return 'Só dá para compartilhar com pessoas dos seus grupos ou amigos.';
  }
  if (text.contains('recipients_required')) {
    return 'Escolha pelo menos uma pessoa.';
  }
  if (text.contains('label_required') || text.contains('invalid_destination')) {
    return 'Informe um destino válido.';
  }
  if (text.contains('rate_limited') || text.contains('429')) {
    return 'Muitas buscas. Espere um minuto.';
  }
  return 'Não foi possível iniciar a viagem.';
}
