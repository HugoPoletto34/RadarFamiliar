import 'dart:convert';

/// Texto exibido no push. A Edge Function `send-push` repete estas frases:
/// se mudar aqui, mude lá também.
class PushText {
  const PushText({required this.title, required this.body});

  final String title;
  final String body;
}

PushText pushText(String type, Map<String, String> payload) {
  final member = _clean(payload['member_name']);
  final friend = _clean(payload['friend_name']);
  final inviter = _clean(payload['invited_by_name']);
  final group = _clean(payload['group_name']);
  final watcher = _clean(payload['watcher_name']);
  final place = _clean(payload['place_name']);

  switch (type) {
    case 'member_joined':
      return PushText(
        title: 'Novo integrante',
        body: member == null
            ? 'Alguém entrou no grupo'
            : '$member entrou no grupo',
      );
    case 'friend_request':
      return PushText(
        title: 'Pedido de amizade',
        body: friend == null
            ? 'Alguém quer ser seu amigo'
            : '$friend quer ser seu amigo',
      );
    case 'friend_accepted':
      return PushText(
        title: 'Amizade aceita',
        body: friend == null
            ? 'Seu pedido de amizade foi aceito'
            : '$friend aceitou seu pedido',
      );
    case 'group_invite':
      return PushText(
        title: 'Convite de grupo',
        body: _groupInviteBody(inviter, group),
      );
    case 'alert_created_about_you':
      return PushText(
        title: 'Alerta sobre você',
        body: _alertBody(watcher, place),
      );
    case 'integration_token_created':
      return PushText(
        title: 'Novo token de integração',
        body: _tokenCreatedBody(_clean(payload['token_name'])),
      );
    case 'commute_enabled':
      return PushText(
        title: 'Trajeto automático',
        body: _commuteEnabledBody(_clean(payload['member_name'])),
      );
    case 'commute_changed':
      return PushText(
        title: 'Trajeto automático',
        body: _commuteChangedBody(_clean(payload['member_name'])),
      );
    case 'commute_started':
      return PushText(
        title: 'Trajeto automático',
        body: _commuteStartedBody(_clean(payload['member_name'])),
      );
    case 'commute_arrived':
      return PushText(
        title: 'Trajeto automático',
        body: _commuteArrivedBody(_clean(payload['member_name'])),
      );
    case 'destination_trip_started':
      return PushText(
        title: 'A caminho',
        body: _destStartedBody(
          _clean(payload['member_name']),
          _clean(payload['dest_label']),
          _etaClock(payload['eta_at']),
        ),
      );
    case 'destination_trip_arrived':
      return PushText(
        title: 'Chegou',
        body: _destArrivedBody(_clean(payload['member_name'])),
      );
    case 'destination_trip_ended':
      return PushText(
        title: 'Compartilhamento encerrado',
        body: _destEndedBody(_clean(payload['member_name'])),
      );
    case 'destination_trip_device':
      return PushText(
        title: 'Viagem iniciada pelo assistente',
        body: _destDeviceBody(_clean(payload['dest_label'])),
      );
    default:
      return PushText(
        title: _clean(payload['title']) ?? 'Pino',
        body: _clean(payload['body']) ?? 'Você tem uma nova notificação',
      );
  }
}

String _groupInviteBody(String? inviter, String? group) {
  if (inviter != null && group != null) {
    return '$inviter convidou você para $group';
  }
  if (inviter != null) return '$inviter convidou você para um grupo';
  if (group != null) return 'Você foi convidado para $group';
  return 'Você recebeu um convite de grupo';
}

String _tokenCreatedBody(String? name) {
  if (name != null) {
    return 'O token "$name" foi criado na sua conta. '
        'Se não foi você, revogue-o em Integrações.';
  }
  return 'Um token de integração foi criado na sua conta. '
      'Se não foi você, revogue-o em Integrações.';
}

String _commuteEnabledBody(String? member) {
  if (member != null) {
    return '$member ativou o compartilhamento automático nos trajetos para o trabalho.';
  }
  return 'Alguém ativou o compartilhamento automático nos trajetos para o trabalho.';
}

String _commuteChangedBody(String? member) {
  if (member != null) {
    return '$member alterou o trajeto automático.';
  }
  return 'Alguém alterou o trajeto automático.';
}

String _commuteStartedBody(String? member) {
  if (member != null) {
    return '$member começou um trajeto automático.';
  }
  return 'Alguém começou um trajeto automático.';
}

String _commuteArrivedBody(String? member) {
  if (member != null) {
    return '$member chegou.';
  }
  return 'Alguém chegou.';
}

String _destStartedBody(String? member, String? dest, String? eta) {
  final who = member ?? 'Alguém';
  final place = dest ?? 'o destino';
  if (eta != null) {
    return '$who está indo para $place — chegada prevista ~$eta';
  }
  return '$who está indo para $place';
}

String _destArrivedBody(String? member) {
  if (member != null) return '$member chegou';
  return 'Alguém chegou';
}

String _destEndedBody(String? member) {
  if (member != null) {
    return 'O compartilhamento de $member foi encerrado';
  }
  return 'Compartilhamento encerrado';
}

String _destDeviceBody(String? dest) {
  if (dest != null) return 'Indo para $dest — Parar';
  return 'Parar';
}

/// Relógio local `HH:MM` a partir de um ISO-8601; nulo se a data for inválida.
String? _etaClock(String? raw) {
  if (raw == null || raw.isEmpty || raw == 'null') return null;
  final at = DateTime.tryParse(raw);
  if (at == null) return null;
  final local = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

String _alertBody(String? watcher, String? place) {
  if (watcher != null && place != null) {
    return '$watcher criou um alerta em $place';
  }
  if (watcher != null) return '$watcher criou um alerta sobre você';
  if (place != null) return 'Criaram um alerta sobre você em $place';
  return 'Criaram um alerta sobre você';
}

String? _clean(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty || text == 'null') return null;
  return text;
}

Map<String, String> pushDataOf(Map<String, dynamic> data) {
  return data.map((key, value) => MapEntry(key, value?.toString() ?? ''));
}

Map<String, String>? decodePushPayload(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return null;
    return Map<Object?, Object?>.from(
      decoded,
    ).map((key, value) => MapEntry(key.toString(), value?.toString() ?? ''));
  } on Object {
    return null;
  }
}

String encodePushPayload(Map<String, String> data) => jsonEncode(data);
