import '../../radar/models/radar_group.dart';

/// Casa ou Trabalho, só do titular.
class SavedPlace {
  const SavedPlace({
    required this.lat,
    required this.lng,
    required this.radiusM,
    this.id,
  });

  factory SavedPlace.fromJson(Map<String, dynamic> json) => SavedPlace(
    id: json['id'] as String?,
    lat: (json['lat'] as num).toDouble(),
    lng: (json['lng'] as num).toDouble(),
    radiusM: (json['radius_m'] as num).toInt(),
  );

  static const minRadiusM = 150;
  static const maxRadiusM = 500;
  static const defaultRadiusM = 200;

  final String? id;
  final double lat;
  final double lng;
  final int radiusM;

  SavedPlace copyWith({double? lat, double? lng, int? radiusM}) => SavedPlace(
    id: id,
    lat: lat ?? this.lat,
    lng: lng ?? this.lng,
    radiusM: radiusM ?? this.radiusM,
  );
}

class CommuteGroupChoice {
  const CommuteGroupChoice({
    required this.groupId,
    required this.precision,
    this.name,
    this.kind,
  });

  factory CommuteGroupChoice.fromJson(Map<String, dynamic> json) =>
      CommuteGroupChoice(
        groupId: json['group_id'] as String,
        precision: json['precision'] as String? ?? 'exact',
        name: json['name'] as String?,
        kind: json['kind'] == null
            ? null
            : GroupKind.parse(json['kind'] as String),
      );

  final String groupId;
  final String precision;
  final String? name;
  final GroupKind? kind;

  bool get exact => precision == 'exact';

  Map<String, dynamic> toPayload() => {
    'group_id': groupId,
    'precision': precision,
  };

  CommuteGroupChoice copyWith({String? precision}) => CommuteGroupChoice(
    groupId: groupId,
    precision: precision ?? this.precision,
    name: name,
    kind: kind,
  );
}

class CommuteSession {
  const CommuteSession({
    required this.id,
    required this.direction,
    required this.startedAt,
    required this.expiresAt,
  });

  factory CommuteSession.fromJson(Map<String, dynamic> json) => CommuteSession(
    id: json['id'] as String,
    direction: json['direction'] as String,
    startedAt: DateTime.parse(json['started_at'] as String).toLocal(),
    expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
  );

  final String id;
  final String direction;
  final DateTime startedAt;
  final DateTime expiresAt;

  bool get toWork => direction == 'to_work';
  String get label => toWork ? 'Indo para o trabalho' : 'Voltando para casa';
}

/// Estado da regra no servidor (sem histórico de trajetos).
class CommuteState {
  const CommuteState({
    required this.configured,
    required this.enabled,
    this.ruleId,
    this.pausedUntil,
    this.weekdays = const [1, 2, 3, 4, 5],
    this.outboundStart,
    this.outboundEnd,
    this.inboundStart,
    this.inboundEnd,
    this.timezone = 'America/Sao_Paulo',
    this.maxDurationMinutes = 90,
    this.deviceId,
    this.devicePlatform,
    this.home,
    this.work,
    this.groups = const [],
    this.session,
  });

  factory CommuteState.fromJson(Map<String, dynamic> json) {
    final configured = json['configured'] == true;
    if (!configured) {
      return const CommuteState(configured: false, enabled: false);
    }
    return CommuteState(
      configured: true,
      enabled: json['enabled'] == true,
      ruleId: json['rule_id'] as String?,
      pausedUntil: DateTime.tryParse(
        (json['paused_until'] as String?) ?? '',
      )?.toLocal(),
      weekdays: _ints(json['weekdays']) ?? const [1, 2, 3, 4, 5],
      outboundStart: json['outbound_start'] as String?,
      outboundEnd: json['outbound_end'] as String?,
      inboundStart: json['inbound_start'] as String?,
      inboundEnd: json['inbound_end'] as String?,
      timezone: (json['timezone'] as String?) ?? 'America/Sao_Paulo',
      maxDurationMinutes: (json['max_duration_minutes'] as num?)?.toInt() ?? 90,
      deviceId: json['device_id'] as String?,
      devicePlatform: json['device_platform'] as String?,
      home: json['home'] is Map<String, dynamic>
          ? SavedPlace.fromJson(json['home'] as Map<String, dynamic>)
          : null,
      work: json['work'] is Map<String, dynamic>
          ? SavedPlace.fromJson(json['work'] as Map<String, dynamic>)
          : null,
      groups: [
        for (final raw in (json['groups'] as List<dynamic>? ?? const []))
          if (raw is Map<String, dynamic>) CommuteGroupChoice.fromJson(raw),
      ],
      session: json['session'] is Map<String, dynamic>
          ? CommuteSession.fromJson(json['session'] as Map<String, dynamic>)
          : null,
    );
  }

  static const empty = CommuteState(configured: false, enabled: false);
  static const defaultWeekdays = [1, 2, 3, 4, 5];
  static const defaultOutboundStart = '07:00:00';
  static const defaultOutboundEnd = '09:30:00';
  static const defaultInboundStart = '17:00:00';
  static const defaultInboundEnd = '19:30:00';
  static const minDurationMinutes = 30;
  static const maxDurationMinutesBound = 180;
  static const defaultDurationMinutes = 90;
  static const consentVersion = 'commute-1';

  final bool configured;
  final bool enabled;
  final String? ruleId;
  final DateTime? pausedUntil;
  final List<int> weekdays;
  final String? outboundStart;
  final String? outboundEnd;
  final String? inboundStart;
  final String? inboundEnd;
  final String timezone;
  final int maxDurationMinutes;
  final String? deviceId;
  final String? devicePlatform;
  final SavedPlace? home;
  final SavedPlace? work;
  final List<CommuteGroupChoice> groups;
  final CommuteSession? session;

  bool get paused =>
      pausedUntil != null && pausedUntil!.isAfter(DateTime.now());

  bool get tripActive =>
      session != null && session!.expiresAt.isAfter(DateTime.now());

  bool get hasWindows =>
      outboundStart != null &&
      outboundEnd != null &&
      inboundStart != null &&
      inboundEnd != null;

  static List<int>? _ints(Object? raw) {
    if (raw is! List) return null;
    return [
      for (final item in raw)
        if (item is num) item.toInt(),
    ];
  }
}

class CommuteDraft {
  CommuteDraft({
    this.home,
    this.work,
    this.enabled = false,
    this.groups = const [],
    this.weekdays = CommuteState.defaultWeekdays,
    this.useWindows = true,
    this.outboundStart = CommuteState.defaultOutboundStart,
    this.outboundEnd = CommuteState.defaultOutboundEnd,
    this.inboundStart = CommuteState.defaultInboundStart,
    this.inboundEnd = CommuteState.defaultInboundEnd,
    this.timezone = 'America/Sao_Paulo',
    this.maxDurationMinutes = CommuteState.defaultDurationMinutes,
  });

  factory CommuteDraft.fromState(CommuteState state) => CommuteDraft(
    home: state.home,
    work: state.work,
    enabled: state.enabled,
    groups: state.groups,
    weekdays: state.weekdays.isEmpty
        ? CommuteState.defaultWeekdays
        : state.weekdays,
    useWindows: state.hasWindows,
    outboundStart: state.outboundStart ?? CommuteState.defaultOutboundStart,
    outboundEnd: state.outboundEnd ?? CommuteState.defaultOutboundEnd,
    inboundStart: state.inboundStart ?? CommuteState.defaultInboundStart,
    inboundEnd: state.inboundEnd ?? CommuteState.defaultInboundEnd,
    timezone: state.timezone,
    maxDurationMinutes: state.maxDurationMinutes,
  );

  SavedPlace? home;
  SavedPlace? work;
  bool enabled;
  List<CommuteGroupChoice> groups;
  List<int> weekdays;
  bool useWindows;
  String outboundStart;
  String outboundEnd;
  String inboundStart;
  String inboundEnd;
  String timezone;
  int maxDurationMinutes;

  String? validate() {
    if (home == null || work == null) {
      return 'Marque Casa e Trabalho no mapa.';
    }
    if (groups.isEmpty) {
      return 'Escolha pelo menos um grupo para receber o trajeto.';
    }
    if (maxDurationMinutes < CommuteState.minDurationMinutes ||
        maxDurationMinutes > CommuteState.maxDurationMinutesBound) {
      return 'A duração máxima fica entre ${CommuteState.minDurationMinutes} e ${CommuteState.maxDurationMinutesBound} minutos.';
    }
    return null;
  }
}

const weekdayLabels = <int, String>{
  1: 'Seg',
  2: 'Ter',
  3: 'Qua',
  4: 'Qui',
  5: 'Sex',
  6: 'Sáb',
  7: 'Dom',
};
