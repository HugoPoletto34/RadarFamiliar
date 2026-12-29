-- API de Integrações: tokens pino_, RPCs de gestão (sessão do app) e
-- leitura/parada de compartilhamento para a Edge Function (service_role).
-- A visibilidade de posições reutiliza a mesma lógica do app.

-- ---------------------------------------------------------------------------
-- Tabela (schema interno: RLS ligada, sem política, sem GRANT a clientes)
-- ---------------------------------------------------------------------------

create table internal.integration_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 120),
  token_prefix text not null,
  token_hash text not null unique,
  scopes text[] not null
    check (
      scopes <@ array['read', 'location:read', 'sharing:stop']::text[]
      and 'read' = any (scopes)
    ),
  allowed_group_ids uuid[],
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz,
  rate_window_start timestamptz not null default now(),
  rate_count int not null default 0 check (rate_count >= 0)
);
create index integration_tokens_user_id_idx
  on internal.integration_tokens (user_id);

alter table internal.integration_tokens enable row level security;
revoke all on internal.integration_tokens from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helpers internos (user_id explícito; o app continua usando auth.uid())
-- ---------------------------------------------------------------------------

create function internal.normalize_integration_scopes(p_scopes text[])
returns text[]
language plpgsql immutable set search_path = ''
as $$
declare
  v_allowed constant text[] := array['read', 'location:read', 'sharing:stop'];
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
    if v_s = '' then
      continue;
    end if;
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
    select s from unnest(v_allowed) as s
    where s = any (v_out)
  );
end;
$$;

create function internal.assert_group_access(
  p_user_id uuid,
  p_group_id uuid,
  p_allowed_group_ids uuid[]
)
returns void
language plpgsql stable security definer set search_path = ''
as $$
begin
  if p_user_id is null
     or (p_allowed_group_ids is not null and not (p_group_id = any (p_allowed_group_ids)))
     or not exists (
       select 1 from public.group_members
       where group_id = p_group_id and user_id = p_user_id
     )
  then
    raise exception 'not_a_member' using errcode = '42501';
  end if;
end;
$$;

-- Mesmas regras de get_group_locations: pausa, validade, simetria em Amigos,
-- grade ~2 km no modo aproximado e precisão por grupo (nunca vaza a posição
-- exata de um grupo para outro).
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
  last_seen_at timestamptz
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
    end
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
      gm.user_id <> p_viewer_id and s.precision = 'approx' as approx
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

create or replace function public.get_group_locations(p_group_id uuid)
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
  last_seen_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query
  select * from internal.get_group_locations(p_group_id, (select auth.uid()));
end;
$$;

create function internal.list_friends(p_user_id uuid)
returns table (
  user_id uuid,
  display_name text,
  avatar_url text,
  kind text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
  select
    case when f.requester_id = p_user_id then f.addressee_id else f.requester_id end,
    pr.display_name,
    pr.avatar_url,
    case
      when f.status = 'accepted' then 'friend'
      when f.requester_id = p_user_id then 'outgoing'
      else 'incoming'
    end,
    f.created_at
  from public.friendships f
  join public.profiles pr on pr.id = case
    when f.requester_id = p_user_id then f.addressee_id
    else f.requester_id
  end
  where f.requester_id = p_user_id or f.addressee_id = p_user_id
  order by
    case
      when f.status = 'accepted' then 2
      when f.addressee_id = p_user_id then 0
      else 1
    end,
    coalesce(pr.display_name, ''),
    f.created_at;
end;
$$;

create or replace function public.list_friends()
returns table (
  user_id uuid,
  display_name text,
  avatar_url text,
  kind text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query select * from internal.list_friends((select auth.uid()));
end;
$$;

create function internal.my_group_invites(p_user_id uuid)
returns table (
  group_id uuid,
  group_name text,
  kind public.group_kind,
  invited_by uuid,
  invited_by_name text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
  select
    gi.group_id,
    g.name,
    g.kind,
    gi.invited_by,
    coalesce(pr.display_name, 'Alguém'),
    gi.created_at
  from public.group_invites gi
  join public.groups g on g.id = gi.group_id
  left join public.profiles pr on pr.id = gi.invited_by
  where gi.invitee_id = p_user_id
  order by gi.created_at desc;
end;
$$;

create or replace function public.my_group_invites()
returns table (
  group_id uuid,
  group_name text,
  kind public.group_kind,
  invited_by uuid,
  invited_by_name text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query select * from internal.my_group_invites((select auth.uid()));
end;
$$;

-- ---------------------------------------------------------------------------
-- Gestão de tokens: só com a sessão autenticada do app (auth.uid()).
-- Um token de integração nunca gerencia outros tokens.
-- ---------------------------------------------------------------------------

create function public.create_integration_token(
  p_name text,
  p_scopes text[] default array['read'],
  p_allowed_group_ids uuid[] default null,
  p_expires_in_days int default 90
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text;
  v_scopes text[];
  v_bytes bytea;
  v_secret text;
  v_token text;
  v_hash text;
  v_prefix text;
  v_expires timestamptz;
  v_id uuid;
  v_created timestamptz;
  v_gid uuid;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  v_name := trim(coalesce(p_name, ''));
  if char_length(v_name) < 1 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  v_scopes := internal.normalize_integration_scopes(p_scopes);

  if p_expires_in_days not in (30, 90, 365) then
    raise exception 'invalid_expiry' using errcode = '22023';
  end if;
  v_expires := now() + make_interval(days => p_expires_in_days);

  if p_allowed_group_ids is not null then
    foreach v_gid in array p_allowed_group_ids loop
      if not exists (
        select 1 from public.group_members
        where group_id = v_gid and user_id = v_uid
      ) then
        raise exception 'not_a_member' using errcode = '42501';
      end if;
    end loop;
  end if;

  if (
    select count(*) from internal.integration_tokens t
    where t.user_id = v_uid
      and t.revoked_at is null
      and (t.expires_at is null or t.expires_at > now())
  ) >= 25 then
    raise exception 'token_limit_reached' using errcode = 'P0001';
  end if;

  loop
    v_bytes := extensions.gen_random_bytes(32);
    v_secret := rtrim(translate(encode(v_bytes, 'base64'), '+/', '-_'), '=');
    v_token := 'pino_' || v_secret;
    v_hash := encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex');
    exit when not exists (
      select 1 from internal.integration_tokens t where t.token_hash = v_hash
    );
  end loop;
  v_prefix := left(v_token, 13);

  insert into internal.integration_tokens (
    user_id, name, token_prefix, token_hash, scopes, allowed_group_ids, expires_at
  )
  values (v_uid, v_name, v_prefix, v_hash, v_scopes, p_allowed_group_ids, v_expires)
  returning id, created_at into v_id, v_created;

  insert into public.notifications_outbox (user_id, type, payload)
  values (
    v_uid,
    'integration_token_created',
    jsonb_build_object(
      'token_id', v_id,
      'token_name', v_name,
      'token_prefix', v_prefix
    )
  );

  return jsonb_build_object(
    'id', v_id,
    'token', v_token,
    'token_prefix', v_prefix,
    'name', v_name,
    'scopes', to_jsonb(v_scopes),
    'allowed_group_ids', to_jsonb(p_allowed_group_ids),
    'expires_at', v_expires,
    'created_at', v_created,
    'warning', 'Guarde este token agora; ele não será exibido novamente.'
  );
end;
$$;

create function public.list_integration_tokens()
returns table (
  id uuid,
  name text,
  token_prefix text,
  scopes text[],
  allowed_group_ids uuid[],
  created_at timestamptz,
  last_used_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
  select
    t.id,
    t.name,
    t.token_prefix,
    t.scopes,
    t.allowed_group_ids,
    t.created_at,
    t.last_used_at,
    t.expires_at,
    t.revoked_at
  from internal.integration_tokens t
  where t.user_id = v_uid
  order by t.created_at desc;
end;
$$;

create function public.update_integration_token(
  p_id uuid,
  p_name text,
  p_scopes text[],
  p_allowed_group_ids uuid[]
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text;
  v_scopes text[];
  v_gid uuid;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  v_name := trim(coalesce(p_name, ''));
  if char_length(v_name) < 1 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = '22023';
  end if;

  v_scopes := internal.normalize_integration_scopes(p_scopes);

  if p_allowed_group_ids is not null then
    foreach v_gid in array p_allowed_group_ids loop
      if not exists (
        select 1 from public.group_members
        where group_id = v_gid and user_id = v_uid
      ) then
        raise exception 'not_a_member' using errcode = '42501';
      end if;
    end loop;
  end if;

  update internal.integration_tokens t
  set
    name = v_name,
    scopes = v_scopes,
    allowed_group_ids = p_allowed_group_ids
  where t.id = p_id
    and t.user_id = v_uid
    and t.revoked_at is null;

  if not found then
    raise exception 'token_not_found' using errcode = 'P0002';
  end if;
end;
$$;

create function public.revoke_integration_token(p_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  update internal.integration_tokens t
  set revoked_at = now()
  where t.id = p_id
    and t.user_id = v_uid
    and t.revoked_at is null;

  if not found then
    if exists (
      select 1 from internal.integration_tokens t
      where t.id = p_id and t.user_id = v_uid
    ) then
      return;
    end if;
    raise exception 'token_not_found' using errcode = 'P0002';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPCs da API HTTP: só service_role. Identidade vem do hash do token,
-- nunca de um user_id enviado pelo cliente HTTP.
-- ---------------------------------------------------------------------------

create function public.integration_consume_token(p_token_hash text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_row internal.integration_tokens;
  v_display text;
begin
  if p_token_hash is null or p_token_hash = '' then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;

  select * into v_row
  from internal.integration_tokens t
  where t.token_hash = p_token_hash
  for update;

  if v_row.id is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if v_row.revoked_at is not null then
    return jsonb_build_object('ok', false, 'error', 'revoked');
  end if;
  if v_row.expires_at is not null and v_row.expires_at <= now() then
    return jsonb_build_object('ok', false, 'error', 'expired');
  end if;

  if now() - v_row.rate_window_start >= interval '1 minute' then
    update internal.integration_tokens
    set
      rate_window_start = now(),
      rate_count = 1,
      last_used_at = now()
    where id = v_row.id;
  elsif v_row.rate_count >= 60 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  else
    update internal.integration_tokens
    set
      rate_count = rate_count + 1,
      last_used_at = now()
    where id = v_row.id;
  end if;

  select pr.display_name into v_display
  from public.profiles pr
  where pr.id = v_row.user_id;

  return jsonb_build_object(
    'ok', true,
    'token_id', v_row.id,
    'user_id', v_row.user_id,
    'name', v_row.name,
    'scopes', to_jsonb(v_row.scopes),
    'allowed_group_ids', to_jsonb(v_row.allowed_group_ids),
    'expires_at', v_row.expires_at,
    'display_name', v_display
  );
end;
$$;

create function public.integration_list_groups(
  p_user_id uuid,
  p_allowed_group_ids uuid[]
)
returns table (
  group_id uuid,
  name text,
  kind public.group_kind,
  role public.member_role,
  sharing_status text,
  "precision" public.location_precision,
  temporary_until timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
  select
    g.id,
    g.name,
    g.kind,
    gm.role,
    public.sharing_status(s.mode, s.temporary_until, s.paused_until),
    s.precision,
    s.temporary_until
  from public.group_members gm
  join public.groups g on g.id = gm.group_id
  left join public.sharing_settings s
    on s.group_id = gm.group_id and s.user_id = p_user_id
  where gm.user_id = p_user_id
    and (p_allowed_group_ids is null or g.id = any (p_allowed_group_ids))
  order by lower(g.name), g.created_at;
end;
$$;

create function public.integration_list_members(
  p_user_id uuid,
  p_group_id uuid,
  p_allowed_group_ids uuid[]
)
returns table (
  user_id uuid,
  display_name text,
  role public.member_role,
  status text
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform internal.assert_group_access(p_user_id, p_group_id, p_allowed_group_ids);

  return query
  select
    gm.user_id,
    pr.display_name,
    gm.role,
    public.sharing_status(s.mode, s.temporary_until, s.paused_until)
  from public.group_members gm
  join public.profiles pr on pr.id = gm.user_id
  left join public.sharing_settings s
    on s.group_id = gm.group_id and s.user_id = gm.user_id
  where gm.group_id = p_group_id
  order by gm.joined_at;
end;
$$;

create function public.integration_group_locations(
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

create function public.integration_my_sharing(
  p_user_id uuid,
  p_allowed_group_ids uuid[]
)
returns table (
  group_id uuid,
  name text,
  kind public.group_kind,
  status text,
  mode public.sharing_mode,
  "precision" public.location_precision,
  temporary_until timestamptz,
  paused_until timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  return query
  select
    g.id,
    g.name,
    g.kind,
    public.sharing_status(s.mode, s.temporary_until, s.paused_until),
    s.mode,
    s.precision,
    s.temporary_until,
    s.paused_until
  from public.group_members gm
  join public.groups g on g.id = gm.group_id
  left join public.sharing_settings s
    on s.group_id = gm.group_id and s.user_id = p_user_id
  where gm.user_id = p_user_id
    and (p_allowed_group_ids is null or g.id = any (p_allowed_group_ids))
  order by lower(g.name), g.created_at;
end;
$$;

create function public.integration_list_friends(p_user_id uuid)
returns table (
  user_id uuid,
  display_name text,
  kind text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query
  select f.user_id, f.display_name, f.kind, f.created_at
  from internal.list_friends(p_user_id) f;
end;
$$;

create function public.integration_list_invites(p_user_id uuid)
returns table (
  group_id uuid,
  group_name text,
  kind public.group_kind,
  invited_by uuid,
  invited_by_name text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  return query select * from internal.my_group_invites(p_user_id);
end;
$$;

-- Só desliga o próprio compartilhamento. Não cria linha, não liga, não
-- alarga precisão nem prazo. Não reutiliza proto_set_sharing.
create function public.integration_stop_sharing(
  p_user_id uuid,
  p_group_id uuid,
  p_allowed_group_ids uuid[]
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_count int := 0;
begin
  if p_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_group_id is not null then
    perform internal.assert_group_access(p_user_id, p_group_id, p_allowed_group_ids);
  end if;

  update public.sharing_settings s
  set
    mode = 'off',
    temporary_until = null,
    paused_until = null
  where s.user_id = p_user_id
    and s.mode <> 'off'
    and (p_group_id is null or s.group_id = p_group_id)
    and (p_allowed_group_ids is null or s.group_id = any (p_allowed_group_ids))
    and exists (
      select 1 from public.group_members gm
      where gm.group_id = s.group_id and gm.user_id = p_user_id
    );

  get diagnostics v_count = row_count;
  return jsonb_build_object('ok', true, 'stopped', v_count);
end;
$$;

-- ---------------------------------------------------------------------------
-- Permissões
-- ---------------------------------------------------------------------------

revoke execute on function
  internal.normalize_integration_scopes(text[]),
  internal.assert_group_access(uuid, uuid, uuid[]),
  internal.get_group_locations(uuid, uuid),
  internal.list_friends(uuid),
  internal.my_group_invites(uuid)
  from public, anon, authenticated;

revoke execute on function
  public.create_integration_token(text, text[], uuid[], int),
  public.list_integration_tokens(),
  public.update_integration_token(uuid, text, text[], uuid[]),
  public.revoke_integration_token(uuid)
  from public, anon;

grant execute on function
  public.create_integration_token(text, text[], uuid[], int),
  public.list_integration_tokens(),
  public.update_integration_token(uuid, text, text[], uuid[]),
  public.revoke_integration_token(uuid)
  to authenticated;

revoke execute on function
  public.integration_consume_token(text),
  public.integration_list_groups(uuid, uuid[]),
  public.integration_list_members(uuid, uuid, uuid[]),
  public.integration_group_locations(uuid, uuid, uuid[]),
  public.integration_my_sharing(uuid, uuid[]),
  public.integration_list_friends(uuid),
  public.integration_list_invites(uuid),
  public.integration_stop_sharing(uuid, uuid, uuid[])
  from public, anon, authenticated;

grant execute on function
  public.integration_consume_token(text),
  public.integration_list_groups(uuid, uuid[]),
  public.integration_list_members(uuid, uuid, uuid[]),
  public.integration_group_locations(uuid, uuid, uuid[]),
  public.integration_my_sharing(uuid, uuid[]),
  public.integration_list_friends(uuid),
  public.integration_list_invites(uuid),
  public.integration_stop_sharing(uuid, uuid, uuid[])
  to service_role;
