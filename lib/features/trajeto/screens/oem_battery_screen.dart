import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';

/// Ajuda para fabricantes que matam processos em segundo plano.
class OemBatteryScreen extends StatelessWidget {
  const OemBatteryScreen({super.key, required this.manufacturer});

  final String manufacturer;

  @override
  Widget build(BuildContext context) {
    final brand = manufacturer.toLowerCase();
    final xiaomi =
        brand.contains('xiaomi') ||
        brand.contains('redmi') ||
        brand.contains('poco');
    final samsung = brand.contains('samsung');

    return Scaffold(
      appBar: AppBar(title: const Text('Início automático')),
      body: ListView(
        padding: const EdgeInsets.all(AppDimens.spaceLg),
        children: [
          Text(
            'Alguns aparelhos encerram o Pino e atrasam as cercas. '
            'Não pedimos isenção geral de bateria — só o necessário para '
            'o trajeto começar sozinho.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppDimens.spaceLg),
          if (xiaomi) ...[
            const _Card(
              title: 'Xiaomi / HyperOS',
              body:
                  'Ajustes → Apps → Gerenciar apps → Pino → Autostart '
                  '(ligar). Em Economia de bateria, escolha “Sem restrições” '
                  'só para o Pino, se o trajeto automático não disparar.',
            ),
            const SizedBox(height: AppDimens.spaceMd),
          ],
          if (samsung) ...[
            const _Card(
              title: 'Samsung',
              body:
                  'Ajustes → Bateria e cuidados com o dispositivo → '
                  'Limites de uso em segundo plano → Apps em suspensão. '
                  'Tire o Pino dessa lista. Em Apps nunca em suspensão, '
                  'não é obrigatório incluir o Pino.',
            ),
            const SizedBox(height: AppDimens.spaceMd),
          ],
          if (!xiaomi && !samsung)
            const _Card(
              title: 'Outros fabricantes',
              body:
                  'Procure por início automático, autostart ou apps em '
                  'suspensão nas configurações de bateria e permita o Pino. '
                  'Reiniciar o aparelho registra as cercas de novo.',
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppDimens.spaceSm),
            Text(body),
          ],
        ),
      ),
    );
  }
}
