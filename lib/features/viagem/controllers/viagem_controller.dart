import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/location/location_service.dart';
import '../../../core/location/sharing_coordinator.dart';
import '../../trajeto/services/trajeto_native.dart';
import '../models/trip_models.dart';
import '../services/places_service.dart';
import '../services/viagem_service.dart';

/// Fluxo “Compartilhar até chegar”: busca, destinatários, ETA e início.
class ViagemController extends ChangeNotifier {
  ViagemController(
    this._service,
    this._places,
    this._coordinator,
    this._location,
    this._native, {
    this.initialDest,
  });

  final ViagemService _service;
  final PlacesService _places;
  final SharingCoordinator _coordinator;
  final LocationService _location;
  final TrajetoNative _native;
  final PlaceSuggestion? initialDest;

  List<ShareContact> contacts = const [];
  final Set<String> selectedIds = {};
  List<PlaceSuggestion> recents = const [];
  List<PlaceSuggestion> suggestions = const [];
  PlaceSuggestion? dest;
  DestinationTrip current = DestinationTrip.empty;
  int maxMinutes = DestinationTrip.defaultMinutes;
  int radiusM = DestinationTrip.defaultRadiusM;
  DateTime? eta;
  String query = '';
  String provider = 'google';
  bool loading = true;
  bool searching = false;
  bool starting = false;
  String? error;
  String? searchHint;

  Timer? _debounce;
  bool _nominatimOnly = false;

  bool get canStart =>
      dest != null &&
      dest!.hasCoords &&
      selectedIds.isNotEmpty &&
      !starting &&
      !current.active;

  bool get nominatimMode => _nominatimOnly || provider == 'nominatim';

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      contacts = await _service.contacts();
      recents = await _service.recents();
      current = await _service.current();
      if (initialDest != null && initialDest!.hasCoords) {
        dest = initialDest;
        query = initialDest!.label;
        _refreshEta();
      }
    } on Object catch (e) {
      error = viagemErrorMessage(e);
    }
    loading = false;
    notifyListeners();
  }

  void setQuery(String value) {
    query = value;
    notifyListeners();
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 3) {
      suggestions = const [];
      searchHint = null;
      notifyListeners();
      return;
    }
    if (nominatimMode) {
      searchHint = 'Toque em buscar para geocodificar (OpenStreetMap).';
      notifyListeners();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_autocomplete(trimmed));
    });
  }

  Future<void> submitSearch() async {
    final trimmed = query.trim();
    if (trimmed.length < 3) return;
    searching = true;
    searchHint = null;
    notifyListeners();
    try {
      final result = await _places.search(query: trimmed, action: 'geocode');
      provider = result.provider;
      _nominatimOnly = result.isNominatim;
      suggestions = result.suggestions;
      if (suggestions.isEmpty) {
        searchHint = 'Nenhum endereço encontrado.';
      }
    } on Object catch (e) {
      searchHint = e is PlacesException ? e.message : viagemErrorMessage(e);
      suggestions = const [];
    }
    searching = false;
    notifyListeners();
  }

  Future<void> _autocomplete(String trimmed) async {
    searching = true;
    notifyListeners();
    try {
      final here = _coordinator.lastPosition;
      final result = await _places.search(
        query: trimmed,
        action: 'autocomplete',
        lat: here?.latitude,
        lng: here?.longitude,
      );
      if (query.trim() != trimmed) return;
      provider = result.provider;
      if (result.isNominatim) {
        _nominatimOnly = true;
        suggestions = const [];
        searchHint = 'Toque em buscar para geocodificar (OpenStreetMap).';
      } else {
        suggestions = result.suggestions;
        searchHint = suggestions.isEmpty ? 'Nenhum endereço encontrado.' : null;
      }
    } on Object catch (e) {
      searchHint = e is PlacesException ? e.message : viagemErrorMessage(e);
    }
    searching = false;
    notifyListeners();
  }

  Future<void> pickSuggestion(PlaceSuggestion hit) async {
    if (hit.hasCoords) {
      dest = hit;
      query = hit.label;
      suggestions = const [];
      _refreshEta();
      notifyListeners();
      return;
    }
    if (hit.placeId == null || hit.placeId!.isEmpty) return;
    searching = true;
    notifyListeners();
    try {
      final result = await _places.search(
        query: hit.label,
        action: 'geocode',
        placeId: hit.placeId,
      );
      final first = result.suggestions.where((s) => s.hasCoords).firstOrNull;
      if (first != null) {
        dest = first;
        query = first.label;
        suggestions = const [];
        _refreshEta();
      } else {
        searchHint = 'Não foi possível obter as coordenadas.';
      }
    } on Object catch (e) {
      searchHint = e is PlacesException ? e.message : viagemErrorMessage(e);
    }
    searching = false;
    notifyListeners();
  }

  void pickRecent(PlaceSuggestion place) {
    dest = place;
    query = place.label;
    suggestions = const [];
    _refreshEta();
    notifyListeners();
  }

  void pickMap(double lat, double lng, {String? label}) {
    dest = PlaceSuggestion(label: label ?? 'Ponto no mapa', lat: lat, lng: lng);
    query = dest!.label;
    suggestions = const [];
    _refreshEta();
    notifyListeners();
  }

  void toggleRecipient(String userId) {
    if (selectedIds.contains(userId)) {
      selectedIds.remove(userId);
    } else {
      selectedIds.add(userId);
    }
    notifyListeners();
  }

  void setMinutes(int value) {
    maxMinutes = value.clamp(
      DestinationTrip.minMinutes,
      DestinationTrip.maxDurationMinutes,
    );
    notifyListeners();
  }

  void setRadius(int value) {
    radiusM = value.clamp(
      DestinationTrip.minRadiusM,
      DestinationTrip.maxRadiusM,
    );
    notifyListeners();
  }

  Future<void> start() async {
    final chosen = dest;
    if (chosen == null || !chosen.hasCoords || selectedIds.isEmpty) return;
    starting = true;
    error = null;
    notifyListeners();
    try {
      final access = await _location.ensureBackgroundAccess();
      if (access != LocationAccess.granted &&
          access != LocationAccess.backgroundDenied) {
        error =
            'Permita a localização para compartilhar até chegar no destino.';
        starting = false;
        notifyListeners();
        return;
      }
      _refreshEta();
      final trip = await _service.start(
        lat: chosen.lat!,
        lng: chosen.lng!,
        label: chosen.label,
        recipientIds: selectedIds.toList(),
        maxMinutes: maxMinutes,
        radiusM: radiusM,
        etaAt: eta,
        deviceId: await _coordinator.deviceId(),
      );
      current = trip;
      await _service.remember(chosen);
      recents = await _service.recents();
      if (trip.id != null && trip.hasDest) {
        await _native.startDestTrip(
          tripId: trip.id!,
          lat: trip.destLat!,
          lng: trip.destLng!,
          radiusM: trip.destRadiusM,
          label: trip.destLabel ?? chosen.label,
          expiresAt: trip.expiresAt?.toUtc().toIso8601String() ?? '',
        );
      }
      await _coordinator.sync();
    } on Object catch (e) {
      error = viagemErrorMessage(e);
    }
    starting = false;
    notifyListeners();
  }

  Future<void> stop() async {
    starting = true;
    notifyListeners();
    try {
      await _service.end(tripId: current.id);
      await _native.stopDestTrip(endOnServer: false);
      current = DestinationTrip.empty;
      await _coordinator.sync();
    } on Object catch (e) {
      error = viagemErrorMessage(e);
    }
    starting = false;
    notifyListeners();
  }

  void _refreshEta() {
    final chosen = dest;
    final here = _coordinator.lastPosition;
    if (chosen == null || !chosen.hasCoords || here == null) {
      eta = null;
      return;
    }
    eta = estimateArrival(
      fromLat: here.latitude,
      fromLng: here.longitude,
      destLat: chosen.lat!,
      destLng: chosen.lng!,
      speedMps: here.speed,
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
