import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/features/viagem/models/trip_models.dart';

void main() {
  test('viagem inativa', () {
    final trip = DestinationTrip.fromJson({'active': false});
    expect(trip.active, isFalse);
    expect(trip.isLive, isFalse);
  });

  test('lê viagem aguardando aparelho', () {
    final trip = DestinationTrip.fromJson({
      'active': true,
      'id': 't1',
      'traveler_id': 'u1',
      'is_traveler': true,
      'dest_lat': -23.5,
      'dest_lng': -46.6,
      'dest_label': 'Rua Augusto dos Anjos, 330',
      'dest_radius_m': 200,
      'max_duration_minutes': 180,
      'status': 'waiting_device',
      'source': 'integration',
      'eta_at': '2026-12-29T21:15:00.000Z',
      'recipients': [
        {'user_id': 'u2', 'display_name': 'Yngrid'},
      ],
    });
    expect(trip.waitingDevice, isTrue);
    expect(trip.isTraveler, isTrue);
    expect(trip.destLabel, contains('Augusto dos Anjos'));
    expect(trip.recipients.single.displayName, 'Yngrid');
  });

  test('ETA usa velocidade recente ou 30 km/h', () {
    final now = DateTime.utc(2026, 12, 29, 20);
    final slow = estimateArrival(
      fromLat: -23.55,
      fromLng: -46.63,
      destLat: -23.56,
      destLng: -46.64,
      speedMps: 0.2,
      now: now,
    );
    final fast = estimateArrival(
      fromLat: -23.55,
      fromLng: -46.63,
      destLat: -23.56,
      destLng: -46.64,
      speedMps: 20,
      now: now,
    );
    expect(fast.isBefore(slow), isTrue);
    expect(slow.difference(now).inSeconds, greaterThanOrEqualTo(30));
  });

  test('relógio local HH:MM', () {
    final at = DateTime(2026, 12, 29, 9, 5);
    expect(formatEtaClock(at), '09:05');
    expect(formatEtaClock(null), '');
  });

  test('mensagens de erro em português', () {
    expect(viagemErrorMessage('trip_active'), contains('andamento'));
    expect(viagemErrorMessage('not_a_contact'), contains('grupos'));
    expect(viagemErrorMessage('recipients_required'), contains('pessoa'));
    expect(viagemErrorMessage('rate_limited'), contains('minuto'));
  });
}
