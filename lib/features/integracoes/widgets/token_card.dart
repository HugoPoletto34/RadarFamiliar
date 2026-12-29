import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';
import '../models/integration_token.dart';

class TokenCard extends StatelessWidget {
  const TokenCard({super.key, required this.token, this.onEdit, this.onRevoke});

  final IntegrationToken token;
  final VoidCallback? onEdit;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = token.isActive();
    final criado = formatDateTime(token.createdAt);
    final usado = formatDateTime(token.lastUsedAt);
    final expira = formatDateTime(token.expiresAt);

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.vpn_key_outlined,
                  color: active ? AppColors.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppDimens.spaceSm),
                Expanded(
                  child: Text(
                    token.name.isEmpty ? 'Sem nome' : token.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  token.isRevoked
                      ? 'Revogado'
                      : token.isExpired()
                      ? 'Expirado'
                      : 'Ativo',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: active ? AppColors.success : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.spaceSm),
            Text(
              token.maskedPrefix,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
                fontFamilyFallback: const [
                  'Courier',
                  'Courier New',
                  'monospace',
                ],
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppDimens.spaceSm),
            Wrap(
              spacing: AppDimens.spaceSm,
              runSpacing: AppDimens.spaceXs,
              children: [
                for (final scope in token.scopes)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(IntegrationToken.scopeLabel(scope)),
                    backgroundColor: scope == IntegrationToken.scopeLocationRead
                        ? AppColors.tertiarySoft
                        : AppColors.accentSoft,
                    labelStyle: theme.textTheme.labelSmall?.copyWith(
                      color: AppColors.primary,
                    ),
                    side: BorderSide.none,
                  ),
              ],
            ),
            const SizedBox(height: AppDimens.spaceSm),
            Text(
              [
                if (criado != null) 'Criado em $criado',
                if (usado != null) 'Último uso $usado',
                if (expira != null) 'Expira em $expira',
                if (token.restrictsGroups)
                  'Restrito a ${token.allowedGroupIds!.length} grupo(s)',
              ].join('\n'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (onEdit != null || onRevoke != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onEdit != null)
                    TextButton(onPressed: onEdit, child: const Text('Editar')),
                  if (onRevoke != null)
                    TextButton(
                      onPressed: onRevoke,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      child: const Text('Revogar'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
