import 'package:flutter/foundation.dart';

import '../models/integration_token.dart';
import '../services/integracao_service.dart';

/// Estado da tela Integrações: lista, criação, edição e revogação.
class IntegracoesController extends ChangeNotifier {
  IntegracoesController(this._service);

  final IntegracaoService _service;

  List<IntegrationToken> tokens = const [];
  bool loading = true;
  bool saving = false;
  String? error;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      tokens = await _service.listTokens();
    } on Object catch (e) {
      error = integracaoErrorMessage(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<CreatedIntegrationToken> create(IntegrationTokenDraft draft) async {
    saving = true;
    notifyListeners();
    try {
      final created = await _service.createToken(
        name: draft.name,
        scopes: draft.scopes,
        allowedGroupIds: draft.allowedGroupIds,
        expiresInDays: draft.expiresInDays,
      );
      await _reloadSilent();
      return created;
    } on Object catch (e) {
      throw IntegracaoException(integracaoErrorMessage(e));
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<void> update(String id, IntegrationTokenDraft draft) async {
    saving = true;
    notifyListeners();
    try {
      await _service.updateToken(
        id: id,
        name: draft.name,
        scopes: draft.scopes,
        allowedGroupIds: draft.allowedGroupIds,
      );
      await _reloadSilent();
    } on Object catch (e) {
      throw IntegracaoException(integracaoErrorMessage(e));
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<void> revoke(String id) async {
    try {
      await _service.revokeToken(id);
      await _reloadSilent();
      notifyListeners();
    } on Object catch (e) {
      throw IntegracaoException(integracaoErrorMessage(e));
    }
  }

  Future<void> _reloadSilent() async {
    try {
      tokens = await _service.listTokens();
      error = null;
    } on Object catch (e) {
      error = integracaoErrorMessage(e);
    }
  }
}
