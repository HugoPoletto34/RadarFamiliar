import 'package:flutter_test/flutter_test.dart';
import 'package:radar_familiar/features/integracoes/controllers/integracoes_controller.dart';
import 'package:radar_familiar/features/integracoes/models/integration_token.dart';
import 'package:radar_familiar/features/integracoes/services/integracao_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeIntegracaoService implements IntegracaoService {
  FakeIntegracaoService({this.onCreate, this.failList = false});

  final List<IntegrationToken> store = [];
  int createCalls = 0;
  String? revokedId;
  bool failList;
  IntegracaoException? onCreate;

  @override
  Future<List<IntegrationToken>> listTokens() async {
    if (failList) throw const IntegracaoException('falha ao listar');
    return List<IntegrationToken>.from(store);
  }

  @override
  Future<CreatedIntegrationToken> createToken({
    required String name,
    required List<String> scopes,
    List<String>? allowedGroupIds,
    int expiresInDays = IntegrationToken.defaultExpiryDays,
  }) async {
    if (onCreate != null) throw onCreate!;
    final error = IntegrationToken.validateName(name);
    if (error != null) throw IntegracaoException(error);
    createCalls += 1;
    final token = IntegrationToken(
      id: 'id-$createCalls',
      name: name.trim(),
      tokenPrefix: 'pino_abcd1234',
      scopes: scopes,
      allowedGroupIds: allowedGroupIds,
      createdAt: DateTime.utc(2026, 12, 29),
      expiresAt: DateTime.utc(2026, 12, 29).add(Duration(days: expiresInDays)),
    );
    store.add(token);
    return CreatedIntegrationToken(
      id: token.id,
      name: token.name,
      token: 'pino_segredo_$createCalls',
      tokenPrefix: token.tokenPrefix,
      scopes: token.scopes,
      allowedGroupIds: token.allowedGroupIds,
      expiresAt: token.expiresAt,
      createdAt: token.createdAt,
      warning: IntegrationToken.warning,
    );
  }

  @override
  Future<void> updateToken({
    required String id,
    required String name,
    required List<String> scopes,
    List<String>? allowedGroupIds,
  }) async {
    final index = store.indexWhere((t) => t.id == id);
    if (index < 0) throw const IntegracaoException('Token não encontrado.');
    store[index] = IntegrationToken(
      id: id,
      name: name.trim(),
      tokenPrefix: store[index].tokenPrefix,
      scopes: scopes,
      allowedGroupIds: allowedGroupIds,
      createdAt: store[index].createdAt,
      lastUsedAt: store[index].lastUsedAt,
      expiresAt: store[index].expiresAt,
    );
  }

  @override
  Future<void> revokeToken(String id) async {
    revokedId = id;
    store.removeWhere((t) => t.id == id);
  }
}

void main() {
  const draft = IntegrationTokenDraft(
    name: 'assistente-pino',
    scopes: [IntegrationToken.scopeRead],
  );

  test('load preenche a lista', () async {
    final fake = FakeIntegracaoService()
      ..store.add(
        const IntegrationToken(
          id: 't1',
          name: 'bot',
          tokenPrefix: 'pino_xxxx',
          scopes: [IntegrationToken.scopeRead],
        ),
      );
    final controller = IntegracoesController(fake);
    await controller.load();
    expect(controller.loading, isFalse);
    expect(controller.tokens, hasLength(1));
    expect(controller.tokens.first.name, 'bot');
    expect(controller.error, isNull);
  });

  test('load guarda o erro em português', () async {
    final controller = IntegracoesController(
      FakeIntegracaoService(failList: true),
    );
    await controller.load();
    expect(controller.loading, isFalse);
    expect(controller.error, 'falha ao listar');
    expect(controller.tokens, isEmpty);
  });

  test('create devolve o plaintext e atualiza a lista', () async {
    final fake = FakeIntegracaoService();
    final controller = IntegracoesController(fake);
    await controller.load();
    final created = await controller.create(draft);
    expect(created.token, startsWith('pino_'));
    expect(created.warning, IntegrationToken.warning);
    expect(controller.tokens, hasLength(1));
    expect(controller.saving, isFalse);
    expect(fake.createCalls, 1);
  });

  test('create rejeita nome vazio antes de gravar', () async {
    final fake = FakeIntegracaoService();
    final controller = IntegracoesController(fake);
    await controller.load();
    await expectLater(
      controller.create(
        const IntegrationTokenDraft(name: '  ', scopes: ['read']),
      ),
      throwsA(isA<IntegracaoException>()),
    );
    expect(fake.createCalls, 0);
    expect(controller.saving, isFalse);
  });

  test('update altera scopes', () async {
    final fake = FakeIntegracaoService();
    final controller = IntegracoesController(fake);
    await controller.create(draft);
    await controller.update(
      'id-1',
      const IntegrationTokenDraft(
        name: 'assistente-pino',
        scopes: [
          IntegrationToken.scopeRead,
          IntegrationToken.scopeLocationRead,
        ],
      ),
    );
    expect(controller.tokens.single.canReadLocation, isTrue);
  });

  test('revoke remove o token da lista', () async {
    final fake = FakeIntegracaoService();
    final controller = IntegracoesController(fake);
    await controller.create(draft);
    await controller.revoke('id-1');
    expect(fake.revokedId, 'id-1');
    expect(controller.tokens, isEmpty);
  });

  test('integracaoErrorMessage traduz o limite de tokens', () {
    const error = PostgrestException(
      message: 'token_limit_reached',
      code: 'P0001',
    );
    expect(integracaoErrorMessage(error), contains('25'));
  });
}
