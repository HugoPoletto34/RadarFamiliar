import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/core/location/location_service.dart';
import 'package:radar_familiar/core/location/sharing_coordinator.dart';
import 'package:radar_familiar/features/radar/services/radar_service.dart';
import 'package:radar_familiar/features/trajeto/services/trajeto_native.dart';
import 'package:radar_familiar/features/trajeto/services/trajeto_service.dart';
import 'package:radar_familiar/features/viagem/controllers/viagem_controller.dart';
import 'package:radar_familiar/features/viagem/models/trip_models.dart';
import 'package:radar_familiar/features/viagem/services/places_service.dart';
import 'package:radar_familiar/features/viagem/services/viagem_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient _client() => SupabaseClient('http://localhost', 'anon-key');

class FakePlacesService extends PlacesService {
  FakePlacesService(this.result) : super(_client());

  PlacesResult result;
  final calls = <String>[];

  @override
  Future<PlacesResult> search({
    required String query,
    required String action,
    double? lat,
    double? lng,
    String? placeId,
  }) async {
    calls.add(action);
    return result;
  }
}

class FakeViagemService extends ViagemService {
  FakeViagemService({this.people = const []}) : super(_client());

  final List<ShareContact> people;

  @override
  Future<List<ShareContact>> contacts() async => people;

  @override
  Future<DestinationTrip> current() async => DestinationTrip.empty;

  @override
  Future<List<DestinationTrip>> visible() async => const [];

  @override
  Future<List<PlaceSuggestion>> recents() async => const [];

  @override
  Future<void> remember(PlaceSuggestion place) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlacesService places;
  late FakeViagemService viagem;
  late ViagemController controller;

  SharingCoordinator coordinator() => SharingCoordinator(
    radarService: RadarService(_client()),
    trajetoService: TrajetoService(_client()),
    viagemService: ViagemService(_client()),
    locationService: LocationService(),
    native: TrajetoNative(),
    client: _client(),
  );

  setUp(() {
    places = FakePlacesService(
      const PlacesResult(
        provider: 'google',
        suggestions: [
          PlaceSuggestion(label: 'Rua Augusto dos Anjos, 330', placeId: 'p1'),
        ],
      ),
    );
    viagem = FakeViagemService(
      people: const [ShareContact(userId: 'u2', displayName: 'Yngrid')],
    );
    controller = ViagemController(
      viagem,
      places,
      coordinator(),
      LocationService(),
      TrajetoNative(),
    );
  });

  tearDown(() => controller.dispose());

  test('autocomplete preenche sugestões', () async {
    await controller.load();
    controller.setQuery('Rua Augusto dos Anjos');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(places.calls, contains('autocomplete'));
    expect(controller.suggestions, isNotEmpty);
    expect(controller.suggestions.first.label, contains('Augusto dos Anjos'));
  });

  test('Nominatim não busca a cada tecla', () async {
    places.result = const PlacesResult(provider: 'nominatim', suggestions: []);
    await controller.load();
    controller.setQuery('Rua Augusto');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(controller.nominatimMode, isTrue);
    expect(controller.suggestions, isEmpty);
    expect(controller.searchHint, contains('OpenStreetMap'));
    await controller.submitSearch();
    expect(places.calls, contains('geocode'));
  });

  test('início exige destino e destinatário', () async {
    await controller.load();
    expect(controller.canStart, isFalse);
    controller.toggleRecipient('u2');
    expect(controller.canStart, isFalse);
    controller.pickMap(-23.5, -46.6, label: 'Rua Augusto dos Anjos, 330');
    expect(controller.canStart, isTrue);
  });
}
