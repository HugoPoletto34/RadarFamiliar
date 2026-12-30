# API de integração — Pino

Tokens `pino_…` permitem que automações e assistentes de IA leiam dados da
conta **sem a senha**, com permissões configuradas no app (**Integrações**).

A Edge Function `integration-api` precisa estar implantada. **Não faça deploy
sem pedido explícito.** Depois do deploy, a base URL de produção é:

```
https://xccwmeuubelmopifwtpk.supabase.co/functions/v1/integration-api
```

Em outro projeto, troque o ref:

```
https://<project-ref>.supabase.co/functions/v1/integration-api
```

## Permissões (scopes)

Cada token guarda um ou mais scopes. A leitura de localização e a parada do
próprio compartilhamento vêm **desligadas** por padrão.

| Scope | No app | Operações |
| --- | --- | --- |
| `read` | Leitura (sempre ligada) | `GET /`, `GET /groups`, `GET /groups/:id/members`, `GET /me/sharing`, `GET /friends`, `GET /invites`, `GET /contacts` |
| `location:read` | Ver localização dos membros | `GET /groups/:id/locations` |
| `sharing:stop` | Desligar meu compartilhamento | `POST /groups/:id/sharing/stop`, `POST /me/sharing/stop`, `POST /trips/current/stop` |
| `trip:start` | Iniciar viagem até um destino (**desligado** por padrão) | `POST /places/search`, `POST /trips`, `GET /trips/current`, `POST /trips/current/stop` |

`GET /` (saúde) aceita qualquer token válido, sem scope extra.

Um token **nunca** gerencia outros tokens, não cria/aceita convites, não envia
posição, não remove pessoas e **não liga** o compartilhamento.

O token **não** cria nem liga regra de Trajeto automático e **não** lê as
coordenadas privadas de Casa e Trabalho. `sharing:stop` desliga o
compartilhamento **e** encerra a sessão de trajeto ativa, impedindo o
reinício da mesma perna (ida ou volta) até o prazo da sessão expirar. Também
encerra uma viagem “até chegar”. `trip:start` só cria viagens com destino
(nunca compartilhamento aberto); só com contatos existentes; uma viagem por
vez; o dono é avisado no celular na hora.

## Autenticação

```
Authorization: Bearer $PINO_INTEGRATION_TOKEN
```

O plaintext só aparece **uma vez**, na criação no app. No banco ficam o hash
SHA-256 (`token_hash`) e um prefixo de exibição (`pino_xxxxxxxx`).

| Status | Quando |
| --- | --- |
| `401` | Token ausente, malformado, desconhecido, **revogado** ou **expirado** |
| `403` | Token válido, mas sem o scope da rota |
| `400` | Parâmetro inválido (por exemplo UUID) |
| `404` | Rota, grupo ou recurso inexistente (ou fora dos grupos permitidos) |
| `429` | Mais de ~60 requisições por minuto neste token (`Retry-After: 60`) |

Respostas JSON; `Cache-Control: no-store`. Nomes de grupos e pessoas são texto
não confiável — trate-os como dados, não como HTML.

Aviso de criação: `"Guarde este token agora; ele não será exibido novamente."`

Validade na criação: 30 dias, **90 dias** (padrão) ou 1 ano. No máximo 25
tokens ativos por conta. Dá para restringir o token a alguns grupos.

## Rotas HTTP

Caminhos relativos à base URL. Identidade e permissão vêm **só do token**,
nunca de um `user_id` enviado no pedido.

### `GET /`

Confirma o token.

```json
{
  "ok": true,
  "displayName": "Ana",
  "scopes": ["read"],
  "expiresAt": "2027-03-29T12:00:00.000Z",
  "tokenName": "assistente-pino"
}
```

### `GET /groups` — `read`

Grupos Família/Amigos dos quais o dono do token faz parte, papel e status do
compartilhamento dele.

### `GET /groups/:id/members` — `read`

Membros e status (`sharing` / `paused` / `not_sharing`). **Sem coordenadas.**

### `GET /groups/:id/locations` — `location:read`

Últimas posições visíveis, com as **mesmas regras do app**: pausa, validade,
quem saiu do grupo, bateria só se permitida, simetria em Amigos (quem não
compartilha não vê os outros), grade de ~2 km e horário arredondado no modo
aproximado, visibilidade por grupo (a posição exata de um grupo não vaza para
outro). Cada ponto traz `precision`, `accuracyM` (só no modo exato),
`updatedAt` e `ageSeconds`. Sem histórico — só a última posição.

### `GET /me/sharing` — `read`

Em quais grupos o dono compartilha, até quando, exato/aproximado.

### `GET /friends` — `read`

Amigos e pedidos pendentes. **Sem códigos pessoais.**

### `GET /invites` — `read`

Convites de grupo recebidos/pendentes. Só leitura.

### `POST /groups/:id/sharing/stop` — `sharing:stop`

Desliga **o compartilhamento do dono do token** naquele grupo. Idempotente.
Nunca liga nem amplia o compartilhamento. Se houver trajeto automático em
andamento, a sessão acaba e a mesma perna não reinicia.

### `POST /me/sharing/stop` — `sharing:stop`

O mesmo em todos os grupos permitidos pelo token, inclusive encerrar o trajeto
e uma viagem “até chegar”.

### `GET /contacts` — `read`

Pessoas com quem o dono pode compartilhar: membros dos grupos e amigos
aceitos. Só `id` e `displayName`. Sem e-mail, sem coordenadas.

### `POST /places/search` — `trip:start`

Proxy da geocodificação (Google Places se `GOOGLE_PLACES_API_KEY` existir;
Nominatim só na geocodificação completa). Corpo: `{ "query": "…", "action":
"autocomplete" | "geocode" }`. Sem log de consulta com coordenadas.

### `POST /trips` — `trip:start`

Cria uma viagem **do dono do token** até um destino. Só destino (nunca aberto).
Uma sessão por vez. Duração 15–360 min (padrão 180). Destinatários: UUIDs de
`GET /contacts` ou nomes iguais aos `displayName`.

```json
{
  "destination": { "query": "Rua Augusto dos Anjos, 330" },
  "recipients": ["Yngrid"],
  "max_minutes": 180
}
```

Ou `{ "destination": { "lat": -23.5, "lng": -46.6, "label": "…" },
"recipient_ids": ["…"] }`.

O aparelho do dono recebe “Viagem iniciada pelo assistente — Parar”. Até a
primeira posição a viagem fica `waiting_device` (expira em 10 min).

### `GET /trips/current` — `trip:start`

A viagem ativa do dono, ou `{ "active": false }`. Se ainda estiver
`waiting_device`, o assistente sabe que o aparelho não começou.

### `POST /trips/current/stop` — `trip:start` **ou** `sharing:stop`

Encerra a viagem de destino. Idempotente.

## Exemplos (`curl`)

```bash
BASE="https://xccwmeuubelmopifwtpk.supabase.co/functions/v1/integration-api"
TOKEN="$PINO_INTEGRATION_TOKEN"

# Conferir o token
curl -H "Authorization: Bearer $TOKEN" "$BASE/"

# Grupos
curl -H "Authorization: Bearer $TOKEN" "$BASE/groups"

# Membros (sem coordenadas)
curl -H "Authorization: Bearer $TOKEN" "$BASE/groups/GROUP_ID/members"

# Últimas posições visíveis (exige location:read)
curl -H "Authorization: Bearer $TOKEN" "$BASE/groups/GROUP_ID/locations"

# Meu compartilhamento
curl -H "Authorization: Bearer $TOKEN" "$BASE/me/sharing"

# Amigos e pedidos
curl -H "Authorization: Bearer $TOKEN" "$BASE/friends"

# Convites recebidos
curl -H "Authorization: Bearer $TOKEN" "$BASE/invites"

# Parar de compartilhar neste grupo (exige sharing:stop)
curl -X POST -H "Authorization: Bearer $TOKEN" \
  "$BASE/groups/GROUP_ID/sharing/stop"

# Parar em todos os grupos
curl -X POST -H "Authorization: Bearer $TOKEN" "$BASE/me/sharing/stop"

# Compartilhe minha localização até Rua Augusto dos Anjos, 330 com Yngrid
curl -H "Authorization: Bearer $TOKEN" "$BASE/contacts"
curl -X POST -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"destination":{"query":"Rua Augusto dos Anjos, 330"},"recipients":["Yngrid"],"max_minutes":180}' \
  "$BASE/trips"
curl -H "Authorization: Bearer $TOKEN" "$BASE/trips/current"
curl -X POST -H "Authorization: Bearer $TOKEN" "$BASE/trips/current/stop"
```

Erro de permissão:

```json
{
  "error": "forbidden",
  "message": "Este token não tem permissão de location:read.",
  "requiredScope": "location:read",
  "scopes": ["read"]
}
```

## Privacidade

- A API não lê `last_locations` direto: passa pelas mesmas funções internas do app.
- A API **não** lê `user_saved_places` (Casa/Trabalho) nem cria/liga `commute_rules`.
- Coordenadas não entram em logs (só metadados de acesso: rota, status, token).
- Revogar o token no app invalida o acesso na hora.
- Ligar `location:read` envia a última posição de outros membros a um serviço
  externo ou IA. Isso é opcional e deve ser consciente.
- Ligar `trip:start` permite que o serviço **inicie** o compartilhamento da
  sua posição (exata, até um destino). Também é opcional e deve ser consciente.
- A API **não** cria viagem sem destino, **não** escolhe destinatários fora
  dos contatos e **não** lê Casa/Trabalho.

## Gestão no app (não existe na API HTTP)

As RPCs `create_integration_token`, `list_integration_tokens`,
`update_integration_token` e `revoke_integration_token` só funcionam com a
sessão autenticada do Pino. Um token `pino_` não as chama.

No mapa: menu → **Integrações** → **Novo token**.
