-- Trajeto automático: lugares privados (Casa/Trabalho), regra, sessão única,
-- RPCs e prioridade do compartilhamento manual. Sem histórico de trajetos.

-- ---------------------------------------------------------------------------
-- Tipos e colunas
-- ---------------------------------------------------------------------------

create type public.saved_place_kind as enum ('home', 'work');
create type public.commute_direction as enum ('to_work', 'to_home');
create type public.sharing_source as enum ('manual', 'commute');

alter table public.sharing_settings
  add column source public.sharing_source not null default 'manual';

alter table public.profiles
  add column notify_commute_trips boolean not null default false;

grant update (display_name, avatar_url, birth_date, notify_commute_trips)
  on public.profiles to authenticated;

grant update (
  mode, temporary_until, paused_until, precision, show_battery,
  consent_version, source
) on public.sharing_settings to authenticated;

-- ---------------------------------------------------------------------------
-- Tabelas
-- ---------------------------------------------------------------------------

create table public.user_saved_places (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  kind public.saved_place_kind not null,
  name text not null check (char_length(name) between 1 and 40),
  center extensions.geography(point, 4326) not null,
  radius_m int not null default 200 check (radius_m between 150 and 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, kind)
);
create index user_saved_places_user_id_idx on public.user_saved_places (user_id);
create index user_saved_places_center_gist on public.user_saved_places using gist (center);

create table public.commute_rules (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users (id) on delete cascade,
  home_place_id uuid not null references public.user_saved_places (id),
  work_place_id uuid not null references public.user_saved_places (id),
  enabled boolean not null default false,
  paused_until timestamptz,
  weekdays int[] not null default '{1,2,3,4,5}',
  outbound_start time,
  outbound_end time,
  inbound_start time,
  inbound_end time,
  timezone text not null default 'America/Sao_Paulo',
  max_duration_minutes int not null default 90
    check (max_duration_minutes between 30 and 180),
  consent_version text not null default 'commute-1',
  device_id text,
  device_platform text check (device_platform in ('android', 'ios')),
  blocked_direction public.commute_direction,
  blocked_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    cardinality(weekdays) = 0
    or weekdays <@ '{1,2,3,4,5,6,7}'::int[]
  ),
  check (
    (outbound_start is null) = (outbound_end is null)
  ),
  check (
    (inbound_start is null) = (inbound_end is null)
  ),
  check (home_place_id <> work_place_id)
);

create table public.commute_rule_groups (
  rule_id uuid not null references public.commute_rules (id) on delete cascade,
  group_id uuid not null references public.groups (id) on delete cascade,
  precision public.location_precision not null default 'exact',
  primary key (rule_id, group_id)
);
create index commute_rule_groups_group_id_idx on public.commute_rule_groups (group_id);

-- Uma sessão ativa por usuário. Encerrar apaga a linha (sem histórico).
create table public.commute_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users (id) on delete cascade,
  rule_id uuid not null references public.commute_rules (id) on delete cascade,
  direction public.commute_direction not null,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  origin_place_id uuid not null references public.user_saved_places (id),
  dest_place_id uuid not null references public.user_saved_places (id),
  activated_group_ids uuid[] not null default '{}',
  check (expires_at > started_at)
);
create index commute_sessions_expires_at_idx on public.commute_sessions (expires_at);

alter table public.user_saved_places enable row level security;
alter table public.commute_rules enable row level security;
alter table public.commute_rule_groups enable row level security;
alter table public.commute_sessions enable row level security;

revoke all on public.user_saved_places, public.commute_rules,
  public.commute_rule_groups, public.commute_sessions
  from public, anon, authenticated;

-- Dono lê os próprios lugares/regra/sessão (coordenadas privadas).
create policy user_saved_places_select on public.user_saved_places
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy commute_rules_select on public.commute_rules
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy commute_rule_groups_select on public.commute_rule_groups
  for select to authenticated
  using (
    exists (
      select 1 from public.commute_rules r
      where r.id = rule_id and r.user_id = (select auth.uid())
    )
  );

create policy commute_sessions_select on public.commute_sessions
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select on public.user_saved_places, public.commute_rules,
  public.commute_rule_groups, public.commute_sessions
  to authenticated;

-- Tokens pino_ usam service_role: sem GRANT, a API HTTP não lê Casa/Trabalho.
revoke all on public.user_saved_places, public.commute_rules,
  public.commute_rule_groups, public.commute_sessions
  from service_role;

-- Sessão: escrita só por RPC. Lugares/regra: escrita só por RPC.
revoke insert, update, delete on public.user_saved_places, public.commute_rules,
  public.commute_rule_groups, public.commute_sessions
  from authenticated;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function internal.assert_adult(p_user_id uuid)
returns void
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_birth date;
begin
  select birth_date into v_birth from public.profiles where id = p_user_id;
  if v_birth is null then
    raise exception 'birth_date_required' using errcode = 'P0001';
  end if;
  if v_birth > (current_date - interval '18 years') then
    raise exception 'underage' using errcode = 'P0001';
  end if;
end;
$$;

create function internal.assert_timezone(p_tz text)
returns void
language plpgsql stable set search_path = ''
as $$
begin
  perform now() at time zone p_tz;
exception when others then
  raise exception 'invalid_timezone' using errcode = '22023';
end;
$$;

create function internal.commute_window_ok(
  p_rule public.commute_rules,
  p_direction public.commute_direction,
  p_at timestamptz
)
returns boolean
language plpgsql stable set search_path = ''
as $$
declare
  v_local timestamp;
  v_dow int;
  v_time time;
  v_start time;
  v_end time;
begin
  perform internal.assert_timezone(p_rule.timezone);
  v_local := p_at at time zone p_rule.timezone;
  v_dow := extract(isodow from v_local)::int;
  v_time := v_local::time;

  if coalesce(cardinality(p_rule.weekdays), 0) > 0
     and not (v_dow = any (p_rule.weekdays)) then
    return false;
  end if;

  if p_direction = 'to_work' then
    v_start := p_rule.outbound_start;
    v_end := p_rule.outbound_end;
  else
    v_start := p_rule.inbound_start;
    v_end := p_rule.inbound_end;
  end if;

  -- Janelas opcionais: sem horário, qualquer hora (ainda respeita o dia).
  if v_start is null or v_end is null then
    return true;
  end if;
  if v_start <= v_end then
    return v_time >= v_start and v_time <= v_end;
  end if;
  -- Janela que cruza meia-noite.
  return v_time >= v_start or v_time <= v_end;
end;
$$;

create function internal.commute_cleanup()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_row public.commute_sessions;
begin
  for v_row in
    select * from public.commute_sessions where expires_at <= now()
  loop
    perform internal.end_commute_session(v_row.user_id, 'expired', v_row.id);
  end loop;

  delete from public.notifications_outbox
  where type in (
      'commute_enabled', 'commute_changed', 'commute_started',
      'commute_arrived', 'commute_disabled'
    )
    and created_at < now() - interval '24 hours';
end;
$$;

-- Encerra a sessão ativa: só desliga o que o trajeto ligou.
create function internal.end_commute_session(
  p_user_id uuid,
  p_reason text,
  p_session_id uuid default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_session public.commute_sessions;
  v_name text;
  v_gid uuid;
begin
  if p_session_id is not null then
    select * into v_session
    from public.commute_sessions
    where id = p_session_id and user_id = p_user_id
    for update;
  else
    select * into v_session
    from public.commute_sessions
    where user_id = p_user_id
    for update;
  end if;

  if v_session.id is null then
    return jsonb_build_object('ok', true, 'ended', false, 'reason', p_reason);
  end if;

  foreach v_gid in array coalesce(v_session.activated_group_ids, '{}') loop
    update public.sharing_settings s
    set
      mode = 'off',
      temporary_until = null,
      source = 'commute'
    where s.user_id = p_user_id
      and s.group_id = v_gid
      and s.source = 'commute';
  end loop;

  if p_reason in ('manual_stop', 'integration_stop') then
    update public.commute_rules
    set
      blocked_direction = v_session.direction,
      blocked_until = v_session.expires_at,
      updated_at = now()
    where id = v_session.rule_id;
  end if;

  if p_reason = 'arrived' then
    select pr.display_name into v_name
    from public.profiles pr where pr.id = p_user_id;

    insert into public.notifications_outbox (user_id, type, payload)
    select distinct gm.user_id, 'commute_arrived', jsonb_build_object(
      'member_id', p_user_id,
      'member_name', v_name,
      'group_id', rg.group_id
    )
    from public.commute_rule_groups rg
    join public.group_members gm on gm.group_id = rg.group_id
    join public.profiles pr on pr.id = gm.user_id
    where rg.rule_id = v_session.rule_id
      and gm.user_id <> p_user_id
      and pr.notify_commute_trips
      and rg.precision = 'exact';
  end if;

  delete from public.commute_sessions where id = v_session.id;

  if not exists (
    select 1 from public.sharing_settings s
    where s.user_id = p_user_id
      and public.sharing_status(s.mode, s.temporary_until, s.paused_until) = 'sharing'
  ) then
    delete from public.last_locations where user_id = p_user_id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'ended', true,
    'reason', p_reason,
    'session_id', v_session.id
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Gatilhos: consentimento do trajeto não vira histórico de ida/volta;
-- ingest recusa prazo vencido; sair do grupo tira o grupo da regra.
-- ---------------------------------------------------------------------------

create or replace function public.log_sharing_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Trajeto automático liga/desliga sharing_settings; não registrar cada perna.
  if new.source = 'commute' then
    if new.mode = 'off' and not exists (
      select 1 from public.sharing_settings
      where user_id = new.user_id and mode <> 'off' and (group_id, user_id) <> (new.group_id, new.user_id)
    ) then
      delete from public.last_locations where user_id = new.user_id;
    end if;
    return null;
  end if;

  insert into public.consent_log (user_id, group_id, action, consent_version, details)
  values (
    new.user_id,
    new.group_id,
    case when tg_op = 'INSERT' then 'consent_given' else 'settings_changed' end,
    new.consent_version,
    jsonb_build_object(
      'mode', new.mode,
      'temporary_until', new.temporary_until,
      'paused_until', new.paused_until,
      'precision', new.precision,
      'show_battery', new.show_battery,
      'source', new.source
    )
  );

  if new.mode = 'off' and not exists (
    select 1 from public.sharing_settings
    where user_id = new.user_id and mode <> 'off' and (group_id, user_id) <> (new.group_id, new.user_id)
  ) then
    delete from public.last_locations where user_id = new.user_id;
  end if;
  return null;
end;
$$;

create or replace function public.proto_set_sharing(
  p_group_id uuid,
  p_on boolean,
  p_minutes int default null
)
returns timestamptz
language plpgsql security invoker set search_path = ''
as $$
declare
  v_mode public.sharing_mode := case
    when not p_on then 'off'
    when p_minutes is null then 'continuous'
    else 'temporary'
  end;
  v_until timestamptz := case when p_on and p_minutes is not null
    then now() + make_interval(mins => p_minutes) end;
begin
  insert into public.sharing_settings (
    group_id, user_id, mode, temporary_until, precision, consent_version, source
  )
  values (
    p_group_id, (select auth.uid()), v_mode, v_until, 'exact', 'proto-1', 'manual'
  )
  on conflict (group_id, user_id) do update set
    mode = excluded.mode,
    temporary_until = excluded.temporary_until,
    paused_until = null,
    precision = excluded.precision,
    consent_version = excluded.consent_version,
    source = 'manual';
  return v_until;
end;
$$;

create or replace function public.ingest_location(
  p_lat double precision,
  p_lng double precision,
  p_accuracy_m real default null,
  p_speed real default null,
  p_battery smallint default null,
  p_recorded_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_recorded timestamptz := least(coalesce(p_recorded_at, now()), now());
  v_prev public.last_locations;
begin
  perform internal.commute_cleanup();

  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'invalid_coordinates' using errcode = '22023';
  end if;

  -- Recusa prazo vencido (antes só olhava mode <> 'off').
  if not exists (
    select 1 from public.sharing_settings s
    where s.user_id = v_uid
      and public.sharing_status(s.mode, s.temporary_until, s.paused_until) = 'sharing'
  ) then
    return jsonb_build_object('accepted', false, 'reason', 'not_sharing');
  end if;

  select * into v_prev from public.last_locations where user_id = v_uid for update;

  if v_prev.user_id is not null then
    if v_prev.received_at > now() - interval '20 seconds' then
      return jsonb_build_object('accepted', false, 'reason', 'rate_limited');
    end if;
    if v_recorded <= v_prev.recorded_at then
      return jsonb_build_object('accepted', false, 'reason', 'stale');
    end if;
  end if;

  insert into public.last_locations (
    user_id, geog, accuracy_m, speed, battery, recorded_at, received_at
  )
  values (
    v_uid,
    extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography,
    p_accuracy_m,
    p_speed,
    p_battery,
    v_recorded,
    now()
  )
  on conflict (user_id) do update set
    geog = excluded.geog,
    accuracy_m = excluded.accuracy_m,
    speed = excluded.speed,
    battery = excluded.battery,
    recorded_at = excluded.recorded_at,
    received_at = excluded.received_at;

  return jsonb_build_object('accepted', true);
end;
$$;

create function public.handle_commute_member_removed()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.commute_rule_groups crg
  using public.commute_rules r
  where crg.rule_id = r.id
    and r.user_id = old.user_id
    and crg.group_id = old.group_id;

  update public.sharing_settings s
  set mode = 'off', temporary_until = null, source = 'commute'
  where s.user_id = old.user_id
    and s.group_id = old.group_id
    and s.source = 'commute';

  return null;
end;
$$;

create trigger group_members_commute_after_delete
  after delete on public.group_members
  for each row execute function public.handle_commute_member_removed();

-- Indicador de trajeto nas posições do grupo (sem coordenadas de Casa/Trabalho).
drop function if exists public.get_group_locations(uuid);
drop function if exists internal.get_group_locations(uuid, uuid);

create function internal.get_group_locations(p_group_id uuid, p_viewer_id uuid)
returns table (
  user_id uuid,
  display_name text,
  avatar_url text,
  role public.member_role,
  status text,
  "precision" public.location_precision,
  lat double precision,
  lng double precision,
  accuracy_m real,
  battery smallint,
  last_seen_at timestamptz,
  commute_active boolean
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_kind public.group_kind;
  v_caller_sharing boolean;
begin
  if not exists (
    select 1 from public.group_members
    where group_id = p_group_id and user_id = p_viewer_id
  ) then
    raise exception 'not_a_member' using errcode = '42501';
  end if;

  select g.kind into v_kind from public.groups g where g.id = p_group_id;
  v_caller_sharing := public.is_sharing(p_group_id, p_viewer_id);

  return query
  select
    gm.user_id,
    pr.display_name,
    pr.avatar_url,
    gm.role,
    st.status,
    s.precision,
    extensions.st_y(pt.geom),
    extensions.st_x(pt.geom),
    case when v.visible and not v.approx then l.accuracy_m end,
    case when v.visible and (v.is_self or s.show_battery) then l.battery end,
    case
      when not v.visible then null
      when v.approx then date_bin(interval '15 minutes', l.recorded_at, timestamptz '2000-01-01')
      else l.recorded_at
    end,
    v.commute
  from public.group_members gm
  join public.profiles pr on pr.id = gm.user_id
  left join public.sharing_settings s on s.group_id = gm.group_id and s.user_id = gm.user_id
  left join public.last_locations l on l.user_id = gm.user_id
  cross join lateral (
    select public.sharing_status(s.mode, s.temporary_until, s.paused_until) as status
  ) st
  cross join lateral (
    select
      gm.user_id = p_viewer_id as is_self,
      l.user_id is not null and (
        gm.user_id = p_viewer_id
        or (st.status = 'sharing' and (v_kind = 'family' or v_caller_sharing))
      ) as visible,
      gm.user_id <> p_viewer_id and s.precision = 'approx' as approx,
      exists (
        select 1 from public.commute_sessions cs
        where cs.user_id = gm.user_id and cs.expires_at > now()
      ) as commute
  ) v
  cross join lateral (
    select case
      when not v.visible then null
      when v.approx then extensions.st_snaptogrid(l.geog::extensions.geometry, 0.02)
      else l.geog::extensions.geometry
    end as geom
  ) pt
  where gm.group_id = p_group_id
  order by gm.joined_at;
end;
$$;

create function public.get_group_locations(p_group_id uuid)
returns table (
  user_id uuid,
  display_name text,
  avatar_url text,
  role public.member_role,
  status text,
  "precision" public.location_precision,
  lat double precision,
  lng double precision,
  accuracy_m real,
  battery smallint,
  last_seen_at timestamptz,
  commute_active boolean
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query
  select * from internal.get_group_locations(p_group_id, (select auth.uid()));
end;
$$;

create or replace function public.integration_group_locations(
  p_user_id uuid,
  p_group_id uuid,
  p_allowed_group_ids uuid[]
)
returns table (
  user_id uuid,
  display_name text,
  role public.member_role,
  status text,
  "precision" public.location_precision,
  lat double precision,
  lng double precision,
  accuracy_m real,
  battery smallint,
  updated_at timestamptz,
  age_seconds int
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform internal.assert_group_access(p_user_id, p_group_id, p_allowed_group_ids);

  return query
  select
    loc.user_id,
    loc.display_name,
    loc.role,
    loc.status,
    loc."precision",
    loc.lat,
    loc.lng,
    loc.accuracy_m,
    loc.battery,
    loc.last_seen_at,
    case
      when loc.last_seen_at is null then null
      else greatest(0, extract(epoch from (now() - loc.last_seen_at))::int)
    end
  from internal.get_group_locations(p_group_id, p_user_id) loc;
end;
$$;

-- sharing:stop encerra o trajeto atual e impede o reinício da mesma perna.
create or replace function public.integration_stop_sharing(
  p_user_id uuid,
  p_group_id uuid,
  p_allowed_group_ids uuid[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_count int := 0;
  v_commute jsonb;
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_group_id is not null then
    perform internal.assert_group_access(p_user_id, p_group_id, p_allowed_group_ids);
  end if;

  v_commute := internal.end_commute_session(p_user_id, 'integration_stop', null);

  update public.sharing_settings s
  set
    mode = 'off',
    temporary_until = null,
    paused_until = null,
    source = 'manual'
  where s.user_id = p_user_id
    and s.mode <> 'off'
    and (p_group_id is null or s.group_id = p_group_id)
    and (p_allowed_group_ids is null or s.group_id = any (p_allowed_group_ids))
    and exists (
      select 1 from public.group_members gm
      where gm.group_id = s.group_id and gm.user_id = p_user_id
    );

  get diagnostics v_count = row_count;
  return jsonb_build_object(
    'ok', true,
    'stopped', v_count,
    'commute_ended', coalesce(v_commute ->> 'ended', 'false')::boolean
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs do trajeto (sessão do app; nunca service_role / token pino_)
-- ---------------------------------------------------------------------------

create function public.commute_save_rule(
  p_home_lat double precision,
  p_home_lng double precision,
  p_home_radius_m int,
  p_work_lat double precision,
  p_work_lng double precision,
  p_work_radius_m int,
  p_enabled boolean,
  p_groups jsonb,
  p_weekdays int[] default '{1,2,3,4,5}',
  p_outbound_start time default null,
  p_outbound_end time default null,
  p_inbound_start time default null,
  p_inbound_end time default null,
  p_timezone text default 'America/Sao_Paulo',
  p_max_duration_minutes int default 90,
  p_device_id text default null,
  p_device_platform text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_home uuid;
  v_work uuid;
  v_rule public.commute_rules;
  v_was_enabled boolean;
  v_g jsonb;
  v_gid uuid;
  v_prec public.location_precision;
  v_kind public.group_kind;
  v_name text;
  v_action text;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.assert_adult(v_uid);
  perform internal.assert_timezone(coalesce(p_timezone, 'America/Sao_Paulo'));

  if p_home_lat is null or p_home_lng is null
     or p_work_lat is null or p_work_lng is null
     or p_home_lat not between -90 and 90 or p_work_lat not between -90 and 90
     or p_home_lng not between -180 and 180 or p_work_lng not between -180 and 180 then
    raise exception 'invalid_coordinates' using errcode = '22023';
  end if;
  if p_home_radius_m not between 150 and 500 or p_work_radius_m not between 150 and 500 then
    raise exception 'invalid_radius' using errcode = '22023';
  end if;
  if p_max_duration_minutes not between 30 and 180 then
    raise exception 'invalid_duration' using errcode = '22023';
  end if;
  if p_groups is null or jsonb_typeof(p_groups) <> 'array' or jsonb_array_length(p_groups) < 1 then
    raise exception 'groups_required' using errcode = '22023';
  end if;
  if (p_outbound_start is null) <> (p_outbound_end is null)
     or (p_inbound_start is null) <> (p_inbound_end is null) then
    raise exception 'invalid_windows' using errcode = '22023';
  end if;
  if p_device_platform is not null and p_device_platform not in ('android', 'ios') then
    raise exception 'invalid_platform' using errcode = '22023';
  end if;

  insert into public.user_saved_places (user_id, kind, name, center, radius_m, updated_at)
  values (
    v_uid, 'home', 'Casa',
    extensions.st_setsrid(extensions.st_makepoint(p_home_lng, p_home_lat), 4326)::extensions.geography,
    p_home_radius_m, now()
  )
  on conflict (user_id, kind) do update set
    center = excluded.center,
    radius_m = excluded.radius_m,
    updated_at = now()
  returning id into v_home;

  insert into public.user_saved_places (user_id, kind, name, center, radius_m, updated_at)
  values (
    v_uid, 'work', 'Trabalho',
    extensions.st_setsrid(extensions.st_makepoint(p_work_lng, p_work_lat), 4326)::extensions.geography,
    p_work_radius_m, now()
  )
  on conflict (user_id, kind) do update set
    center = excluded.center,
    radius_m = excluded.radius_m,
    updated_at = now()
  returning id into v_work;

  select * into v_rule from public.commute_rules where user_id = v_uid for update;
  v_was_enabled := coalesce(v_rule.enabled, false);

  if v_rule.id is null then
    insert into public.commute_rules (
      user_id, home_place_id, work_place_id, enabled, weekdays,
      outbound_start, outbound_end, inbound_start, inbound_end,
      timezone, max_duration_minutes, consent_version, device_id,
      device_platform, paused_until, blocked_direction, blocked_until
    )
    values (
      v_uid, v_home, v_work, p_enabled, coalesce(p_weekdays, '{}'),
      p_outbound_start, p_outbound_end, p_inbound_start, p_inbound_end,
      coalesce(p_timezone, 'America/Sao_Paulo'), p_max_duration_minutes,
      'commute-1', p_device_id, p_device_platform, null, null, null
    )
    returning * into v_rule;
  else
    update public.commute_rules r
    set
      home_place_id = v_home,
      work_place_id = v_work,
      enabled = p_enabled,
      weekdays = coalesce(p_weekdays, '{}'),
      outbound_start = p_outbound_start,
      outbound_end = p_outbound_end,
      inbound_start = p_inbound_start,
      inbound_end = p_inbound_end,
      timezone = coalesce(p_timezone, 'America/Sao_Paulo'),
      max_duration_minutes = p_max_duration_minutes,
      device_id = coalesce(p_device_id, r.device_id),
      device_platform = coalesce(p_device_platform, r.device_platform),
      blocked_direction = case when p_enabled and not v_was_enabled then null else r.blocked_direction end,
      blocked_until = case when p_enabled and not v_was_enabled then null else r.blocked_until end,
      updated_at = now()
    where r.id = v_rule.id
    returning * into v_rule;
  end if;

  delete from public.commute_rule_groups where rule_id = v_rule.id;
  for v_g in select value from jsonb_array_elements(p_groups)
  loop
    v_gid := (v_g ->> 'group_id')::uuid;
    v_prec := coalesce(v_g ->> 'precision', 'exact')::public.location_precision;
    if v_gid is null then
      raise exception 'invalid_group' using errcode = '22023';
    end if;
    if not exists (
      select 1 from public.group_members
      where group_id = v_gid and user_id = v_uid
    ) then
      raise exception 'not_a_member' using errcode = '42501';
    end if;
    select kind into v_kind from public.groups where id = v_gid;
    if v_g ->> 'precision' is null then
      v_prec := case when v_kind = 'family' then 'exact' else 'approx' end;
    end if;
    insert into public.commute_rule_groups (rule_id, group_id, precision)
    values (v_rule.id, v_gid, v_prec);
  end loop;

  if not p_enabled then
    perform internal.end_commute_session(v_uid, 'manual_stop', null);
  end if;

  if p_enabled and not v_was_enabled then
    v_action := 'commute_enabled';
  elsif not p_enabled and v_was_enabled then
    v_action := 'commute_disabled';
  else
    v_action := 'commute_changed';
  end if;

  insert into public.consent_log (user_id, group_id, action, consent_version, details)
  values (
    v_uid, null, v_action, 'commute-1',
    jsonb_build_object(
      'enabled', p_enabled,
      'max_duration_minutes', p_max_duration_minutes,
      'timezone', v_rule.timezone
    )
  );

  if v_action in ('commute_enabled', 'commute_changed') and p_enabled then
    select pr.display_name into v_name from public.profiles pr where pr.id = v_uid;
    insert into public.notifications_outbox (user_id, type, payload)
    select distinct gm.user_id, v_action, jsonb_build_object(
      'member_id', v_uid,
      'member_name', v_name,
      'group_id', rg.group_id
    )
    from public.commute_rule_groups rg
    join public.group_members gm on gm.group_id = rg.group_id
    where rg.rule_id = v_rule.id and gm.user_id <> v_uid;
  end if;

  return public.commute_get_state();
end;
$$;

create function public.commute_get_state()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_rule public.commute_rules;
  v_home public.user_saved_places;
  v_work public.user_saved_places;
  v_session public.commute_sessions;
  v_groups jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_rule from public.commute_rules where user_id = v_uid;
  if v_rule.id is null then
    return jsonb_build_object(
      'configured', false,
      'enabled', false,
      'session', null
    );
  end if;

  select * into v_home from public.user_saved_places where id = v_rule.home_place_id;
  select * into v_work from public.user_saved_places where id = v_rule.work_place_id;
  select * into v_session
  from public.commute_sessions
  where user_id = v_uid and expires_at > now();

  select coalesce(jsonb_agg(jsonb_build_object(
    'group_id', rg.group_id,
    'precision', rg.precision,
    'name', g.name,
    'kind', g.kind
  ) order by g.name), '[]'::jsonb)
  into v_groups
  from public.commute_rule_groups rg
  join public.groups g on g.id = rg.group_id
  where rg.rule_id = v_rule.id;

  return jsonb_build_object(
    'configured', true,
    'rule_id', v_rule.id,
    'enabled', v_rule.enabled,
    'paused_until', v_rule.paused_until,
    'weekdays', to_jsonb(v_rule.weekdays),
    'outbound_start', v_rule.outbound_start,
    'outbound_end', v_rule.outbound_end,
    'inbound_start', v_rule.inbound_start,
    'inbound_end', v_rule.inbound_end,
    'timezone', v_rule.timezone,
    'max_duration_minutes', v_rule.max_duration_minutes,
    'device_id', v_rule.device_id,
    'device_platform', v_rule.device_platform,
    'blocked_direction', v_rule.blocked_direction,
    'blocked_until', v_rule.blocked_until,
    'home', jsonb_build_object(
      'id', v_home.id,
      'lat', extensions.st_y(v_home.center::extensions.geometry),
      'lng', extensions.st_x(v_home.center::extensions.geometry),
      'radius_m', v_home.radius_m
    ),
    'work', jsonb_build_object(
      'id', v_work.id,
      'lat', extensions.st_y(v_work.center::extensions.geometry),
      'lng', extensions.st_x(v_work.center::extensions.geometry),
      'radius_m', v_work.radius_m
    ),
    'groups', v_groups,
    'session', case when v_session.id is null then null else jsonb_build_object(
      'id', v_session.id,
      'direction', v_session.direction,
      'started_at', v_session.started_at,
      'expires_at', v_session.expires_at
    ) end
  );
end;
$$;

create function public.commute_pause(p_until timestamptz)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  update public.commute_rules
  set paused_until = p_until, updated_at = now()
  where user_id = v_uid;

  if not found then
    raise exception 'rule_not_found' using errcode = 'P0002';
  end if;

  if p_until is not null and p_until > now() then
    perform internal.end_commute_session(v_uid, 'paused', null);
  end if;

  return public.commute_get_state();
end;
$$;

create function public.commute_start(
  p_direction public.commute_direction,
  p_event_time timestamptz default now(),
  p_device_id text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_rule public.commute_rules;
  v_session public.commute_sessions;
  v_at timestamptz := coalesce(p_event_time, now());
  v_origin uuid;
  v_dest uuid;
  v_expires timestamptz;
  v_gid uuid;
  v_prec public.location_precision;
  v_activated uuid[] := '{}';
  v_name text;
  v_status text;
begin
  perform internal.commute_cleanup();

  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.assert_adult(v_uid);

  if v_at < now() - interval '15 minutes' then
    return jsonb_build_object('started', false, 'reason', 'event_too_old');
  end if;
  if v_at > now() + interval '2 minutes' then
    v_at := now();
  end if;

  select * into v_rule from public.commute_rules where user_id = v_uid for update;
  if v_rule.id is null or not v_rule.enabled then
    return jsonb_build_object('started', false, 'reason', 'disabled');
  end if;
  if v_rule.paused_until is not null and v_rule.paused_until > now() then
    return jsonb_build_object('started', false, 'reason', 'paused');
  end if;
  if v_rule.device_id is not null and p_device_id is not null
     and v_rule.device_id <> p_device_id then
    return jsonb_build_object('started', false, 'reason', 'wrong_device');
  end if;
  if v_rule.blocked_direction is not distinct from p_direction
     and v_rule.blocked_until is not null
     and v_rule.blocked_until > now() then
    return jsonb_build_object('started', false, 'reason', 'blocked');
  end if;
  if not internal.commute_window_ok(v_rule, p_direction, v_at) then
    return jsonb_build_object('started', false, 'reason', 'outside_window');
  end if;

  select * into v_session
  from public.commute_sessions
  where user_id = v_uid
  for update;

  if v_session.id is not null then
    if v_session.expires_at <= now() then
      perform internal.end_commute_session(v_uid, 'expired', v_session.id);
      v_session := null;
    elsif v_session.direction = p_direction then
      return jsonb_build_object(
        'started', true,
        'idempotent', true,
        'session_id', v_session.id,
        'expires_at', v_session.expires_at,
        'direction', v_session.direction
      );
    else
      perform internal.end_commute_session(v_uid, 'returned', v_session.id);
    end if;
  end if;

  if p_direction = 'to_work' then
    v_origin := v_rule.home_place_id;
    v_dest := v_rule.work_place_id;
  else
    v_origin := v_rule.work_place_id;
    v_dest := v_rule.home_place_id;
  end if;
  v_expires := now() + make_interval(mins => v_rule.max_duration_minutes);

  for v_gid, v_prec in
    select rg.group_id, rg.precision
    from public.commute_rule_groups rg
    join public.group_members gm
      on gm.group_id = rg.group_id and gm.user_id = v_uid
    where rg.rule_id = v_rule.id
  loop
    select public.sharing_status(s.mode, s.temporary_until, s.paused_until)
    into v_status
    from public.sharing_settings s
    where s.group_id = v_gid and s.user_id = v_uid;

    -- Manual tem prioridade: grupo já compartilhando não é tocado.
    if v_status = 'sharing' then
      continue;
    end if;

    insert into public.sharing_settings (
      group_id, user_id, mode, temporary_until, precision,
      consent_version, source
    )
    values (
      v_gid, v_uid, 'temporary', v_expires, v_prec, 'commute-1', 'commute'
    )
    on conflict (group_id, user_id) do update set
      mode = 'temporary',
      temporary_until = v_expires,
      paused_until = null,
      precision = excluded.precision,
      consent_version = excluded.consent_version,
      source = 'commute';

    v_activated := v_activated || v_gid;
  end loop;

  insert into public.commute_sessions (
    user_id, rule_id, direction, started_at, expires_at,
    origin_place_id, dest_place_id, activated_group_ids
  )
  values (
    v_uid, v_rule.id, p_direction, now(), v_expires,
    v_origin, v_dest, v_activated
  )
  returning * into v_session;

  select pr.display_name into v_name from public.profiles pr where pr.id = v_uid;
  insert into public.notifications_outbox (user_id, type, payload)
  select distinct gm.user_id, 'commute_started', jsonb_build_object(
    'member_id', v_uid,
    'member_name', v_name,
    'group_id', rg.group_id
  )
  from public.commute_rule_groups rg
  join public.group_members gm on gm.group_id = rg.group_id
  join public.profiles pr on pr.id = gm.user_id
  where rg.rule_id = v_rule.id
    and gm.user_id <> v_uid
    and pr.notify_commute_trips;

  return jsonb_build_object(
    'started', true,
    'idempotent', false,
    'session_id', v_session.id,
    'expires_at', v_session.expires_at,
    'direction', v_session.direction,
    'activated_groups', to_jsonb(v_activated)
  );
end;
$$;

create function public.commute_location(
  p_session_id uuid,
  p_lat double precision,
  p_lng double precision,
  p_accuracy_m real default null,
  p_speed real default null,
  p_battery smallint default null,
  p_recorded_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_session public.commute_sessions;
  v_recorded timestamptz := least(coalesce(p_recorded_at, now()), now());
  v_prev public.last_locations;
  v_geog extensions.geography;
  v_dest public.user_saved_places;
  v_origin public.user_saved_places;
begin
  perform internal.commute_cleanup();

  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'invalid_coordinates' using errcode = '22023';
  end if;

  select * into v_session
  from public.commute_sessions
  where id = p_session_id and user_id = v_uid
  for update;

  if v_session.id is null then
    return jsonb_build_object('accepted', false, 'stop', true, 'reason', 'no_session');
  end if;
  if v_session.expires_at <= now() then
    perform internal.end_commute_session(v_uid, 'expired', v_session.id);
    return jsonb_build_object('accepted', false, 'stop', true, 'reason', 'expired');
  end if;

  v_geog := extensions.st_setsrid(
    extensions.st_makepoint(p_lng, p_lat), 4326
  )::extensions.geography;

  select * into v_prev from public.last_locations where user_id = v_uid for update;
  if v_prev.user_id is not null
     and v_session.started_at < now() - interval '15 seconds'
     and v_prev.received_at > now() - interval '20 seconds' then
    -- Ainda confere chegada mesmo no limite de cadência.
    null;
  else
    insert into public.last_locations (
      user_id, geog, accuracy_m, speed, battery, recorded_at, received_at
    )
    values (v_uid, v_geog, p_accuracy_m, p_speed, p_battery, v_recorded, now())
    on conflict (user_id) do update set
      geog = excluded.geog,
      accuracy_m = excluded.accuracy_m,
      speed = excluded.speed,
      battery = excluded.battery,
      recorded_at = excluded.recorded_at,
      received_at = excluded.received_at;
  end if;

  select * into v_dest from public.user_saved_places where id = v_session.dest_place_id;
  if v_dest.id is not null
     and extensions.st_dwithin(v_geog, v_dest.center, v_dest.radius_m) then
    perform internal.end_commute_session(v_uid, 'arrived', v_session.id);
    return jsonb_build_object('accepted', true, 'stop', true, 'reason', 'arrived');
  end if;

  select * into v_origin from public.user_saved_places where id = v_session.origin_place_id;
  if v_origin.id is not null
     and v_session.started_at < now() - interval '2 minutes'
     and extensions.st_dwithin(v_geog, v_origin.center, v_origin.radius_m) then
    perform internal.end_commute_session(v_uid, 'returned', v_session.id);
    return jsonb_build_object('accepted', true, 'stop', true, 'reason', 'returned');
  end if;

  return jsonb_build_object(
    'accepted', true,
    'stop', false,
    'expires_at', v_session.expires_at
  );
end;
$$;

create function public.commute_end(
  p_session_id uuid default null,
  p_reason text default 'manual_stop'
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_reason text := coalesce(nullif(p_reason, ''), 'manual_stop');
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if v_reason not in (
    'arrived', 'returned', 'manual_stop', 'paused', 'expired', 'integration_stop'
  ) then
    v_reason := 'manual_stop';
  end if;
  return internal.end_commute_session(v_uid, v_reason, p_session_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- pg_cron (se existir). Sem ele, as RPCs de leitura/envio já limpam.
-- ---------------------------------------------------------------------------

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     or exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    if not exists (select 1 from pg_extension where extname = 'pg_cron') then
      create extension pg_cron;
    end if;
    perform cron.unschedule(jobid)
    from cron.job
    where jobname = 'pino-commute-cleanup';
    perform cron.schedule(
      'pino-commute-cleanup',
      '* * * * *',
      $cron$select internal.commute_cleanup()$cron$
    );
  else
    raise notice 'pg_cron indisponível: a limpeza roda em commute_start/location/ingest_location.';
  end if;
exception when others then
  raise notice 'pg_cron não agendado: %', sqlerrm;
end $$;

-- ---------------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------------

revoke execute on function
  internal.assert_adult(uuid),
  internal.assert_timezone(text),
  internal.commute_window_ok(public.commute_rules, public.commute_direction, timestamptz),
  internal.commute_cleanup(),
  internal.end_commute_session(uuid, text, uuid),
  internal.get_group_locations(uuid, uuid)
  from public, anon, authenticated, service_role;

revoke execute on function
  public.commute_save_rule(double precision, double precision, int, double precision, double precision, int, boolean, jsonb, int[], time, time, time, time, text, int, text, text),
  public.commute_get_state(),
  public.commute_pause(timestamptz),
  public.commute_start(public.commute_direction, timestamptz, text),
  public.commute_location(uuid, double precision, double precision, real, real, smallint, timestamptz),
  public.commute_end(uuid, text)
  from public, anon, service_role;

revoke execute on function public.get_group_locations(uuid) from public, anon;

grant execute on function
  public.commute_save_rule(double precision, double precision, int, double precision, double precision, int, boolean, jsonb, int[], time, time, time, time, text, int, text, text),
  public.commute_get_state(),
  public.commute_pause(timestamptz),
  public.commute_start(public.commute_direction, timestamptz, text),
  public.commute_location(uuid, double precision, double precision, real, real, smallint, timestamptz),
  public.commute_end(uuid, text),
  public.get_group_locations(uuid)
  to authenticated;

revoke execute on function public.handle_commute_member_removed()
  from public, anon, authenticated;
