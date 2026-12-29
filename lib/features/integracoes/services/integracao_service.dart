import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/integration_token.dart';

/// Gestão de tokens de integração via RPCs autenticadas (sessão do app).
class IntegracaoService {
  IntegracaoService(this._client);

  final SupabaseClient _client;

  Future<List<IntegrationToken>> listTokens() async {
    final rows = await _client.rpc<List<dynamic>>('list_integration_tokens');
    return rows
        .cast<Map<String, dynamic>>()
        .map(IntegrationToken.fromRow)
        .toList();
  }

  Future<CreatedIntegrationToken> createToken({
    required String name,
    required List<String> scopes,
    List<String>? allowedGroupIds,
    int expiresInDays = IntegrationToken.defaultExpiryDays,
  }) async {
    final error = IntegrationToken.validateName(name);
    if (error != null) throw IntegracaoException(error);

    final row = await _client.rpc<Map<String, dynamic>>(
      'create_integration_token',
      params: {
        'p_name': name.trim(),
        'p_scopes': scopes,
        'p_allowed_group_ids': allowedGroupIds,
        'p_expires_in_days': expiresInDays,
      },
    );
    return CreatedIntegrationToken.fromRow(row);
  }

  Future<void> updateToken({
    required String id,
    required String name,
    required List<String> scopes,
    List<String>? allowedGroupIds,
  }) async {
    final error = IntegrationToken.validateName(name);
    if (error != null) throw IntegracaoException(error);

    await _client.rpc<void>(
      'update_integration_token',
      params: {
        'p_id': id,
        'p_name': name.trim(),
        'p_scopes': scopes,
        'p_allowed_group_ids': allowedGroupIds,
      },
    );
  }

  Future<void> revokeToken(String id) =>
      _client.rpc<void>('revoke_integration_token', params: {'p_id': id});
}

class IntegracaoException implements Exception {
  const IntegracaoException(this.message);
  final String message;

  @override
  String toString() => message;
}

String integracaoErrorMessage(Object error) {
  if (error is IntegracaoException) return error.message;
  if (error is PostgrestException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('token_limit_reached')) {
      return 'Você já tem ${IntegrationToken.maxActive} tokens ativos. '
          'Revogue um para criar outro.';
    }
    if (msg.contains('invalid_scopes')) {
      return 'Permissões inválidas.';
    }
    if (msg.contains('invalid_name')) {
      return 'Informe um nome para o token.';
    }
    if (msg.contains('invalid_expiry')) {
      return 'Escolha a validade: 30 dias, 90 dias ou 1 ano.';
    }
    if (msg.contains('not_a_member')) {
      return 'Só é possível restringir a grupos dos quais você faz parte.';
    }
    if (msg.contains('token_not_found')) {
      return 'Token não encontrado.';
    }
    if (msg.contains('not_authenticated')) {
      return 'Entre na sua conta para continuar.';
    }
    return error.message;
  }
  if (error is AuthException) return error.message;
  return '$error';
}
