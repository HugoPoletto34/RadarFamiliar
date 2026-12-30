/// Token de integração (`pino_…`) para automações e assistentes.
/// A lista nunca contém o segredo completo.
class IntegrationToken {
  const IntegrationToken({
    required this.id,
    required this.name,
    required this.tokenPrefix,
    required this.scopes,
    this.allowedGroupIds,
    this.createdAt,
    this.lastUsedAt,
    this.expiresAt,
    this.revokedAt,
  });

  static const defaultName = 'assistente-pino';
  static const warning =
      'Guarde este token agora; ele não será exibido novamente.';
  static const maxNameLength = 120;
  static const maxActive = 25;

  static const scopeRead = 'read';
  static const scopeLocationRead = 'location:read';
  static const scopeSharingStop = 'sharing:stop';
  static const scopeTripStart = 'trip:start';

  static const expiryOptions = [30, 90, 365];
  static const defaultExpiryDays = 90;

  final String id;
  final String name;
  final String tokenPrefix;
  final List<String> scopes;
  final List<String>? allowedGroupIds;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;
  final DateTime? expiresAt;
  final DateTime? revokedAt;

  bool get isRevoked => revokedAt != null;

  bool isExpired([DateTime? now]) {
    final until = expiresAt;
    if (until == null) return false;
    return (now ?? DateTime.now()).isAfter(until);
  }

  bool isActive([DateTime? now]) => !isRevoked && !isExpired(now);

  bool get canRead => scopes.contains(scopeRead);
  bool get canReadLocation => scopes.contains(scopeLocationRead);
  bool get canStopSharing => scopes.contains(scopeSharingStop);
  bool get canStartTrip => scopes.contains(scopeTripStart);

  bool get restrictsGroups =>
      allowedGroupIds != null && allowedGroupIds!.isNotEmpty;

  /// Prefixo mascarado, ex.: `pino_xxxxxxxx…`.
  String get maskedPrefix {
    final value = tokenPrefix.trim();
    if (value.isEmpty) return '';
    if (value.endsWith('…') || value.endsWith('...')) return value;
    return '$value…';
  }

  factory IntegrationToken.fromRow(Map<String, dynamic> row) {
    return IntegrationToken(
      id: row['id'] as String? ?? '',
      name: row['name'] as String? ?? '',
      tokenPrefix: row['token_prefix'] as String? ?? '',
      scopes: stringListOf(row['scopes']),
      allowedGroupIds: optionalStringList(row['allowed_group_ids']),
      createdAt: dateOf(row['created_at']),
      lastUsedAt: dateOf(row['last_used_at']),
      expiresAt: dateOf(row['expires_at']),
      revokedAt: dateOf(row['revoked_at']),
    );
  }

  static String? validateName(String raw) {
    final name = raw.trim();
    if (name.isEmpty) return 'Informe um nome para o token.';
    if (name.length > maxNameLength) {
      return 'O nome pode ter no máximo $maxNameLength caracteres.';
    }
    return null;
  }

  static String scopeLabel(String scope) => switch (scope) {
    scopeRead => 'Leitura',
    scopeLocationRead => 'Ver localização',
    scopeSharingStop => 'Desligar compartilhamento',
    scopeTripStart => 'Iniciar viagem até um destino',
    _ => scope,
  };

  static String expiryLabel(int days) => switch (days) {
    30 => '30 dias',
    90 => '90 dias',
    365 => '1 ano',
    _ => '$days dias',
  };
}

/// Resposta de criação: o plaintext só aparece nesta vez.
class CreatedIntegrationToken {
  const CreatedIntegrationToken({
    required this.id,
    required this.name,
    required this.token,
    required this.tokenPrefix,
    required this.scopes,
    required this.warning,
    this.allowedGroupIds,
    this.expiresAt,
    this.createdAt,
  });

  final String id;
  final String name;
  final String token;
  final String tokenPrefix;
  final List<String> scopes;
  final List<String>? allowedGroupIds;
  final DateTime? expiresAt;
  final DateTime? createdAt;
  final String warning;

  factory CreatedIntegrationToken.fromRow(Map<String, dynamic> row) {
    final aviso = row['warning'] as String?;
    return CreatedIntegrationToken(
      id: row['id'] as String? ?? '',
      name: row['name'] as String? ?? '',
      token: row['token'] as String? ?? '',
      tokenPrefix: row['token_prefix'] as String? ?? '',
      scopes: stringListOf(row['scopes']),
      allowedGroupIds: optionalStringList(row['allowed_group_ids']),
      expiresAt: dateOf(row['expires_at']),
      createdAt: dateOf(row['created_at']),
      warning: (aviso != null && aviso.trim().isNotEmpty)
          ? aviso
          : IntegrationToken.warning,
    );
  }
}

/// Rascunho do formulário de criar/editar token.
class IntegrationTokenDraft {
  const IntegrationTokenDraft({
    required this.name,
    required this.scopes,
    this.allowedGroupIds,
    this.expiresInDays = IntegrationToken.defaultExpiryDays,
  });

  final String name;
  final List<String> scopes;
  final List<String>? allowedGroupIds;
  final int expiresInDays;
}

List<String> stringListOf(dynamic raw) {
  if (raw is List) {
    return raw.map((e) => e.toString()).toList();
  }
  return const [];
}

List<String>? optionalStringList(dynamic raw) {
  if (raw == null) return null;
  if (raw is List) {
    return raw.map((e) => e.toString()).toList();
  }
  return null;
}

DateTime? dateOf(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw);
  return null;
}

String? formatDateTime(DateTime? value) {
  if (value == null) return null;
  final d = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}
