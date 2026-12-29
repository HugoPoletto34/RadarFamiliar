-- Compartilhar até chegar: destinatários, visibilidade, chegada, expiração,
-- sharing:stop, scope trip:start e tokens sem Casa/Trabalho.
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'ana@teste.local', '{"full_name": "Ana"}'),
  ('00000000-0000-0000-0000-00000000000b', 'joao@teste.local', '{"full_name": "João"}'),
  ('00000000-0000-0000-0000-00000000000c', 'bia@teste.local', '{"full_name": "Bia"}'),
  ('00000000-0000-0000-0000-00000000000d', 'carlos@teste.local', '{"full_name": "Carlos"}');
update public.profiles set birth_date = '1990-01-01';

insert into public.groups (id, name, kind, created_by) values
  ('10000000-0000-0000-0000-000000000001', 'Família', 'family', '00000000-0000-0000-0000-00000000000a');
insert into public.group_members (group_id, user_id, role) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'admin'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'member');

insert into public.friendships (
  requester_id, addressee_id, status, created_at, accepted_at
) values (
  '00000000-0000-0000-0000-00000000000a',
  '00000000-0000-0000-0000-00000000000d',
  'accepted', now(), now()
);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select ok(
  (select count(*) from public.list_share_contacts()) >= 2,
  'contatos: membro do grupo e amigo aceito'
);
select ok(
  exists (
    select 1 from public.list_share_contacts()
    where user_id = '00000000-0000-0000-0000-00000000000b'
  ),
  'João (Família) é contato'
);
select ok(
  exists (
    select 1 from public.list_share_contacts()
    where user_id = '00000000-0000-0000-0000-00000000000d'
  ),
  'Carlos (amigo) é contato'
);
select ok(
  not exists (
    select 1 from public.list_share_contacts()
    where user_id = '00000000-0000-0000-0000-00000000000c'
  ),
  'Bia (sem grupo nem amizade) não é contato'
);

select throws_ok(
  $$select public.destination_trip_start(
    -23.55, -46.63, 'Rua Augusta, 100',
    array['00000000-0000-0000-0000-00000000000c']::uuid[],
    180, 200, 'aparelho-ana', 'app', null
  )$$,
  '42501', 'not_a_contact', 'só contato existente'
);

select ok(
  (public.destination_trip_start(
    -23.55, -46.63, 'Rua Augusto dos Anjos, 330',
    array['00000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-00000000000d']::uuid[],
    180, 200, 'aparelho-ana', 'app', now() + interval '40 minutes'
  ) ->> 'active')::boolean,
  'inicia a viagem de destino'
);

select throws_ok(
  $$select public.destination_trip_start(
    -23.56, -46.64, 'Outro',
    array['00000000-0000-0000-0000-00000000000b']::uuid[],
    60, 200, 'aparelho-ana', 'app', null
  )$$,
  'P0001', 'trip_active', 'só uma sessão ativa'
);

select is(
  (select count(*) from public.destination_trips
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  1::bigint, 'uma linha de viagem (sem histórico)'
);

-- Visibilidade: João (grupo) vê Ana; Bia não.
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select public.destination_trip_location(
  (select id from public.destination_trips where user_id = '00000000-0000-0000-0000-00000000000a'),
  -23.548, -46.635, 12::real, 8::real, 80::smallint, now()
);

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000b", "role": "authenticated"}', true);
select ok(
  (select lat from public.get_group_locations('10000000-0000-0000-0000-000000000001')
   where user_id = '00000000-0000-0000-0000-00000000000a') is not null,
  'destinatário no grupo vê a posição exata'
);
select is(
  (select commute_active from public.get_group_locations('10000000-0000-0000-0000-000000000001')
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  true, 'indicador de viagem no mapa do grupo'
);

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000d", "role": "authenticated"}', true);
select is(
  (select dest_label from public.list_visible_trips()
   where traveler_id = '00000000-0000-0000-0000-00000000000a'),
  'Rua Augusto dos Anjos, 330',
  'amigo destinatário vê o destino e o overlay'
);

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000c", "role": "authenticated"}', true);
select is(
  (select count(*) from public.list_visible_trips()),
  0::bigint, 'quem não é destinatário não vê a viagem'
);

-- Chegada: posição dentro de 200 m do destino.
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select is(
  public.destination_trip_location(
    (select id from public.destination_trips where user_id = '00000000-0000-0000-0000-00000000000a'),
    -23.55, -46.63, 8::real, 1::real, 80::smallint, now()
  ) ->> 'reason',
  'arrived',
  'chegar no raio encerra a viagem'
);
select is(
  (select count(*) from public.destination_trips
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  0::bigint, 'sessão apagada ao chegar (sem histórico)'
);

reset role;
select is(
  (select count(*) from public.notifications_outbox
   where type = 'destination_trip_arrived'
     and user_id = '00000000-0000-0000-0000-00000000000b'),
  1::bigint, 'João recebe aviso de chegada'
);

-- sharing:stop encerra viagem de destino
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select ok(
  (public.destination_trip_start(
    -23.56, -46.64, 'Praça da Sé',
    array['00000000-0000-0000-0000-00000000000b']::uuid[],
    30, 150, 'aparelho-ana', 'app', null
  ) ->> 'active')::boolean,
  'nova viagem depois da chegada'
);

reset role;
set local role service_role;
select ok(
  (public.integration_stop_sharing(
    '00000000-0000-0000-0000-00000000000a', null, null
  ) ->> 'trip_ended')::boolean,
  'sharing:stop encerra a viagem de destino'
);

reset role;
select is(
  (select count(*) from public.destination_trips
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  0::bigint, 'viagem some após sharing:stop'
);

-- Scope trip:start e tokens não leem Casa/Trabalho
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
select lives_ok(
  $$select public.create_integration_token(
    'assistente-viagem', array['read', 'trip:start'], null, 90
  )$$,
  'cria token com trip:start'
);

reset role;
set local role service_role;
select throws_ok(
  $$select * from public.user_saved_places$$,
  '42501', null, 'service_role segue sem ler Casa/Trabalho'
);
select throws_ok(
  $$select public.commute_save_rule(
    -23.55, -46.63, 200, -23.56, -46.65, 200, true,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"}]'::jsonb
  )$$,
  '42501', null, 'token não cria regra de trajeto automático'
);

select ok(
  (public.integration_destination_trip_start(
    '00000000-0000-0000-0000-00000000000a',
    -23.57, -46.65, 'Av. Paulista, 1000',
    array['00000000-0000-0000-0000-00000000000b']::uuid[],
    60, 200, null
  ) ->> 'status') = 'waiting_device',
  'API inicia viagem aguardando aparelho'
);

select is(
  public.integration_destination_trip_get(
    '00000000-0000-0000-0000-00000000000a'
  ) ->> 'status',
  'waiting_device',
  'GET /trips/current mostra aguardando aparelho'
);

-- Expiração sem aparelho
reset role;
update public.destination_trips
set waiting_until = now() - interval '1 minute'
where user_id = '00000000-0000-0000-0000-00000000000a';
select internal.commute_cleanup();

set local role service_role;

select is(
  public.integration_destination_trip_get(
    '00000000-0000-0000-0000-00000000000a'
  ) ->> 'active',
  'false',
  'sem aparelho em 10 min a viagem expira'
);

select * from finish();
rollback;
