import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/di/app_scope.dart';
import '../../../core/theme/theme.dart';
import '../../../shared/widgets/error_box.dart';
import '../../../shared/widgets/loading_view.dart';
import '../controllers/viagem_controller.dart';
import '../models/trip_models.dart';

/// Tela para buscar destino, escolher pessoas e iniciar a viagem.
class ViagemScreen extends StatefulWidget {
  const ViagemScreen({super.key, this.initialDest});

  final PlaceSuggestion? initialDest;

  @override
  State<ViagemScreen> createState() => _ViagemScreenState();
}

class _ViagemScreenState extends State<ViagemScreen> {
  ViagemController? _controller;
  late final TextEditingController _query;

  ViagemController get controller => _controller!;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialDest?.label ?? '');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final scope = AppScope.of(context);
    _controller = ViagemController(
      scope.viagemService,
      scope.placesService,
      scope.sharingCoordinator,
      scope.locationService,
      scope.trajetoNative,
      initialDest: widget.initialDest,
    )..addListener(_onChange);
    unawaited(controller.load());
  }

  void _onChange() {
    if (!mounted) return;
    if (_query.text != controller.query) {
      _query.value = TextEditingValue(
        text: controller.query,
        selection: TextSelection.collapsed(offset: controller.query.length),
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    _query.dispose();
    _controller
      ?..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  Future<void> _start() async {
    await controller.start();
    if (!mounted) return;
    if (controller.current.active && controller.error == null) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Compartilhar até chegar')),
      body: c == null || c.loading
          ? const LoadingView(mensagem: 'Carregando contatos…')
          : ListView(
              padding: const EdgeInsets.all(AppDimens.spaceLg),
              children: [
                if (c.current.active) ...[
                  _ActiveBanner(trip: c.current, onStop: c.stop),
                  const SizedBox(height: AppDimens.spaceMd),
                ],
                if (c.error != null) ...[
                  ErrorBox(mensagem: c.error!),
                  const SizedBox(height: AppDimens.spaceMd),
                ],
                Text(
                  'Quem você escolher vê sua posição exata só durante esta '
                  'viagem, até você chegar (~${c.radiusM} m do destino), '
                  'até o prazo ou até você tocar em Parar. Sem histórico.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: AppDimens.spaceMd),
                TextField(
                  controller: _query,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Destino',
                    hintText: 'Rua, número, bairro…',
                    suffixIcon: c.searching
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : IconButton(
                            tooltip: 'Buscar',
                            onPressed: c.submitSearch,
                            icon: const Icon(Icons.search),
                          ),
                  ),
                  onChanged: c.setQuery,
                  onSubmitted: (_) => c.submitSearch(),
                ),
                if (c.searchHint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppDimens.spaceSm),
                    child: Text(
                      c.searchHint!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (c.suggestions.isNotEmpty)
                  ...c.suggestions.map(
                    (s) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.place_outlined),
                      title: Text(s.label),
                      onTap: () => c.pickSuggestion(s),
                    ),
                  ),
                if (c.recents.isNotEmpty && c.dest == null) ...[
                  const SizedBox(height: AppDimens.spaceSm),
                  Text(
                    'Recentes neste aparelho',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  ...c.recents.map(
                    (s) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text(s.label),
                      onTap: () => c.pickRecent(s),
                    ),
                  ),
                ],
                if (c.dest != null) ...[
                  const SizedBox(height: AppDimens.spaceMd),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.flag_outlined,
                      color: AppColors.tertiaryDark,
                    ),
                    title: Text(c.dest!.label),
                    subtitle: Text(
                      c.eta == null
                          ? 'Chegada prevista ao iniciar'
                          : 'Chegada prevista ~${formatEtaClock(c.eta)}',
                    ),
                  ),
                ],
                const SizedBox(height: AppDimens.spaceMd),
                Text(
                  'Quem pode ver',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  'Só pessoas dos seus grupos e amigos aceitos. '
                  'Quem saiu do grupo ou está bloqueado não aparece.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (c.contacts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: AppDimens.spaceSm),
                    child: Text(
                      'Nenhum contato ainda. Convide alguém primeiro.',
                    ),
                  )
                else
                  ...c.contacts.map(
                    (p) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: c.selectedIds.contains(p.userId),
                      onChanged: (_) => c.toggleRecipient(p.userId),
                      title: Text(p.displayName),
                    ),
                  ),
                const SizedBox(height: AppDimens.spaceMd),
                Text(
                  'Duração máxima: ${c.maxMinutes} min',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                Slider(
                  min: DestinationTrip.minMinutes.toDouble(),
                  max: DestinationTrip.maxDurationMinutes.toDouble(),
                  divisions:
                      (DestinationTrip.maxDurationMinutes -
                          DestinationTrip.minMinutes) ~/
                      15,
                  value: c.maxMinutes.toDouble(),
                  label: '${c.maxMinutes} min',
                  onChanged: (v) => c.setMinutes(v.round()),
                ),
                Text(
                  'Raio de chegada: ${c.radiusM} m',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                Slider(
                  min: DestinationTrip.minRadiusM.toDouble(),
                  max: DestinationTrip.maxRadiusM.toDouble(),
                  divisions:
                      (DestinationTrip.maxRadiusM -
                          DestinationTrip.minRadiusM) ~/
                      50,
                  value: c.radiusM.toDouble(),
                  label: '${c.radiusM} m',
                  onChanged: (v) => c.setRadius(v.round()),
                ),
                const SizedBox(height: AppDimens.spaceMd),
                FilledButton(
                  onPressed: c.canStart ? _start : null,
                  child: Text(
                    c.starting ? 'Iniciando…' : 'Começar a compartilhar',
                  ),
                ),
              ],
            ),
    );
  }
}

class _ActiveBanner extends StatelessWidget {
  const _ActiveBanner({required this.trip, required this.onStop});

  final DestinationTrip trip;
  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    final eta = trip.etaLabel();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.accentSoft,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              trip.waitingDevice
                  ? 'Aguardando o aparelho iniciar o rastreamento.'
                  : 'Indo para ${trip.destLabel ?? 'o destino'}'
                        '${eta.isEmpty ? '' : ' · chegada ~$eta'}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: AppDimens.spaceSm),
            OutlinedButton(onPressed: onStop, child: const Text('Parar')),
          ],
        ),
      ),
    );
  }
}
