import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/di/app_scope.dart';
import '../../../core/theme/theme.dart';
import '../../../shared/widgets/error_box.dart';
import '../../../shared/widgets/loading_view.dart';
import '../../radar/models/radar_group.dart';
import '../controllers/integracoes_controller.dart';
import '../models/integration_token.dart';
import '../services/integracao_service.dart';
import '../widgets/token_card.dart';
import '../widgets/token_form_dialog.dart';

/// Gestão dos tokens `pino_…` da conta.
class IntegracoesScreen extends StatefulWidget {
  const IntegracoesScreen({super.key});

  @override
  State<IntegracoesScreen> createState() => _IntegracoesScreenState();
}

class _IntegracoesScreenState extends State<IntegracoesScreen> {
  IntegracoesController? _controller;
  List<RadarGroup> _groups = const [];

  IntegracoesController get controller => _controller!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final scope = AppScope.of(context);
    _controller = IntegracoesController(scope.integracaoService)
      ..addListener(_onChange);
    unawaited(controller.load());
    unawaited(
      scope.radarService.myGroups().then((groups) {
        if (!mounted) return;
        setState(() => _groups = groups);
      }),
    );
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ?..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(integracaoErrorMessage(e))));
    }
  }

  Future<void> _create() async {
    final draft = await showDialog<IntegrationTokenDraft>(
      context: context,
      builder: (_) => TokenFormDialog(groups: _groups),
    );
    if (draft == null || !mounted) return;
    await _run(() async {
      final created = await controller.create(draft);
      if (!mounted) return;
      await _showCreated(created);
    });
  }

  Future<void> _edit(IntegrationToken token) async {
    final draft = await showDialog<IntegrationTokenDraft>(
      context: context,
      builder: (_) => TokenFormDialog(existing: token, groups: _groups),
    );
    if (draft == null || !mounted) return;
    await _run(() => controller.update(token.id, draft));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Permissões atualizadas.')));
  }

  Future<void> _showCreated(CreatedIntegrationToken created) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          title: const Text('Token gerado'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(created.warning, style: theme.textTheme.bodyMedium),
                const SizedBox(height: AppDimens.spaceMd),
                SelectableText(
                  created.token,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                    fontFamilyFallback: const [
                      'Courier',
                      'Courier New',
                      'monospace',
                    ],
                  ),
                ),
                const SizedBox(height: AppDimens.spaceMd),
                FilledButton.icon(
                  onPressed: () => _copyToken(created.token),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copiar token'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fechar'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _copyToken(String token) async {
    await Clipboard.setData(ClipboardData(text: token));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Token copiado')));
  }

  Future<void> _revoke(IntegrationToken token) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revogar token?'),
        content: Text(
          'Revogar "${token.name}" (${token.maskedPrefix})?\n\n'
          'Integrações que usam este token deixarão de funcionar na hora.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Revogar'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _run(() async {
      await controller.revoke(token.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Token revogado.')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Integrações'),
        actions: [
          TextButton(
            onPressed: c == null || c.saving ? null : _create,
            child: Text(
              'Novo token',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: c == null
          ? const LoadingView(mensagem: 'Carregando tokens...')
          : _buildBody(c),
    );
  }

  Widget _buildBody(IntegracoesController c) {
    if (c.loading) {
      return const LoadingView(mensagem: 'Carregando tokens...');
    }
    if (c.error != null) {
      return RefreshIndicator(
        onRefresh: c.load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(AppDimens.spaceLg),
          children: [
            ErrorBox(mensagem: c.error!),
            const SizedBox(height: AppDimens.spaceMd),
            OutlinedButton.icon(
              onPressed: c.load,
              icon: const Icon(Icons.refresh),
              label: const Text('Tentar novamente'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: c.load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppDimens.spaceMd,
          AppDimens.spaceMd,
          AppDimens.spaceMd,
          AppDimens.spaceLg,
        ),
        children: [
          Text(
            'Tokens pino_ permitem que automações e assistentes de IA leiam '
            'dados da sua conta sem a senha, só com as permissões que você '
            'escolher. A localização dos outros membros só é enviada se você '
            'ligar essa permissão. Use Authorization: Bearer pino_… na API.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppDimens.spaceMd),
          if (c.tokens.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppDimens.spaceXl),
              child: Column(
                children: [
                  Icon(
                    Icons.vpn_key_outlined,
                    size: 56,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: AppDimens.spaceSm),
                  Text(
                    'Nenhum token ainda.\n'
                    'Gere um para conectar um assistente ao Pino.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            )
          else
            for (final token in c.tokens) ...[
              TokenCard(
                token: token,
                onEdit: token.isActive() ? () => _edit(token) : null,
                onRevoke: token.isActive() ? () => _revoke(token) : null,
              ),
              const SizedBox(height: AppDimens.spaceSm),
            ],
        ],
      ),
    );
  }
}
