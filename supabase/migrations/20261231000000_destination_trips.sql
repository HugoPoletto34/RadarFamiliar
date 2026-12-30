-- Compartilhar até chegar: uma sessão de destino por usuário, destinatários
-- por pessoa, sem histórico. Tokens pino_ só com scope trip:start; nunca
-- leem Casa/Trabalho.

-- ---------------------------------------------------------------------------
-- Tipos, tabelas
-- ---------------------------------------------------------------------------

create type public.destination_trip_status as enum ('waiting_device', 'active');
create type public.destination_trip_source as enum ('app', 'integration');

create table public.destination_trips (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users (id) on delete cascade,
  dest extensions.geography(Point, 4326) not null,
  dest_label text not null check (char_length(dest_label) between 1 and 160),
  dest_radius_m int not null default 200
    check (dest_radius_m between 100 and 500),
  max_duration_minutes int not null default 180
    check (max_duration_minutes between 15 and 360),
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  waiting_until timestamptz not null,
  status public.destination_trip_status not null default 'waiting_device',
  source public.destination_trip_source not null default 'app',
  eta_at timestamptz,
  device_id text,
  check (expires_at > started_at),
  check (waiting_until <= expires_at)
);
create index destination_trips_expires_idx on public.destination_trips (expires_at);

create table public.destination_trip_recipients (
  trip_id uuid not null references public.destination_trips (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  primary key (trip_id, user_id)
);
create index destination_trip_recipients_user_idx
  on public.destination_trip_recipients (user_id);

create table internal.places_search_rate (
  user_id uuid primary key references auth.users (id) on delete cascade,
  window_start timestamptz not null default now(),
  count int not null default 0 check (count >= 0)
);

alter table public.destination_trips enable row level security;
alter table public.destination_trip_recipients enable row level security;

revoke all on public.destination_trips, public.destination_trip_recipients
  from public, anon, authenticated, service_role;

create policy destination_trips_select on public.destination_trips
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy destination_trip_recipients_select
  on public.destination_trip_recipients
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or exists (
      select 1 from public.destination_trips t
      where t.id = trip_id and t.user_id = (select auth.uid())
    )
  );

grant select on public.destination_trips, public.destination_trip_recipients
  to authenticated;
revoke insert, update, delete
  on public.destination_trips, public.destination_trip_recipients
  from authenticated;
revoke all on internal.places_search_rate
  from public, anon, authenticated, service_role;

-- Scope trip:start nos tokens (sem abrir Casa/Trabalho).
alter table internal.integration_tokens
  drop constraint if exists integration_tokens_scopes_check;
alter table internal.integration_tokens
  add constraint integration_tokens_scopes_check check (
    scopes <@ array['read', 'location:read', 'sharing:stop', 'trip:start']::text[]
    and 'read' = any (scopes)
  );

create or replace function internal.normalize_integration_scopes(p_scopes text[])
returns text[]
language plpgsql immutable set search_path = ''
as $$
declare
  v_allowed constant text[] :=
    array['read', 'location:read', 'sharing:stop', 'trip:start'];
  v_src text[];
  v_out text[] := '{}';
  v_s text;
begin
  v_src := coalesce(p_scopes, array['read']);
  if coalesce(array_length(v_src, 1), 0) = 0 then
    v_src := array['read'];
  end if;
  foreach v_s in array v_src loop
    v_s := lower(trim(v_s));
    if v_s = '' then continue; end if;
    if not (v_s = any (v_allowed)) then
      raise exception 'invalid_scopes' using errcode = '22023';
    end if;
    if not (v_s = any (v_out)) then
      v_out := v_out || v_s;
    end if;
  end loop;
  if coalesce(array_length(v_out, 1), 0) = 0 then
    v_out := array['read'];
  elsif not ('read' = any (v_out)) then
    v_out := array['read'] || v_out;
  end if;
  return array(
    select s from unnest(v_allowed) as s where s = any (v_out)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Contatos e sessão única
-- ---------------------------------------------------------------------------

create function internal.is_share_contact(p_owner uuid, p_other uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_owner is not null and p_other is not null and p_owner <> p_other and (
    exists (
      select 1 from public.friendships f
      where f.status = 'accepted'
        and (
          (f.requester_id = p_owner and f.addressee_id = p_other)
          or (f.requester_id = p_other and f.addressee_id = p_owner)
        )
    )
    or exists (
      select 1 from public.group_members a
      join public.group_members b on b.group_id = a.group_id
      where a.user_id = p_owner and b.user_id = p_other
    )
  );
$$;

create function internal.has_active_trip(p_user_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.commute_sessions where user_id = p_user_id
  ) or exists (
    select 1 from public.destination_trips where user_id = p_user_id
  );
$$;

create function internal.destination_trip_visible(p_traveler uuid, p_viewer uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.destination_trips t
    where t.user_id = p_traveler
      and t.expires_at > now()
      and t.status = 'active'
      and (
        p_viewer = p_traveler
        or exists (
          select 1 from public.destination_trip_recipients r
          where r.trip_id = t.id and r.user_id = p_viewer
        )
      )
  );
$$;

create function internal.eta_at(
  p_from extensions.geography,
  p_to extensions.geography,
  p_speed real
)
returns timestamptz
language plpgsql immutable set search_path = ''
as $$
declare
  v_meters double precision;
  v_speed double precision;
begin
  v_meters := extensions.st_distance(p_from, p_to);
  v_speed := case
    when p_speed is not null and p_speed >= 1 then p_speed::double precision
    else 8.33
  end;
  return now() + make_interval(secs => greatest(30, v_meters / v_speed)::int);
end;
$$;

create function internal.end_destination_trip(p_user_id uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_trip public.destination_trips;
  v_name text;
  v_type text;
begin
  select * into v_trip
  from public.destination_trips
  where user_id = p_user_id
  for update;
  if v_trip.id is null then
    return jsonb_build_object('ok', true, 'ended', false, 'reason', p_reason);
  end if;

  select pr.display_name into v_name from public.profiles pr where pr.id = p_user_id;
  v_type := case
    when p_reason = 'arrived' then 'destination_trip_arrived'
    else 'destination_trip_ended'
  end;

  insert into public.notifications_outbox (user_id, type, payload)
  select r.user_id, v_type, jsonb_build_object(
    'member_id', p_user_id,
    'member_name', v_name,
    'dest_label', v_trip.dest_label,
    'reason', p_reason
  )
  from public.destination_trip_recipients r
  where r.trip_id = v_trip.id;

  delete from public.destination_trips where id = v_trip.id;

  if not exists (
    select 1 from public.sharing_settings s
    where s.user_id = p_user_id
      and public.sharing_status(s.mode, s.temporary_until, s.paused_until) = 'sharing'
  ) and not exists (
    select 1 from public.commute_sessions cs where cs.user_id = p_user_id
  ) then
    delete from public.last_locations where user_id = p_user_id;
  end if;

  return jsonb_build_object('ok', true, 'ended', true, 'reason', p_reason);
end;
$$;

create or replace function internal.commute_cleanup()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_row public.commute_sessions;
  v_trip public.destination_trips;
begin
  for v_row in
    select * from public.commute_sessions where expires_at <= now()
  loop
    perform internal.end_commute_session(v_row.user_id, 'expired', v_row.id);
  end loop;

  for v_trip in
    select * from public.destination_trips
    where expires_at <= now()
       or (status = 'waiting_device' and waiting_until <= now())
  loop
    perform internal.end_destination_trip(
      v_trip.user_id,
      case
        when v_trip.status = 'waiting_device' and v_trip.waiting_until <= now()
          then 'no_device'
        else 'expired'
      end
    );
  end loop;

  delete from public.notifications_outbox
  where type in (
      'commute_enabled', 'commute_changed', 'commute_started',
      'commute_arrived', 'commute_disabled',
      'destination_trip_started', 'destination_trip_arrived',
      'destination_trip_ended', 'destination_trip_device'
    )
    and created_at < now() - interval '24 hours';
end;
$$;

-- ---------------------------------------------------------------------------
-- Visibilidade: destinatário vê o viajante (exato) durante a viagem
-- ---------------------------------------------------------------------------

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
    case when v.dest_trip then 'exact'::public.location_precision else s.precision end,
    extensions.st_y(pt.geom),
    extensions.st_x(pt.geom),
    case when v.visible and not v.approx then l.accuracy_m end,
    case when v.visible and (v.is_self or s.show_battery) then l.battery end,
    case
      when not v.visible then null
      when v.approx then date_bin(interval '15 minutes', l.recorded_at, timestamptz '2000-01-01')
      else l.recorded_at
    end,
    v.commute or v.dest_trip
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
      exists (
        select 1 from public.commute_sessions cs
        where cs.user_id = gm.user_id and cs.expires_at > now()
      ) as commute,
      internal.destination_trip_visible(gm.user_id, p_viewer_id) as dest_trip
  ) flags
  cross join lateral (
    select
      flags.is_self,
      flags.commute,
      flags.dest_trip,
      l.user_id is not null and (
        flags.is_self
        or flags.dest_trip
        or (st.status = 'sharing' and (v_kind = 'family' or v_caller_sharing))
      ) as visible,
      gm.user_id <> p_viewer_id
        and not flags.dest_trip
        and s.precision = 'approx' as approx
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

-- sharing:stop também encerra a viagem de destino.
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
  v_dest jsonb;
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_group_id is not null then
    perform internal.assert_group_access(p_user_id, p_group_id, p_allowed_group_ids);
  end if;

  v_commute := internal.end_commute_session(p_user_id, 'integration_stop', null);
  v_dest := internal.end_destination_trip(p_user_id, 'integration_stop');

  update public.sharing_settings s
  set mode = 'off', temporary_until = null, paused_until = null, source = 'manual'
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
    'commute_ended', coalesce(v_commute ->> 'ended', 'false')::boolean,
    'trip_ended', coalesce(v_dest ->> 'ended', 'false')::boolean
  );
end;
$$;

-- commute_start recusa se já há viagem de destino.
create or replace function public.commute_start(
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
  if exists (select 1 from public.destination_trips where user_id = v_uid) then
    return jsonb_build_object('started', false, 'reason', 'other_trip');
  end if;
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
  select * into v_session from public.commute_sessions where user_id = v_uid;
  if v_session.id is not null then
    if v_session.direction = p_direction then
      return jsonb_build_object(
        'started', true, 'idempotent', true, 'session_id', v_session.id,
        'expires_at', v_session.expires_at
      );
    end if;
    return jsonb_build_object('started', false, 'reason', 'other_direction');
  end if;
  if p_direction = 'to_work' then
    v_origin := v_rule.home_place_id;
    v_dest := v_rule.work_place_id;
  else
    v_origin := v_rule.work_place_id;
    v_dest := v_rule.home_place_id;
  end if;
  v_expires := v_at + make_interval(mins => v_rule.max_duration_minutes);
  for v_gid, v_prec in
    select rg.group_id, rg.precision from public.commute_rule_groups rg
    where rg.rule_id = v_rule.id
  loop
    select public.sharing_status(s.mode, s.temporary_until, s.paused_until)
      into v_status
    from public.sharing_settings s
    where s.group_id = v_gid and s.user_id = v_uid;
    if v_status = 'sharing' then
      continue;
    end if;
    insert into public.sharing_settings (
      group_id, user_id, mode, temporary_until, precision,
      consent_version, source
    ) values (
      v_gid, v_uid, 'temporary', v_expires, v_prec, 'commute-1', 'commute'
    )
    on conflict (group_id, user_id) do update set
      mode = 'temporary',
      temporary_until = excluded.temporary_until,
      paused_until = null,
      precision = excluded.precision,
      source = 'commute'
    where public.sharing_status(
      public.sharing_settings.mode,
      public.sharing_settings.temporary_until,
      public.sharing_settings.paused_until
    ) <> 'sharing'
       or public.sharing_settings.source = 'commute';
    if found then
      v_activated := v_activated || v_gid;
    end if;
  end loop;
  insert into public.commute_sessions (
    user_id, rule_id, direction, started_at, expires_at,
    origin_place_id, dest_place_id, activated_group_ids
  ) values (
    v_uid, v_rule.id, p_direction, v_at, v_expires, v_origin, v_dest, v_activated
  )
  returning * into v_session;
  select pr.display_name into v_name from public.profiles pr where pr.id = v_uid;
  insert into public.notifications_outbox (user_id, type, payload)
  select distinct gm.user_id, 'commute_started', jsonb_build_object(
    'member_id', v_uid, 'member_name', v_name, 'group_id', rg.group_id
  )
  from public.commute_rule_groups rg
  join public.group_members gm on gm.group_id = rg.group_id
  join public.profiles pr on pr.id = gm.user_id
  where rg.rule_id = v_rule.id
    and gm.user_id <> v_uid
    and pr.notify_commute_trips;
  return jsonb_build_object(
    'started', true, 'session_id', v_session.id, 'expires_at', v_expires,
    'direction', p_direction
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs da viagem de destino
-- ---------------------------------------------------------------------------

create function public.list_share_contacts()
returns table (user_id uuid, display_name text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
  select c.user_id, c.display_name
  from (
    select gm.user_id, pr.display_name
    from public.group_members me
    join public.group_members gm on gm.group_id = me.group_id
    join public.profiles pr on pr.id = gm.user_id
    where me.user_id = v_uid and gm.user_id <> v_uid
    union
    select case
        when f.requester_id = v_uid then f.addressee_id else f.requester_id
      end,
      pr.display_name
    from public.friendships f
    join public.profiles pr on pr.id = case
      when f.requester_id = v_uid then f.addressee_id else f.requester_id
    end
    where f.status = 'accepted'
      and (f.requester_id = v_uid or f.addressee_id = v_uid)
  ) c
  order by c.display_name;
end;
$$;

create function public.destination_trip_start(
  p_dest_lat double precision,
  p_dest_lng double precision,
  p_dest_label text,
  p_recipient_ids uuid[],
  p_max_minutes int default 180,
  p_radius_m int default 200,
  p_device_id text default null,
  p_source public.destination_trip_source default 'app',
  p_eta_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trip public.destination_trips;
  v_rid uuid;
  v_label text := left(btrim(coalesce(p_dest_label, '')), 160);
  v_minutes int := coalesce(p_max_minutes, 180);
  v_radius int := coalesce(p_radius_m, 200);
  v_dest extensions.geography;
  v_name text;
  v_eta timestamptz;
  v_count int := 0;
begin
  perform internal.commute_cleanup();
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.assert_adult(v_uid);
  if v_label = '' then
    raise exception 'label_required' using errcode = '22023';
  end if;
  if p_dest_lat is null or p_dest_lng is null
     or p_dest_lat not between -90 and 90 or p_dest_lng not between -180 and 180 then
    raise exception 'invalid_coordinates' using errcode = '22023';
  end if;
  if v_minutes < 15 or v_minutes > 360 then
    raise exception 'invalid_duration' using errcode = '22023';
  end if;
  if v_radius < 100 or v_radius > 500 then
    raise exception 'invalid_radius' using errcode = '22023';
  end if;
  if coalesce(array_length(p_recipient_ids, 1), 0) = 0 then
    raise exception 'recipients_required' using errcode = '22023';
  end if;
  if exists (select 1 from public.commute_sessions where user_id = v_uid)
     or exists (select 1 from public.destination_trips where user_id = v_uid) then
    raise exception 'trip_active' using errcode = 'P0001';
  end if;

  foreach v_rid in array p_recipient_ids loop
    if not internal.is_share_contact(v_uid, v_rid) then
      raise exception 'not_a_contact' using errcode = '42501';
    end if;
    v_count := v_count + 1;
  end loop;

  v_dest := extensions.st_setsrid(
    extensions.st_makepoint(p_dest_lng, p_dest_lat), 4326
  )::extensions.geography;
  v_eta := p_eta_at;

  insert into public.destination_trips (
    user_id, dest, dest_label, dest_radius_m, max_duration_minutes,
    started_at, expires_at, waiting_until, status, source, eta_at, device_id
  ) values (
    v_uid, v_dest, v_label, v_radius, v_minutes,
    now(), now() + make_interval(mins => v_minutes),
    now() + interval '10 minutes',
    case
      when p_source = 'integration'::public.destination_trip_source
        then 'waiting_device'::public.destination_trip_status
      else 'active'::public.destination_trip_status
    end,
    p_source, v_eta, p_device_id
  )
  returning * into v_trip;

  insert into public.destination_trip_recipients (trip_id, user_id)
  select v_trip.id, distinct_id
  from unnest(p_recipient_ids) as distinct_id
  where distinct_id <> v_uid
  on conflict do nothing;

  select pr.display_name into v_name from public.profiles pr where pr.id = v_uid;

  insert into public.notifications_outbox (user_id, type, payload)
  select r.user_id, 'destination_trip_started', jsonb_build_object(
    'member_id', v_uid,
    'member_name', v_name,
    'dest_label', v_label,
    'eta_at', v_trip.eta_at,
    'trip_id', v_trip.id
  )
  from public.destination_trip_recipients r
  where r.trip_id = v_trip.id;

  if p_source = 'integration' then
    insert into public.notifications_outbox (user_id, type, payload)
    values (
      v_uid,
      'destination_trip_device',
      jsonb_build_object(
        'trip_id', v_trip.id,
        'dest_label', v_label,
        'dest_lat', p_dest_lat,
        'dest_lng', p_dest_lng,
        'dest_radius_m', v_radius,
        'expires_at', v_trip.expires_at
      )
    );
  end if;

  return public.destination_trip_get();
end;
$$;

create function public.destination_trip_get()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_trip public.destination_trips;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.commute_cleanup();
  select * into v_trip from public.destination_trips
  where user_id = v_uid
     or exists (
       select 1 from public.destination_trip_recipients r
       where r.trip_id = destination_trips.id and r.user_id = v_uid
     )
  order by case when user_id = v_uid then 0 else 1 end
  limit 1;
  if v_trip.id is null then
    return jsonb_build_object('active', false);
  end if;
  return jsonb_build_object(
    'active', true,
    'id', v_trip.id,
    'traveler_id', v_trip.user_id,
    'is_traveler', v_trip.user_id = v_uid,
    'dest_lat', extensions.st_y(v_trip.dest::extensions.geometry),
    'dest_lng', extensions.st_x(v_trip.dest::extensions.geometry),
    'dest_label', v_trip.dest_label,
    'dest_radius_m', v_trip.dest_radius_m,
    'max_duration_minutes', v_trip.max_duration_minutes,
    'started_at', v_trip.started_at,
    'expires_at', v_trip.expires_at,
    'waiting_until', v_trip.waiting_until,
    'status', v_trip.status,
    'source', v_trip.source,
    'eta_at', v_trip.eta_at,
    'recipients', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id', r.user_id, 'display_name', pr.display_name
      ) order by pr.display_name)
      from public.destination_trip_recipients r
      join public.profiles pr on pr.id = r.user_id
      where r.trip_id = v_trip.id
    ), '[]'::jsonb)
  );
end;
$$;

create function public.list_visible_trips()
returns table (
  trip_id uuid,
  traveler_id uuid,
  display_name text,
  dest_label text,
  dest_lat double precision,
  dest_lng double precision,
  eta_at timestamptz,
  status public.destination_trip_status,
  lat double precision,
  lng double precision,
  expires_at timestamptz,
  is_traveler boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.commute_cleanup();
  return query
  select
    t.id,
    t.user_id,
    pr.display_name,
    t.dest_label,
    extensions.st_y(t.dest::extensions.geometry),
    extensions.st_x(t.dest::extensions.geometry),
    t.eta_at,
    t.status,
    extensions.st_y(l.geog::extensions.geometry),
    extensions.st_x(l.geog::extensions.geometry),
    t.expires_at,
    t.user_id = v_uid
  from public.destination_trips t
  join public.profiles pr on pr.id = t.user_id
  left join public.last_locations l on l.user_id = t.user_id
  where t.expires_at > now()
    and (
      t.user_id = v_uid
      or exists (
        select 1 from public.destination_trip_recipients r
        where r.trip_id = t.id and r.user_id = v_uid
      )
    );
end;
$$;

create function public.destination_trip_location(
  p_trip_id uuid,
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
  v_trip public.destination_trips;
  v_here extensions.geography;
  v_recorded timestamptz := least(coalesce(p_recorded_at, now()), now());
begin
  perform internal.commute_cleanup();
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select * into v_trip from public.destination_trips
  where id = p_trip_id and user_id = v_uid for update;
  if v_trip.id is null then
    return jsonb_build_object('accepted', false, 'reason', 'no_trip', 'stop', true);
  end if;
  if v_trip.expires_at <= now() then
    perform internal.end_destination_trip(v_uid, 'expired');
    return jsonb_build_object('accepted', false, 'reason', 'expired', 'stop', true);
  end if;
  if v_trip.status = 'waiting_device' and v_trip.waiting_until <= now() then
    perform internal.end_destination_trip(v_uid, 'no_device');
    return jsonb_build_object('accepted', false, 'reason', 'no_device', 'stop', true);
  end if;
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'invalid_coordinates' using errcode = '22023';
  end if;

  v_here := extensions.st_setsrid(
    extensions.st_makepoint(p_lng, p_lat), 4326
  )::extensions.geography;

  if v_trip.status = 'waiting_device' then
    update public.destination_trips
    set status = 'active'
    where id = v_trip.id;
    v_trip.status := 'active';
  end if;

  insert into public.last_locations (
    user_id, geog, accuracy_m, speed, battery, recorded_at, received_at
  ) values (
    v_uid, v_here, p_accuracy_m, p_speed, p_battery, v_recorded, now()
  )
  on conflict (user_id) do update set
    geog = excluded.geog,
    accuracy_m = excluded.accuracy_m,
    speed = excluded.speed,
    battery = excluded.battery,
    recorded_at = excluded.recorded_at,
    received_at = now();

  update public.destination_trips
  set eta_at = internal.eta_at(v_here, dest, p_speed)
  where id = v_trip.id;

  if extensions.st_dwithin(v_here, v_trip.dest, v_trip.dest_radius_m) then
    perform internal.end_destination_trip(v_uid, 'arrived');
    return jsonb_build_object('accepted', true, 'stop', true, 'reason', 'arrived');
  end if;

  return jsonb_build_object('accepted', true, 'stop', false, 'status', 'active');
end;
$$;

create function public.destination_trip_end(
  p_trip_id uuid default null,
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
    'arrived', 'manual_stop', 'expired', 'no_device', 'integration_stop'
  ) then
    v_reason := 'manual_stop';
  end if;
  if p_trip_id is not null and not exists (
    select 1 from public.destination_trips where id = p_trip_id and user_id = v_uid
  ) then
    return jsonb_build_object('ok', true, 'ended', false);
  end if;
  return internal.end_destination_trip(v_uid, v_reason);
end;
$$;

create function public.places_search_consume()
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_row internal.places_search_rate;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  insert into internal.places_search_rate (user_id, window_start, count)
  values (v_uid, now(), 1)
  on conflict (user_id) do update set
    window_start = case
      when internal.places_search_rate.window_start < now() - interval '1 minute'
        then now() else internal.places_search_rate.window_start
    end,
    count = case
      when internal.places_search_rate.window_start < now() - interval '1 minute'
        then 1 else internal.places_search_rate.count + 1
    end
  returning * into v_row;
  return v_row.count <= 30;
end;
$$;

-- ---------------------------------------------------------------------------
-- API HTTP (service_role)
-- ---------------------------------------------------------------------------

create function public.integration_list_contacts(p_user_id uuid)
returns table (user_id uuid, display_name text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
  select c.user_id, c.display_name
  from (
    select gm.user_id, pr.display_name
    from public.group_members me
    join public.group_members gm on gm.group_id = me.group_id
    join public.profiles pr on pr.id = gm.user_id
    where me.user_id = p_user_id and gm.user_id <> p_user_id
    union
    select case
        when f.requester_id = p_user_id then f.addressee_id else f.requester_id
      end,
      pr.display_name
    from public.friendships f
    join public.profiles pr on pr.id = case
      when f.requester_id = p_user_id then f.addressee_id else f.requester_id
    end
    where f.status = 'accepted'
      and (f.requester_id = p_user_id or f.addressee_id = p_user_id)
  ) c
  order by c.display_name;
end;
$$;

create function public.integration_places_search_consume(p_user_id uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_row internal.places_search_rate;
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  insert into internal.places_search_rate (user_id, window_start, count)
  values (p_user_id, now(), 1)
  on conflict (user_id) do update set
    window_start = case
      when internal.places_search_rate.window_start < now() - interval '1 minute'
        then now() else internal.places_search_rate.window_start
    end,
    count = case
      when internal.places_search_rate.window_start < now() - interval '1 minute'
        then 1 else internal.places_search_rate.count + 1
    end
  returning * into v_row;
  return v_row.count <= 30;
end;
$$;

create function public.integration_destination_trip_start(
  p_user_id uuid,
  p_dest_lat double precision,
  p_dest_lng double precision,
  p_dest_label text,
  p_recipient_ids uuid[],
  p_max_minutes int default 180,
  p_radius_m int default 200,
  p_eta_at timestamptz default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', p_user_id::text, 'role', 'authenticated')::text,
    true
  );
  return public.destination_trip_start(
    p_dest_lat, p_dest_lng, p_dest_label, p_recipient_ids,
    p_max_minutes, p_radius_m, null, 'integration', p_eta_at
  );
end;
$$;

create function public.integration_destination_trip_get(p_user_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_trip public.destination_trips;
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform internal.commute_cleanup();
  select * into v_trip from public.destination_trips where user_id = p_user_id;
  if v_trip.id is null then
    return jsonb_build_object('active', false);
  end if;
  return jsonb_build_object(
    'active', true,
    'id', v_trip.id,
    'traveler_id', v_trip.user_id,
    'dest_lat', extensions.st_y(v_trip.dest::extensions.geometry),
    'dest_lng', extensions.st_x(v_trip.dest::extensions.geometry),
    'dest_label', v_trip.dest_label,
    'dest_radius_m', v_trip.dest_radius_m,
    'max_duration_minutes', v_trip.max_duration_minutes,
    'started_at', v_trip.started_at,
    'expires_at', v_trip.expires_at,
    'waiting_until', v_trip.waiting_until,
    'status', v_trip.status,
    'source', v_trip.source,
    'eta_at', v_trip.eta_at
  );
end;
$$;

create function public.integration_destination_trip_stop(p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return internal.end_destination_trip(p_user_id, 'integration_stop');
end;
$$;

-- ---------------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------------

revoke execute on function
  internal.is_share_contact(uuid, uuid),
  internal.has_active_trip(uuid),
  internal.destination_trip_visible(uuid, uuid),
  internal.eta_at(extensions.geography, extensions.geography, real),
  internal.end_destination_trip(uuid, text),
  internal.commute_cleanup(),
  internal.get_group_locations(uuid, uuid),
  internal.normalize_integration_scopes(text[])
  from public, anon, authenticated, service_role;

revoke execute on function
  public.list_share_contacts(),
  public.destination_trip_start(double precision, double precision, text, uuid[], int, int, text, public.destination_trip_source, timestamptz),
  public.destination_trip_get(),
  public.list_visible_trips(),
  public.destination_trip_location(uuid, double precision, double precision, real, real, smallint, timestamptz),
  public.destination_trip_end(uuid, text),
  public.places_search_consume(),
  public.get_group_locations(uuid),
  public.commute_start(public.commute_direction, timestamptz, text)
  from public, anon, service_role;

grant execute on function
  public.list_share_contacts(),
  public.destination_trip_start(double precision, double precision, text, uuid[], int, int, text, public.destination_trip_source, timestamptz),
  public.destination_trip_get(),
  public.list_visible_trips(),
  public.destination_trip_location(uuid, double precision, double precision, real, real, smallint, timestamptz),
  public.destination_trip_end(uuid, text),
  public.places_search_consume(),
  public.get_group_locations(uuid),
  public.commute_start(public.commute_direction, timestamptz, text)
  to authenticated;

revoke execute on function
  public.integration_list_contacts(uuid),
  public.integration_places_search_consume(uuid),
  public.integration_destination_trip_start(uuid, double precision, double precision, text, uuid[], int, int, timestamptz),
  public.integration_destination_trip_get(uuid),
  public.integration_destination_trip_stop(uuid),
  public.integration_group_locations(uuid, uuid, uuid[]),
  public.integration_stop_sharing(uuid, uuid, uuid[])
  from public, anon, authenticated;

grant execute on function
  public.integration_list_contacts(uuid),
  public.integration_places_search_consume(uuid),
  public.integration_destination_trip_start(uuid, double precision, double precision, text, uuid[], int, int, timestamptz),
  public.integration_destination_trip_get(uuid),
  public.integration_destination_trip_stop(uuid),
  public.integration_group_locations(uuid, uuid, uuid[]),
  public.integration_stop_sharing(uuid, uuid, uuid[])
  to service_role;
