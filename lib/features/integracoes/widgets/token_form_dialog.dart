import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';
import '../../radar/models/radar_group.dart';
import '../models/integration_token.dart';

/// Formulário de criar ou editar um token: nome, permissões, grupos e validade.
class TokenFormDialog extends StatefulWidget {
  const TokenFormDialog({super.key, this.existing, required this.groups});

  final IntegrationToken? existing;
  final List<RadarGroup> groups;

  @override
  State<TokenFormDialog> createState() => _TokenFormDialogState();
}

class _TokenFormDialogState extends State<TokenFormDialog> {
  late final TextEditingController _nameController;
  late bool _location;
  late bool _stopSharing;
  late bool _tripStart;
  late bool _allGroups;
  late final Set<String> _selectedGroups;
  late int _expiresInDays;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(
      text: existing?.name.isNotEmpty == true
          ? existing!.name
          : IntegrationToken.defaultName,
    );
    _location = existing?.canReadLocation ?? false;
    _stopSharing = existing?.canStopSharing ?? false;
    _tripStart = existing?.canStartTrip ?? false;
    final restricted = existing?.allowedGroupIds;
    _allGroups = restricted == null || restricted.isEmpty;
    _selectedGroups = {...?restricted};
    _expiresInDays = IntegrationToken.defaultExpiryDays;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  List<String> get _scopes => [
    IntegrationToken.scopeRead,
    if (_location) IntegrationToken.scopeLocationRead,
    if (_stopSharing) IntegrationToken.scopeSharingStop,
    if (_tripStart) IntegrationToken.scopeTripStart,
  ];

  List<String>? get _allowedGroupIds {
    if (_allGroups) return null;
    return _selectedGroups.toList();
  }

  void _confirm() {
    final nameError = IntegrationToken.validateName(_nameController.text);
    if (nameError != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(nameError)));
      return;
    }
    if (!_allGroups && _selectedGroups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecione ao menos um grupo, ou permita todos.'),
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      IntegrationTokenDraft(
        name: _nameController.text.trim(),
        scopes: _scopes,
        allowedGroupIds: _allowedGroupIds,
        expiresInDays: _expiresInDays,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(_isEdit ? 'Editar permissões' : 'Novo token de integração'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                autofocus: !_isEdit,
                maxLength: IntegrationToken.maxNameLength,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Nome',
                  hintText: IntegrationToken.defaultName,
                ),
                onSubmitted: (_) => _confirm(),
              ),
              const SizedBox(height: AppDimens.spaceSm),
              Text('Permissões', style: theme.textTheme.labelMedium),
              const SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Leitura'),
                subtitle: Text('Ver grupos, membros, amigos e convites'),
                value: true,
                onChanged: null,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ver localização dos membros'),
                subtitle: const Text(
                  'Desligado por padrão. A última posição dos outros '
                  'membros dos grupos será enviada ao serviço ou '
                  'assistente de IA que usar este token.',
                ),
                value: _location,
                onChanged: (value) => setState(() => _location = value),
              ),
              if (_location)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppDimens.spaceSm),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.tertiarySoft,
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(AppDimens.spaceSm + 4),
                      child: Text(
                        'Atenção: a localização de outras pessoas do grupo '
                        'sai do Pino e vai para um serviço externo. Só ligue '
                        'se você confia nesse serviço e se o grupo concordar.',
                      ),
                    ),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Desligar meu compartilhamento'),
                subtitle: const Text(
                  'Permite que a integração pause o seu compartilhamento. '
                  'Nunca liga nem amplia o compartilhamento.',
                ),
                value: _stopSharing,
                onChanged: (value) => setState(() => _stopSharing = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Iniciar viagem até um destino'),
                subtitle: const Text(
                  'Desligado por padrão. O assistente pode começar '
                  'uma viagem “até chegar” no seu nome. Não cria Trajeto '
                  'automático nem lê Casa/Trabalho.',
                ),
                value: _tripStart,
                onChanged: (value) => setState(() => _tripStart = value),
              ),
              if (_tripStart)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppDimens.spaceSm),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.tertiarySoft,
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(AppDimens.spaceSm + 4),
                      child: Text(
                        'Atenção: o assistente passa a poder iniciar o '
                        'compartilhamento da sua posição em tempo real, com '
                        'precisão exata, até um destino. Você recebe um aviso '
                        'no celular e pode parar na hora. Só ligue se confiar '
                        'nesse serviço.',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: AppDimens.spaceSm),
              Text('Grupos', style: theme.textTheme.labelMedium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Todos os meus grupos'),
                value: _allGroups,
                onChanged: (value) => setState(() {
                  _allGroups = value;
                  if (value) _selectedGroups.clear();
                }),
              ),
              if (!_allGroups)
                for (final group in widget.groups)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(group.name),
                    subtitle: Text(group.kind.label),
                    value: _selectedGroups.contains(group.id),
                    onChanged: (selected) => setState(() {
                      if (selected == true) {
                        _selectedGroups.add(group.id);
                      } else {
                        _selectedGroups.remove(group.id);
                      }
                    }),
                  ),
              if (!_isEdit) ...[
                const SizedBox(height: AppDimens.spaceSm),
                Text('Validade', style: theme.textTheme.labelMedium),
                const SizedBox(height: AppDimens.spaceSm),
                Wrap(
                  spacing: AppDimens.spaceSm,
                  children: [
                    for (final days in IntegrationToken.expiryOptions)
                      ChoiceChip(
                        label: Text(IntegrationToken.expiryLabel(days)),
                        selected: _expiresInDays == days,
                        onSelected: (_) =>
                            setState(() => _expiresInDays = days),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: Text(_isEdit ? 'Salvar' : 'Gerar'),
        ),
      ],
    );
  }
}
