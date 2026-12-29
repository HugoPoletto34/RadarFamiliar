-- Tokens de integração e a mesma visibilidade da RPC do app.
begin;
create extension if not exists pgtap with schema extensions;
select plan(39);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'ana@teste.local', '{"full_name": "Ana"}'),
  ('00000000-0000-0000-0000-00000000000b', 'joao@teste.local', '{"full_name": "João"}'),
  ('00000000-0000-0000-0000-00000000000c', 'bia@teste.local', '{"full_name": "Bia"}'),
  ('00000000-0000-0000-0000-00000000000d', 'carlos@teste.local', '{"full_name": "Carlos"}');
update public.profiles set birth_date = '1990-01-01';

insert into public.groups (id, name, kind, created_by) values
  ('10000000-0000-0000-0000-000000000001', 'Família', 'family', '00000000-0000-0000-0000-00000000000a'),
  ('10000000-0000-0000-0000-000000000002', 'Amigos', 'friends', '00000000-0000-0000-0000-00000000000a');
insert into public.group_members (group_id, user_id, role) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'admin'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'member'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000c', 'member'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000a', 'admin'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000b', 'member');
insert into public.sharing_settings (group_id, user_id, mode, paused_until, precision, show_battery, consent_version) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'continuous', null, 'exact', true, 'v1'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'continuous', null, 'approx', true, 'v1'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000c', 'continuous', now() + interval '1 hour', 'exact', true, 'v1'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000a', 'continuous', null, 'exact', false, 'v1'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000b', 'off', null, 'approx', false, 'v1');
insert into public.last_locations (user_id, geog, accuracy_m, battery, recorded_at) values
  ('00000000-0000-0000-0000-00000000000a', 'SRID=4326;POINT(-46.633308 -23.550520)', 10, 80, now()),
  ('00000000-0000-0000-0000-00000000000b', 'SRID=4326;POINT(-46.655881 -23.561414)', 12, 55, now()),
  ('00000000-0000-0000-0000-00000000000c', 'SRID=4326;POINT(-46.600000 -23.500000)', 8, 40, now());

-- Cliente autenticado não lê a tabela nem as RPCs da API --------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select throws_ok(
  $$select * from internal.integration_tokens$$,
  null, null, 'cliente não lê internal.integration_tokens'
);
select throws_ok(
  $$select public.integration_consume_token('abc')$$,
  null, null, 'authenticated não consome token da API'
);
select throws_ok(
  $$select * from public.integration_group_locations(
    '00000000-0000-0000-0000-00000000000a',
    '10000000-0000-0000-0000-000000000001',
    null
  )$$,
  null, null, 'authenticated não chama RPC de localização da API'
);

-- Criação: plaintext uma vez, hash no banco, push na fila ------------------
create temp table created_token on commit drop as
  select public.create_integration_token(
    'assistente-pino',
    array['read', 'location:read'],
    null,
    90
  ) as payload;

select ok(
  (select payload ->> 'token' like 'pino_%' from created_token),
  'token em claro começa com pino_'
);
select is(
  (select payload ->> 'warning' from created_token),
  'Guarde este token agora; ele não será exibido novamente.',
  'aviso de guardar o token'
);
select ok(
  (select payload ->> 'token_prefix' = left(payload ->> 'token', 13) from created_token),
  'prefixo de exibição são os 13 primeiros caracteres'
);
select is(
  (select array(select jsonb_array_elements_text(payload -> 'scopes')) from created_token),
  array['read', 'location:read']::text[],
  'scopes canônicos na criação'
);

reset role;
select is(
  (select t.token_hash from internal.integration_tokens t),
  (
    select encode(
      extensions.digest(convert_to(payload ->> 'token', 'UTF8'), 'sha256'),
      'hex'
    )
    from created_token
  ),
  'banco guarda SHA-256 do token, não o plaintext'
);
select is(
  (select count(*) from public.notifications_outbox where type = 'integration_token_created'),
  1::bigint, 'criar token enfileira push'
);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select is(
  (select count(*) from public.list_integration_tokens()),
  1::bigint, 'lista o token criado'
);
select ok(
  (
    select token_prefix like 'pino_%' and token_prefix = left(
      (select payload ->> 'token' from created_token), 13
    )
    from public.list_integration_tokens()
  ),
  'lista devolve prefixo, não o segredo'
);

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000d", "role": "authenticated"}', true);
select is(
  (select count(*) from public.list_integration_tokens()),
  0::bigint, 'outra pessoa não vê os tokens'
);

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select lives_ok(
  $$select public.update_integration_token(
    (select id from public.list_integration_tokens() limit 1),
    'assistente-pino',
    array['read', 'location:read', 'sharing:stop'],
    array['10000000-0000-0000-0000-000000000002']::uuid[]
  )$$,
  'atualiza scopes e grupos permitidos'
);
select is(
  (select scopes from public.list_integration_tokens()),
  array['read', 'location:read', 'sharing:stop']::text[],
  'scopes atualizados'
);

select throws_ok(
  $$select public.create_integration_token('x', array['read', 'admin'], null, 90)$$,
  '22023', 'invalid_scopes', 'scope desconhecido é rejeitado'
);
select throws_ok(
  $$select public.create_integration_token('x', array['read'], null, 7)$$,
  '22023', 'invalid_expiry', 'validade fora de 30/90/365 é rejeitada'
);
select throws_ok(
  $$select public.create_integration_token(
    'x', array['read'], array['10000000-0000-0000-0000-000000000099']::uuid[], 90
  )$$,
  '42501', 'not_a_member', 'não restringe a grupo do qual não é membro'
);

-- Consumo pela service_role ------------------------------------------------
reset role;
select set_config(
  'test.token_hash',
  (select t.token_hash from internal.integration_tokens t limit 1),
  true
);

set local role service_role;
select is(
  public.integration_consume_token(current_setting('test.token_hash')) ->> 'ok',
  'true', 'service_role consome token válido'
);
select is(
  public.integration_consume_token(current_setting('test.token_hash')) ->> 'display_name',
  'Ana', 'consumo devolve o nome de exibição'
);
select is(
  public.integration_consume_token('0' || repeat('a', 63)) ->> 'error',
  'unauthorized', 'hash desconhecido é 401'
);

-- Visibilidade igual à do app ----------------------------------------------
reset role;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

create temp table app_family on commit drop as
  select user_id, status, lat, lng, accuracy_m, battery
  from public.get_group_locations('10000000-0000-0000-0000-000000000001');
create temp table api_family on commit drop as
  select user_id, status, lat, lng, accuracy_m, battery
  from public.integration_group_locations(
    '00000000-0000-0000-0000-00000000000a',
    '10000000-0000-0000-0000-000000000001',
    null
  );

select results_eq(
  $$select user_id, status, lat, lng, accuracy_m, battery from app_family order by user_id$$,
  $$select user_id, status, lat, lng, accuracy_m, battery from api_family order by user_id$$,
  'API e app devolvem as mesmas posições da Família'
);

select is(
  (select status from api_family where user_id = '00000000-0000-0000-0000-00000000000c'),
  'paused', 'API: pausado aparece como pausado'
);
select ok(
  (select lat is null and lng is null and battery is null
   from api_family where user_id = '00000000-0000-0000-0000-00000000000c'),
  'API: pausado não expõe coordenadas nem bateria'
);
select is(
  (select array[round(lat::numeric, 4), round(lng::numeric, 4)]
   from api_family where user_id = '00000000-0000-0000-0000-00000000000b'),
  array[-23.5600, -46.6600]::numeric[], 'API: aproximado cai na grade de ~2 km'
);

select is(
  (select lat from public.integration_group_locations(
    '00000000-0000-0000-0000-00000000000b',
    '10000000-0000-0000-0000-000000000002',
    null
  ) where user_id = '00000000-0000-0000-0000-00000000000a'),
  null, 'API Amigos: quem não compartilha não vê coordenadas'
);
select isnt(
  (select lat from public.integration_group_locations(
    '00000000-0000-0000-0000-00000000000c',
    '10000000-0000-0000-0000-000000000001',
    null
  ) where user_id = '00000000-0000-0000-0000-00000000000a'),
  null, 'API Família: é possível ver sem compartilhar'
);

select throws_ok(
  $$select * from public.integration_group_locations(
    '00000000-0000-0000-0000-00000000000a',
    '10000000-0000-0000-0000-000000000001',
    array['10000000-0000-0000-0000-000000000002']::uuid[]
  )$$,
  '42501', 'not_a_member',
  'token restrito a Amigos não lê a Família'
);

select is(
  (select count(*) from public.integration_list_groups(
    '00000000-0000-0000-0000-00000000000a',
    array['10000000-0000-0000-0000-000000000002']::uuid[]
  )),
  1::bigint, 'lista de grupos respeita allowed_group_ids'
);

select is(
  (select status from public.integration_list_members(
    '00000000-0000-0000-0000-00000000000a',
    '10000000-0000-0000-0000-000000000001',
    null
  ) where user_id = '00000000-0000-0000-0000-00000000000c'),
  'paused', 'membros devolvem status sem coordenadas'
);

-- Parar compartilhamento: não reutiliza proto_set_sharing (não mexe na precisão)
select is(
  public.integration_stop_sharing(
    '00000000-0000-0000-0000-00000000000b',
    '10000000-0000-0000-0000-000000000001',
    null
  ) ->> 'stopped',
  '1', 'desliga o próprio compartilhamento do grupo'
);
select is(
  (select mode::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000b'
     and group_id = '10000000-0000-0000-0000-000000000001'),
  'off', 'mode fica off'
);
select is(
  (select precision::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000b'
     and group_id = '10000000-0000-0000-0000-000000000001'),
  'approx', 'parar não altera a precisão (não é proto_set_sharing)'
);
select is(
  public.integration_stop_sharing(
    '00000000-0000-0000-0000-00000000000b',
    '10000000-0000-0000-0000-000000000001',
    null
  ) ->> 'stopped',
  '0', 'parar de novo é idempotente'
);

select is(
  (select (public.integration_stop_sharing(
    '00000000-0000-0000-0000-00000000000a',
    null,
    null
  ) ->> 'stopped')::int >= 1),
  true, 'POST /me/sharing/stop desliga em todos os grupos'
);

-- Revogação imediata e token expirado --------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select lives_ok(
  $$select public.revoke_integration_token(
    (select id from public.list_integration_tokens() limit 1)
  )$$,
  'revoga o token'
);

reset role;
set local role service_role;
select is(
  public.integration_consume_token(current_setting('test.token_hash')) ->> 'error',
  'revoked', 'token revogado é rejeitado na hora'
);

reset role;
insert into internal.integration_tokens (
  user_id, name, token_prefix, token_hash, scopes, expires_at, revoked_at
) values (
  '00000000-0000-0000-0000-00000000000a',
  'expirado',
  'pino_expired1',
  repeat('b', 64),
  array['read'],
  now() - interval '1 day',
  null
);
set local role service_role;
select is(
  public.integration_consume_token(repeat('b', 64)) ->> 'error',
  'expired', 'token expirado é rejeitado'
);

reset role;
insert into internal.integration_tokens (
  user_id, name, token_prefix, token_hash, scopes, expires_at,
  rate_window_start, rate_count
) values (
  '00000000-0000-0000-0000-00000000000a',
  'rate',
  'pino_ratelimit',
  repeat('c', 64),
  array['read'],
  now() + interval '90 days',
  now(),
  60
);
set local role service_role;
select is(
  public.integration_consume_token(repeat('c', 64)) ->> 'error',
  'rate_limited', 'mais de 60 req/min é recusado'
);

-- Limite de 25 tokens ativos ------------------------------------------------
reset role;
insert into internal.integration_tokens (user_id, name, token_prefix, token_hash, scopes, expires_at)
select
  '00000000-0000-0000-0000-00000000000a',
  'lote-' || i::text,
  'pino_lote' || i::text,
  md5('lote-' || i::text) || md5(i::text),
  array['read'],
  now() + interval '90 days'
from generate_series(1, 24) as i;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
-- 24 inseridos + 1 revogado (não conta) + 1 expirado (não conta) + 1 rate (conta) = 25 ativos
select throws_ok(
  $$select public.create_integration_token('mais um', array['read'], null, 90)$$,
  'P0001', 'token_limit_reached', 'no máximo 25 tokens ativos'
);

select * from finish();
rollback;
