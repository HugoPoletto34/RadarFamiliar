import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/features/integracoes/models/integration_token.dart';

void main() {
  group('IntegrationToken.validateName', () {
    test('rejeita vazio', () {
      expect(IntegrationToken.validateName(''), isNotNull);
      expect(IntegrationToken.validateName('   '), isNotNull);
    });

    test('aceita até 120 caracteres', () {
      expect(IntegrationToken.validateName('assistente-pino'), isNull);
      expect(IntegrationToken.validateName('x' * 120), isNull);
    });

    test('rejeita nome longo', () {
      expect(IntegrationToken.validateName('x' * 121), isNotNull);
    });
  });

  group('IntegrationToken.fromRow', () {
    final row = <String, dynamic>{
      'id': 't1',
      'name': 'assistente-pino',
      'token_prefix': 'pino_abcd1234',
      'scopes': ['read', 'location:read'],
      'allowed_group_ids': ['g1'],
      'created_at': '2026-12-29T12:00:00Z',
      'last_used_at': null,
      'expires_at': '2027-03-29T12:00:00Z',
      'revoked_at': null,
    };

    test('monta o modelo e os scopes', () {
      final token = IntegrationToken.fromRow(row);
      expect(token.id, 't1');
      expect(token.canRead, isTrue);
      expect(token.canReadLocation, isTrue);
      expect(token.canStopSharing, isFalse);
      expect(token.restrictsGroups, isTrue);
      expect(token.maskedPrefix, 'pino_abcd1234…');
    });

    test('ativo, expirado e revogado', () {
      final now = DateTime.utc(2026, 12, 30);
      final active = IntegrationToken.fromRow(row);
      expect(active.isActive(now), isTrue);

      final expired = IntegrationToken.fromRow({
        ...row,
        'expires_at': '2026-12-01T00:00:00Z',
      });
      expect(expired.isExpired(now), isTrue);
      expect(expired.isActive(now), isFalse);

      final revoked = IntegrationToken.fromRow({
        ...row,
        'revoked_at': '2026-12-29T18:00:00Z',
      });
      expect(revoked.isRevoked, isTrue);
      expect(revoked.isActive(now), isFalse);
    });
  });

  test('rótulos em português', () {
    expect(IntegrationToken.scopeLabel(IntegrationToken.scopeRead), 'Leitura');
    expect(
      IntegrationToken.scopeLabel(IntegrationToken.scopeLocationRead),
      'Ver localização',
    );
    expect(
      IntegrationToken.scopeLabel(IntegrationToken.scopeTripStart),
      'Iniciar viagem até um destino',
    );
    expect(IntegrationToken.expiryLabel(90), '90 dias');
    expect(IntegrationToken.expiryLabel(365), '1 ano');
  });

  test('criação lê o plaintext uma vez', () {
    final created = CreatedIntegrationToken.fromRow({
      'id': 't1',
      'name': 'bot',
      'token': 'pino_segredo',
      'token_prefix': 'pino_segred',
      'scopes': ['read'],
      'warning': '',
    });
    expect(created.token, 'pino_segredo');
    expect(created.warning, IntegrationToken.warning);
  });
}
