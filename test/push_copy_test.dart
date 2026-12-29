import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/core/push/push_copy.dart';

void main() {
  test('quem entra no grupo', () {
    final text = pushText('member_joined', {'member_name': 'Ana'});
    expect(text.title, 'Novo integrante');
    expect(text.body, 'Ana entrou no grupo');
  });

  test('entrada sem nome', () {
    final text = pushText('member_joined', {});
    expect(text.body, 'Alguém entrou no grupo');
  });

  test('pedido de amizade', () {
    final text = pushText('friend_request', {'friend_name': 'Carlos'});
    expect(text.title, 'Pedido de amizade');
    expect(text.body, 'Carlos quer ser seu amigo');
  });

  test('amizade aceita', () {
    final text = pushText('friend_accepted', {'friend_name': 'Ana'});
    expect(text.title, 'Amizade aceita');
    expect(text.body, 'Ana aceitou seu pedido');
  });

  test('convite de grupo', () {
    final text = pushText('group_invite', {
      'invited_by_name': 'Ana',
      'group_name': 'Família',
    });
    expect(text.title, 'Convite de grupo');
    expect(text.body, 'Ana convidou você para Família');
  });

  test('trajeto automático ativado', () {
    final text = pushText('commute_enabled', {'member_name': 'Hugo'});
    expect(text.title, 'Trajeto automático');
    expect(text.body, contains('Hugo ativou'));
    expect(text.body, contains('trabalho'));
  });

  test('início de trajeto sem revelar o lugar', () {
    final text = pushText('commute_started', {'member_name': 'Hugo'});
    expect(text.body, 'Hugo começou um trajeto automático.');
    expect(text.body.toLowerCase(), isNot(contains('casa')));
    expect(text.body.toLowerCase(), isNot(contains('trabalho')));
  });

  test('chegada genérica', () {
    final text = pushText('commute_arrived', {'member_name': 'Hugo'});
    expect(text.body, 'Hugo chegou.');
  });

  test('viagem até o destino com ETA', () {
    final text = pushText('destination_trip_started', {
      'member_name': 'Hugo',
      'dest_label': 'Rua Augusto dos Anjos, 330',
      'eta_at': DateTime(2026, 12, 29, 21, 15).toIso8601String(),
    });
    expect(text.title, 'A caminho');
    expect(
      text.body,
      contains('Hugo está indo para Rua Augusto dos Anjos, 330'),
    );
    expect(text.body, contains('chegada prevista ~'));
  });

  test('chegou no destino', () {
    final text = pushText('destination_trip_arrived', {'member_name': 'Hugo'});
    expect(text.body, 'Hugo chegou');
  });

  test('compartilhamento encerrado', () {
    final text = pushText('destination_trip_ended', {'member_name': 'Hugo'});
    expect(text.body, contains('encerrado'));
  });

  test('viagem iniciada pelo assistente', () {
    final text = pushText('destination_trip_device', {
      'dest_label': 'Rua Augusto dos Anjos, 330',
    });
    expect(text.title, 'Viagem iniciada pelo assistente');
    expect(text.body, contains('Parar'));
  });

  test('token de integração criado', () {
    final text = pushText('integration_token_created', {
      'token_name': 'assistente-pino',
    });
    expect(text.title, 'Novo token de integração');
    expect(text.body, contains('assistente-pino'));
    expect(text.body, contains('Integrações'));
  });

  test('alerta com quem criou e o lugar', () {
    final text = pushText('alert_created_about_you', {
      'watcher_name': 'Bruno',
      'place_name': 'Casa',
    });
    expect(text.title, 'Alerta sobre você');
    expect(text.body, 'Bruno criou um alerta em Casa');
  });

  test('tipo desconhecido usa o texto que veio no payload', () {
    final text = pushText('outro', {'title': 'Oi', 'body': 'Tudo bem'});
    expect(text.title, 'Oi');
    expect(text.body, 'Tudo bem');
  });

  test('tipo desconhecido sem título usa o nome do app', () {
    final text = pushText('outro', {});
    expect(text.title, 'Pino');
    expect(text.body, 'Você tem uma nova notificação');
  });

  test('payload do toque volta inteiro', () {
    const data = {'type': 'member_joined', 'group_id': 'abc'};
    expect(decodePushPayload(encodePushPayload(data)), data);
    expect(decodePushPayload('não é json'), isNull);
    expect(decodePushPayload(''), isNull);
  });
}
