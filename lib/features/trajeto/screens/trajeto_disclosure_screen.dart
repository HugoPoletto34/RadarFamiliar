import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';

/// Aviso em destaque (Play) antes de pedir localização o tempo todo.
class TrajetoDisclosureScreen extends StatelessWidget {
  const TrajetoDisclosureScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Localização em segundo plano')),
      body: ListView(
        padding: const EdgeInsets.all(AppDimens.spaceLg),
        children: [
          Icon(Icons.route, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: AppDimens.spaceMd),
          Text(
            'O Pino usa a localização mesmo com o app fechado para perceber '
            'quando você sai de casa ou do trabalho.',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: AppDimens.spaceMd),
          const Text(
            'Só compartilhamos durante o trajeto, com os grupos que você '
            'escolher. Ao chegar, ou após o prazo, a posição deixa de ser '
            'enviada. Não guardamos histórico de trajetos — só a sessão '
            'ativa e a última posição.',
          ),
          const SizedBox(height: AppDimens.spaceMd),
          const Text(
            'No Android, o próximo passo pede “Permitir o tempo todo”. '
            'No iPhone, pede a permissão “Sempre”. Sem isso o trajeto '
            'automático fica desligado; o compartilhamento manual continua '
            'funcionando.',
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.spaceLg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Concordo e continuar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Agora não'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
