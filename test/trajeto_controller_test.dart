import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/features/radar/models/radar_group.dart';
import 'package:radar_familiar/features/trajeto/models/commute_models.dart';
import 'package:radar_familiar/features/trajeto/services/trajeto_service.dart';

void main() {
  test('rascunho exige Casa, Trabalho e grupo', () {
    final draft = CommuteDraft();
    expect(draft.validate(), contains('Casa e Trabalho'));
    draft.home = const SavedPlace(lat: -23.5, lng: -46.6, radiusM: 200);
    draft.work = const SavedPlace(lat: -23.6, lng: -46.7, radiusM: 200);
    expect(draft.validate(), contains('grupo'));
    draft.groups = [
      const CommuteGroupChoice(groupId: 'g1', precision: 'exact'),
    ];
    expect(draft.validate(), isNull);
  });

  test('Família começa exata e Amigos aproximado no rascunho', () {
    const familia = RadarGroup(
      id: 'g1',
      name: 'Família',
      kind: GroupKind.family,
    );
    const amigos = RadarGroup(
      id: 'g2',
      name: 'Amigos',
      kind: GroupKind.friends,
    );
    final draft = CommuteDraft(
      groups: [
        CommuteGroupChoice(
          groupId: familia.id,
          precision: familia.kind == GroupKind.family ? 'exact' : 'approx',
          kind: familia.kind,
        ),
        CommuteGroupChoice(
          groupId: amigos.id,
          precision: amigos.kind == GroupKind.family ? 'exact' : 'approx',
          kind: amigos.kind,
        ),
      ],
    );
    expect(draft.groups[0].exact, isTrue);
    expect(draft.groups[1].exact, isFalse);
  });

  test('estado vazio não está configurado', () {
    final state = CommuteState.fromJson({
      'configured': false,
      'enabled': false,
    });
    expect(state.configured, isFalse);
    expect(state.tripActive, isFalse);
  });

  test('lê sessão ativa', () {
    final now = DateTime.now().toUtc();
    final state = CommuteState.fromJson({
      'configured': true,
      'enabled': true,
      'weekdays': [1, 2, 3, 4, 5],
      'max_duration_minutes': 90,
      'home': {'lat': -23.5, 'lng': -46.6, 'radius_m': 200},
      'work': {'lat': -23.6, 'lng': -46.7, 'radius_m': 200},
      'groups': [
        {
          'group_id': 'g1',
          'precision': 'exact',
          'name': 'Família',
          'kind': 'family',
        },
      ],
      'session': {
        'id': 's1',
        'direction': 'to_work',
        'started_at': now.toIso8601String(),
        'expires_at': now.add(const Duration(minutes: 90)).toIso8601String(),
      },
    });
    expect(state.enabled, isTrue);
    expect(state.tripActive, isTrue);
    expect(state.session?.label, 'Indo para o trabalho');
    expect(state.home?.radiusM, 200);
  });

  test('mensagem de menor de 18', () {
    expect(trajetoErrorMessage(Exception('underage')), contains('18 anos'));
  });

  test('payload dos grupos vai para a RPC', () {
    const choice = CommuteGroupChoice(groupId: 'abc', precision: 'approx');
    expect(choice.toPayload(), {'group_id': 'abc', 'precision': 'approx'});
  });
}
