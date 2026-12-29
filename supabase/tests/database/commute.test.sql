-- Trajeto automático: RLS, janelas, idempotência, expiração, aproximado,
-- prioridade do manual, sem histórico, sharing:stop e tokens.
begin;
create extension if not exists pgtap with schema extensions;
select plan(53);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000a', 'ana@teste.local', '{"full_name": "Ana"}'),
  ('00000000-0000-0000-0000-00000000000b', 'joao@teste.local', '{"full_name": "João"}'),
  ('00000000-0000-0000-0000-00000000000c', 'bia@teste.local', '{"full_name": "Bia"}'),
  ('00000000-0000-0000-0000-00000000000d', 'carlos@teste.local', '{"full_name": "Carlos"}');
update public.profiles set birth_date = '1990-01-01';
update public.profiles
set notify_commute_trips = true
where id = '00000000-0000-0000-0000-00000000000b';

insert into public.groups (id, name, kind, created_by) values
  ('10000000-0000-0000-0000-000000000001', 'Família', 'family', '00000000-0000-0000-0000-00000000000a'),
  ('10000000-0000-0000-0000-000000000002', 'Amigos', 'friends', '00000000-0000-0000-0000-00000000000a');
insert into public.group_members (group_id, user_id, role) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'admin'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'member'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000a', 'admin'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-00000000000c', 'member');

-- ingest recusa prazo vencido ----------------------------------------------
insert into public.sharing_settings (
  group_id, user_id, mode, temporary_until, precision, consent_version, source
) values (
  '10000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-00000000000a',
  'temporary', now() - interval '1 minute', 'exact', 'v1', 'manual'
);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select is(
  public.ingest_location(-23.55, -46.63) ->> 'reason',
  'not_sharing',
  'ingest_location recusa posição com prazo vencido'
);

-- Salvar regra --------------------------------------------------------------
select ok(
  (public.commute_save_rule(
    -23.55, -46.63, 200,
    -23.56, -46.65, 200,
    true,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"},{"group_id":"10000000-0000-0000-0000-000000000002","precision":"approx"}]'::jsonb,
    '{1,2,3,4,5}'::int[],
    time '07:00', time '09:30',
    time '17:00', time '19:30',
    'America/Sao_Paulo',
    90,
    'aparelho-ana',
    'android'
  ) ->> 'enabled')::boolean,
  'salva e ativa a regra'
);

select is(
  (select count(*) from public.user_saved_places where user_id = '00000000-0000-0000-0000-00000000000a'),
  2::bigint, 'Casa e Trabalho ficam salvos'
);
select is(
  (select count(*) from public.consent_log
   where user_id = '00000000-0000-0000-0000-00000000000a' and action = 'commute_enabled'),
  1::bigint, 'ativar a regra registra consentimento'
);
reset role;
select is(
  (select count(*) from public.notifications_outbox
   where type = 'commute_enabled'
     and user_id = '00000000-0000-0000-0000-00000000000b'),
  1::bigint, 'membros são avisados ao ativar'
);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

-- RLS: coordenadas privadas ------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000b", "role": "authenticated"}', true);
select is(
  (select count(*) from public.user_saved_places),
  0::bigint, 'João não lê Casa/Trabalho da Ana'
);
select is(
  (select count(*) from public.commute_rules),
  0::bigint, 'João não lê a regra da Ana'
);
select is(
  public.commute_get_state() ->> 'configured',
  'false', 'estado vazio para quem não configurou'
);

-- Token / service_role não cria regra --------------------------------------
reset role;
set local role service_role;
select throws_ok(
  $$select public.commute_save_rule(
    -23.55, -46.63, 200, -23.56, -46.65, 200, true,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"}]'::jsonb
  )$$,
  '42501', null, 'service_role não executa commute_save_rule'
);
select throws_ok(
  $$select * from public.user_saved_places$$,
  '42501', null, 'service_role não lê user_saved_places'
);
select throws_ok(
  $$select public.commute_get_state()$$,
  '42501', null, 'service_role não lê Casa/Trabalho via commute_get_state'
);
select throws_ok(
  $$select * from public.commute_rules$$,
  '42501', null, 'service_role não lê commute_rules'
);

-- Janela e fuso (terça 29/12/2026, BRT = UTC-3) ----------------------------
reset role;
select ok(
  internal.commute_window_ok(
    r, 'to_work', timestamptz '2026-12-29 10:30:00+00'
  ),
  '07h30 BRT na terça entra na janela de ida'
)
from public.commute_rules r
where r.user_id = '00000000-0000-0000-0000-00000000000a';

select ok(
  not internal.commute_window_ok(
    r, 'to_work', timestamptz '2026-12-29 14:00:00+00'
  ),
  '11h BRT fica fora da janela de ida'
)
from public.commute_rules r
where r.user_id = '00000000-0000-0000-0000-00000000000a';

select ok(
  not internal.commute_window_ok(
    r, 'to_work', timestamptz '2027-01-02 10:30:00+00'
  ),
  'sábado não entra mesmo no horário de ida'
)
from public.commute_rules r
where r.user_id = '00000000-0000-0000-0000-00000000000a';

select ok(
  internal.commute_window_ok(
    r, 'to_home', timestamptz '2026-12-29 21:00:00+00'
  ),
  '18h BRT na terça entra na janela de volta'
)
from public.commute_rules r
where r.user_id = '00000000-0000-0000-0000-00000000000a';

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select is(
  public.commute_start(
    'to_work',
    now(),
    'outro-aparelho'
  ) ->> 'reason',
  'wrong_device',
  'automação fica presa a um aparelho'
);

select is(
  public.commute_start(
    'to_work',
    now() - interval '20 minutes',
    'aparelho-ana'
  ) ->> 'reason',
  'event_too_old',
  'evento de cerca antigo é descartado'
);

-- Prioridade do manual: Ana já compartilha na Família (vencido acima).
-- Liga manual contínuo na Família antes do trajeto.
select public.proto_set_sharing(
  '10000000-0000-0000-0000-000000000001', true, null
);

-- Relógio atual pode estar fora da janela: testa a função de janela
-- com horário válido injetado, e inicia com p_event_time na janela.
-- Para o start valer, o evento precisa ter < 15 min. Forçamos a regra
-- sem janela só neste bloco, depois restauramos.
select ok(
  (public.commute_save_rule(
    -23.55, -46.63, 200,
    -23.56, -46.65, 200,
    true,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"},{"group_id":"10000000-0000-0000-0000-000000000002","precision":"approx"}]'::jsonb,
    '{}'::int[],
    null, null, null, null,
    'America/Sao_Paulo',
    90,
    'aparelho-ana',
    'android'
  ) ->> 'enabled')::boolean,
  'janelas opcionais: qualquer horário'
);

select is(
  public.commute_start('to_work', now(), 'aparelho-ana') ->> 'started',
  'true',
  'inicia o trajeto com janela aberta'
);

select is(
  public.commute_start('to_work', now(), 'aparelho-ana') ->> 'idempotent',
  'true',
  'segundo start da mesma perna é idempotente'
);

select is(
  (select count(*) from public.commute_sessions
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  1::bigint, 'no máximo uma sessão ativa'
);

select is(
  (select mode::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and group_id = '10000000-0000-0000-0000-000000000001'),
  'continuous',
  'trajeto não altera grupo com compartilhamento manual'
);

select is(
  (select source::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and group_id = '10000000-0000-0000-0000-000000000001'),
  'manual',
  'Família continua com origem manual'
);

select is(
  (select source::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and group_id = '10000000-0000-0000-0000-000000000002'),
  'commute',
  'Amigos foi ligado pelo trajeto'
);

select is(
  (select commute_active from public.get_group_locations('10000000-0000-0000-0000-000000000002')
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  true, 'mapa vê o indicador de trajeto automático'
);

select is(
  (select count(*) from public.consent_log
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and action = 'settings_changed'
     and details ->> 'source' = 'commute'),
  0::bigint, 'ligar o trajeto não grava consent_log por perna'
);

reset role;
select is(
  (select count(*) from public.notifications_outbox
   where type = 'commute_started'
     and user_id = '00000000-0000-0000-0000-00000000000b'),
  1::bigint, 'João pediu aviso de início'
);
select is(
  (select count(*) from public.notifications_outbox
   where type = 'commute_started'
     and user_id = '00000000-0000-0000-0000-00000000000c'),
  0::bigint, 'Bia não pediu aviso de início (padrão desligado)'
);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

-- Chegada no trabalho (PostGIS) encerra ------------------------------------
select is(
  public.commute_location(
    (select id from public.commute_sessions where user_id = '00000000-0000-0000-0000-00000000000a'),
    -23.56, -46.65
  ) ->> 'reason',
  'arrived',
  'posição no destino encerra a sessão'
);

select is(
  (select count(*) from public.commute_sessions
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  0::bigint, 'sessão é apagada (sem histórico)'
);

select is(
  (select mode::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and group_id = '10000000-0000-0000-0000-000000000001'),
  'continuous',
  'fim do trajeto não desliga o compartilhamento manual'
);

select is(
  (select mode::text from public.sharing_settings
   where user_id = '00000000-0000-0000-0000-00000000000a'
     and group_id = '10000000-0000-0000-0000-000000000002'),
  'off',
  'fim do trajeto desliga só o que ele ligou'
);

-- Modo aproximado: sem push de chegada (revelaria o lugar)
reset role;
select is(
  (select count(*) from public.notifications_outbox
   where type = 'commute_arrived'
     and user_id = '00000000-0000-0000-0000-00000000000c'),
  0::bigint, 'aproximado não recebe aviso de chegada'
);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

-- Parada manual bloqueia a mesma perna -------------------------------------
select is(
  public.commute_start('to_home', now(), 'aparelho-ana') ->> 'started',
  'true',
  'volta inicia depois da chegada'
);

select ok(
  (public.commute_end(
    (select id from public.commute_sessions where user_id = '00000000-0000-0000-0000-00000000000a'),
    'manual_stop'
  ) ->> 'ended')::boolean,
  'parada manual encerra a sessão'
);

select is(
  public.commute_start('to_home', now(), 'aparelho-ana') ->> 'reason',
  'blocked',
  'a mesma perna não reinicia depois da parada manual'
);

select is(
  public.commute_start('to_work', now(), 'aparelho-ana') ->> 'started',
  'true',
  'a outra perna pode iniciar'
);

-- Expiração: prazo no passado ----------------------------------------------
reset role;
update public.commute_sessions
set expires_at = now() - interval '1 second',
    started_at = now() - interval '5 minutes'
where user_id = '00000000-0000-0000-0000-00000000000a';

set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select is(
  public.commute_location(
    (select id from public.commute_sessions where user_id = '00000000-0000-0000-0000-00000000000a'),
    -23.555, -46.64
  ) ->> 'reason',
  'no_session',
  'sessão vencida some no próximo envio'
);

select is(
  (select count(*) from public.commute_sessions
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  0::bigint, 'expiração apaga a sessão'
);

-- sharing:stop da API encerra e bloqueia -----------------------------------
select is(
  public.commute_start('to_work', now(), 'aparelho-ana') ->> 'started',
  'true',
  'nova ida depois da expiração'
);

reset role;
set local role service_role;
select ok(
  (public.integration_stop_sharing(
    '00000000-0000-0000-0000-00000000000a',
    null,
    null
  ) ->> 'commute_ended')::boolean,
  'sharing:stop encerra o trajeto ativo'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select is(
  (select count(*) from public.commute_sessions
   where user_id = '00000000-0000-0000-0000-00000000000a'),
  0::bigint, 'sessão some após sharing:stop'
);

select is(
  public.commute_start('to_work', now(), 'aparelho-ana') ->> 'reason',
  'blocked',
  'sharing:stop impede o reinício da mesma perna'
);

-- Pausar hoje --------------------------------------------------------------
select ok(
  ((public.commute_pause(now() + interval '1 hour') ->> 'paused_until') is not null),
  'pausa grava prazo'
);
select is(
  public.commute_start('to_home', now(), 'aparelho-ana') ->> 'reason',
  'paused',
  'com pausa o trajeto não inicia'
);

select ok(
  (public.commute_pause(null) ->> 'paused_until') is null,
  'tirar a pausa limpa o prazo'
);

-- 18+ ----------------------------------------------------------------------
reset role;
update public.profiles set birth_date = null
where id = '00000000-0000-0000-0000-00000000000d';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000d", "role": "authenticated"}', true);
select throws_ok(
  $$select public.commute_save_rule(
    -23.55, -46.63, 200, -23.56, -46.65, 200, true,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"}]'::jsonb
  )$$,
  'P0001', 'birth_date_required', 'sem data de nascimento não ativa'
);

-- Sair do grupo remove o grupo da regra ------------------------------------
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);
delete from public.group_members
where group_id = '10000000-0000-0000-0000-000000000002'
  and user_id = '00000000-0000-0000-0000-00000000000a';
select is(
  (select count(*) from public.commute_rule_groups rg
   join public.commute_rules r on r.id = rg.rule_id
   where r.user_id = '00000000-0000-0000-0000-00000000000a'
     and rg.group_id = '10000000-0000-0000-0000-000000000002'),
  0::bigint, 'sair do grupo tira o grupo da regra'
);

-- Desativar registra consentimento e não deixa histórico de sessão ---------
select ok(
  (not (public.commute_save_rule(
    -23.55, -46.63, 200,
    -23.56, -46.65, 200,
    false,
    '[{"group_id":"10000000-0000-0000-0000-000000000001","precision":"exact"}]'::jsonb,
    '{}'::int[],
    null, null, null, null,
    'America/Sao_Paulo', 90, 'aparelho-ana', 'android'
  ) ->> 'enabled')::boolean),
  'desativa a regra'
);
select is(
  (select count(*) from public.consent_log
   where user_id = '00000000-0000-0000-0000-00000000000a' and action = 'commute_disabled'),
  1::bigint, 'desativar registra consentimento'
);
select is(
  (select count(*) from public.commute_sessions),
  0::bigint, 'não resta sessão ao desativar'
);

-- Limpeza de outbox antiga -------------------------------------------------
reset role;
insert into public.notifications_outbox (user_id, type, payload, created_at)
values (
  '00000000-0000-0000-0000-00000000000b',
  'commute_started',
  '{}'::jsonb,
  now() - interval '25 hours'
);
select internal.commute_cleanup();
select is(
  (select count(*) from public.notifications_outbox
   where type = 'commute_started'
     and created_at < now() - interval '24 hours'),
  0::bigint, 'avisos de trajeto somem em 24 h'
);

select * from finish();
rollback;
