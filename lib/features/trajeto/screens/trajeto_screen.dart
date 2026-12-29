import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/di/app_scope.dart';
import '../../../core/location/location_service.dart';
import '../../../core/theme/theme.dart';
import '../../../shared/widgets/error_box.dart';
import '../../../shared/widgets/loading_view.dart';
import '../../radar/models/radar_group.dart';
import '../controllers/trajeto_controller.dart';
import '../models/commute_models.dart';
import '../services/trajeto_service.dart';
import 'oem_battery_screen.dart';
import 'place_picker_screen.dart';
import 'trajeto_disclosure_screen.dart';

class TrajetoScreen extends StatefulWidget {
  const TrajetoScreen({super.key});

  @override
  State<TrajetoScreen> createState() => _TrajetoScreenState();
}

class _TrajetoScreenState extends State<TrajetoScreen> {
  TrajetoController? _controller;

  TrajetoController get controller => _controller!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final scope = AppScope.of(context);
    _controller = TrajetoController(
      scope.trajetoService,
      scope.sharingCoordinator,
      scope.locationService,
      scope.trajetoNative,
      scope.radarService.myGroups,
    )..addListener(_onChange);
    unawaited(controller.load());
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
      ).showSnackBar(SnackBar(content: Text(trajetoErrorMessage(e))));
    }
  }

  Future<void> _pick(bool home) async {
    final c = controller;
    final chosen = await Navigator.of(context).push<SavedPlace>(
      MaterialPageRoute(
        builder: (_) => PlacePickerScreen(
          title: home ? 'Casa' : 'Trabalho',
          initial: home ? c.draft.home : c.draft.work,
        ),
      ),
    );
    if (chosen == null) return;
    if (home) {
      c.setHome(chosen);
    } else {
      c.setWork(chosen);
    }
  }

  Future<TimeOfDay?> _pickTime(TimeOfDay initial) {
    return showTimePicker(context: context, initialTime: initial);
  }

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

  TimeOfDay _parse(String raw) {
    final parts = raw.split(':');
    return TimeOfDay(
      hour: int.tryParse(parts[0]) ?? 0,
      minute: int.tryParse(parts.elementAt(1)) ?? 0,
    );
  }

  Future<bool> _enableFlow() async {
    final agreed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const TrajetoDisclosureScreen()),
    );
    if (agreed != true || !mounted) return false;
    final ok = await controller.ensureBackgroundPermission();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sem localização “o tempo todo” o trajeto automático fica desligado.',
          ),
        ),
      );
    }
    return ok;
  }

  Future<void> _save(bool enabled) async {
    if (enabled) {
      final ok = await _enableFlow();
      if (!ok) return;
    }
    await _run(() async {
      await controller.save(enabled: enabled);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? 'Trajeto automático ligado neste aparelho.'
                : 'Trajeto automático desligado.',
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Trajeto automático')),
      body: c == null || c.loading
          ? const LoadingView(mensagem: 'Carregando o trajeto automático…')
          : ListView(
              padding: const EdgeInsets.all(AppDimens.spaceLg),
              children: [
                if (c.error != null) ...[
                  ErrorBox(mensagem: c.error!),
                  const SizedBox(height: AppDimens.spaceMd),
                ],
                Text(
                  'Compartilha a sua posição ao ir e voltar do trabalho, '
                  'com pouca bateria, sem abrir o app. Desligado por padrão.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (c.state.tripActive) ...[
                  const SizedBox(height: AppDimens.spaceMd),
                  _TripBanner(
                    label: c.state.session!.label,
                    onStop: () => unawaited(_run(c.stopTrip)),
                  ),
                ],
                if (c.otherDevice) ...[
                  const SizedBox(height: AppDimens.spaceMd),
                  const ErrorBox(
                    mensagem:
                        'O trajeto automático está em outro aparelho. '
                        'Salvar aqui transfere a automação para este.',
                  ),
                ],
                if (c.state.paused) ...[
                  const SizedBox(height: AppDimens.spaceMd),
                  Text(
                    'Pausado até hoje à noite.',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
                const SizedBox(height: AppDimens.spaceLg),
                _PlaceTile(
                  title: 'Casa',
                  place: c.draft.home,
                  onTap: () => unawaited(_pick(true)),
                ),
                _PlaceTile(
                  title: 'Trabalho',
                  place: c.draft.work,
                  onTap: () => unawaited(_pick(false)),
                ),
                const SizedBox(height: AppDimens.spaceMd),
                Text('Grupos', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppDimens.spaceSm),
                if (c.groups.isEmpty)
                  const Text('Crie um grupo para receber o trajeto.')
                else
                  for (final g in c.groups) _GroupTile(controller: c, group: g),
                const SizedBox(height: AppDimens.spaceMd),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Restringir a horários'),
                  subtitle: const Text(
                    'Sugestão: dias úteis, ida 7h–9h30 e volta 17h–19h30.',
                  ),
                  value: c.draft.useWindows,
                  onChanged: c.setUseWindows,
                ),
                if (c.draft.useWindows) ...[
                  Wrap(
                    spacing: AppDimens.spaceSm,
                    children: [
                      for (final day in weekdayLabels.entries)
                        FilterChip(
                          label: Text(day.value),
                          selected: c.draft.weekdays.contains(day.key),
                          onSelected: (_) => c.toggleWeekday(day.key),
                        ),
                    ],
                  ),
                  _TimeRow(
                    label: 'Ida',
                    start: _parse(c.draft.outboundStart),
                    end: _parse(c.draft.outboundEnd),
                    onStart: () async {
                      final t = await _pickTime(_parse(c.draft.outboundStart));
                      if (t != null) {
                        c.setTime(outbound: true, start: true, hhmmss: _fmt(t));
                      }
                    },
                    onEnd: () async {
                      final t = await _pickTime(_parse(c.draft.outboundEnd));
                      if (t != null) {
                        c.setTime(
                          outbound: true,
                          start: false,
                          hhmmss: _fmt(t),
                        );
                      }
                    },
                  ),
                  _TimeRow(
                    label: 'Volta',
                    start: _parse(c.draft.inboundStart),
                    end: _parse(c.draft.inboundEnd),
                    onStart: () async {
                      final t = await _pickTime(_parse(c.draft.inboundStart));
                      if (t != null) {
                        c.setTime(
                          outbound: false,
                          start: true,
                          hhmmss: _fmt(t),
                        );
                      }
                    },
                    onEnd: () async {
                      final t = await _pickTime(_parse(c.draft.inboundEnd));
                      if (t != null) {
                        c.setTime(
                          outbound: false,
                          start: false,
                          hhmmss: _fmt(t),
                        );
                      }
                    },
                  ),
                ],
                const SizedBox(height: AppDimens.spaceMd),
                Text(
                  'Duração máxima: ${c.draft.maxDurationMinutes} min',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Slider(
                  value: c.draft.maxDurationMinutes.toDouble(),
                  min: CommuteState.minDurationMinutes.toDouble(),
                  max: CommuteState.maxDurationMinutesBound.toDouble(),
                  divisions: 15,
                  label: '${c.draft.maxDurationMinutes} min',
                  onChanged: (v) => c.setDuration(v.round()),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Avisar quando alguém do grupo fizer o trajeto',
                  ),
                  subtitle: const Text(
                    'Desligado por padrão. Chegada nunca no modo aproximado.',
                  ),
                  value: c.notifyTrips,
                  onChanged: (v) => unawaited(c.setNotifyTrips(v)),
                ),
                if (c.locationAccess != null &&
                    c.locationAccess != LocationAccess.granted)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.gps_off),
                    title: const Text('Trajeto automático indisponível'),
                    subtitle: const Text(
                      'Permita localização o tempo todo para as cercas funcionarem.',
                    ),
                    trailing: TextButton(
                      onPressed: c.openSettings,
                      child: const Text('Ajustar'),
                    ),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.battery_saver_outlined),
                  title: const Text('Ajuda de bateria (Xiaomi, Samsung)'),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          OemBatteryScreen(manufacturer: c.manufacturer),
                    ),
                  ),
                ),
                const SizedBox(height: AppDimens.spaceLg),
                FilledButton(
                  onPressed: c.saving ? null : () => unawaited(_save(true)),
                  child: Text(
                    c.state.enabled
                        ? 'Salvar alterações'
                        : 'Ativar trajeto automático',
                  ),
                ),
                if (c.state.enabled) ...[
                  const SizedBox(height: AppDimens.spaceSm),
                  OutlinedButton(
                    onPressed: c.saving
                        ? null
                        : () => unawaited(
                            _run(c.state.paused ? c.clearPause : c.pauseToday),
                          ),
                    child: Text(
                      c.state.paused ? 'Retomar hoje' : 'Pausar hoje',
                    ),
                  ),
                  TextButton(
                    onPressed: c.saving ? null : () => unawaited(_save(false)),
                    child: const Text('Desativar'),
                  ),
                ],
              ],
            ),
    );
  }
}

class _PlaceTile extends StatelessWidget {
  const _PlaceTile({
    required this.title,
    required this.place,
    required this.onTap,
  });

  final String title;
  final SavedPlace? place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = place == null
        ? 'Toque para marcar no mapa'
        : 'Raio ${place!.radiusM} m';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(title == 'Casa' ? Icons.home_outlined : Icons.work_outline),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.controller, required this.group});

  final TrajetoController controller;
  final RadarGroup group;

  @override
  Widget build(BuildContext context) {
    final selected = controller.groupSelected(group.id);
    return Column(
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(group.name),
          subtitle: Text(group.kind.label),
          value: selected,
          onChanged: (v) => controller.toggleGroup(group, v ?? false),
        ),
        if (selected)
          SwitchListTile(
            contentPadding: const EdgeInsets.only(left: AppDimens.spaceLg),
            title: const Text('Localização exata'),
            subtitle: const Text('Desligado = aproximada (~2 km)'),
            value: controller.groupExact(group.id),
            onChanged: (v) => controller.setPrecision(group.id, v),
          ),
      ],
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({
    required this.label,
    required this.start,
    required this.end,
    required this.onStart,
    required this.onEnd,
  });

  final String label;
  final TimeOfDay start;
  final TimeOfDay end;
  final VoidCallback onStart;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.spaceSm),
      child: Row(
        children: [
          SizedBox(width: 48, child: Text(label)),
          TextButton(onPressed: onStart, child: Text(start.format(context))),
          const Text('até'),
          TextButton(onPressed: onEnd, child: Text(end.format(context))),
        ],
      ),
    );
  }
}

class _TripBanner extends StatelessWidget {
  const _TripBanner({required this.label, required this.onStop});

  final String label;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.accentSoft,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.spaceMd),
        child: Row(
          children: [
            const Icon(Icons.route, color: AppColors.primary),
            const SizedBox(width: AppDimens.spaceSm),
            Expanded(
              child: Text(
                'Trajeto automático · $label',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton(onPressed: onStop, child: const Text('Parar')),
          ],
        ),
      ),
    );
  }
}
