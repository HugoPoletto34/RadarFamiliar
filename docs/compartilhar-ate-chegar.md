# Compartilhar até chegar — Pino

Viagem pontual até um destino: quem você escolhe vê sua posição **exata** só
enquanto você está a caminho. Reusa a sessão única de trajeto (não dá para
ter Trajeto automático e esta viagem ao mesmo tempo). Sem histórico.

## O que o usuário vê

Menu do mapa → **Compartilhar até chegar**, ou um toque longo no mapa.

1. Busca o endereço (sugestões enquanto digita, se a chave Google estiver no
   servidor) ou escolhe um recente **só neste aparelho**.
2. Marca as pessoas (membros dos seus grupos e amigos aceitos).
3. Vê a chegada prevista, ajusta duração (padrão 3 h) e raio (100–500 m,
   padrão 200 m) e toca em começar.

A rastreamento para ao entrar no raio, ao expirar o prazo ou em **Parar**
(notificação persistente no Android + no app). Destinatários veem o viajante
no mapa com o rótulo do destino e o ETA.

## Deploy (Hugo)

Não rode estes comandos sem querer publicar. Dependem do Trajeto automático
já aplicado (`20261230000000_commute.sql`).

1. `supabase db push --remote --dry-run` e depois `supabase db push --remote`
   (migration `20261231000000_destination_trips.sql`).
2. Segredo da Function (não commitar o valor):

   ```powershell
   supabase secrets set GOOGLE_PLACES_API_KEY="..." --project-ref xccwmeuubelmopifwtpk
   ```

   Sem a chave, a busca cai no Nominatim (só ao enviar, nunca a cada tecla).
3. `supabase functions deploy places-search`
4. `supabase functions deploy integration-api --no-verify-jwt`
5. `supabase functions deploy send-push` (textos novos de viagem)

O token `pino_` **não** cria Trajeto automático e **não** lê Casa/Trabalho.
`trip:start` vem **desligado** no formulário, com aviso. `sharing:stop` também
encerra uma viagem de destino.

## API de integração

Fluxo “compartilhe minha localização até Rua Augusto dos Anjos, 330 com
Yngrid”: `GET /contacts` → `POST /trips`. Detalhes e `curl` em
[integration-api.md](integration-api.md).

`GET /trips/current` devolve `waiting_device` até a primeira posição (até
10 min). No Android, um push de alta prioridade tenta ligar o serviço se
houver localização em segundo plano. No iOS, o dono toca em
**Iniciar viagem até &lt;destino&gt;?**.

## Google Places

A chave **não** entra no app. Só `GOOGLE_PLACES_API_KEY` no runtime da
Function `places-search` (e da `integration-api`, que reusa o mesmo módulo).
Consultas **não** são logadas com coordenadas. Limite: 30 buscas/minuto por
usuário.

## Checklist em aparelho real

- [ ] Menu → Compartilhar até chegar: digitar um endereço e ver sugestões
      (com a chave Google) ou buscar ao enviar (Nominatim).
- [ ] Toque longo no mapa escolhe o ponto como destino.
- [ ] Recentes ficam só neste aparelho; desinstalar apaga.
- [ ] Escolher uma pessoa, ver ETA, iniciar; mapa mostra destino e precisão
      exata.
- [ ] Destinatário recebe “está indo para … chegada prevista ~HH:MM” e vê o
      viajante no mapa.
- [ ] Entrar no raio (~200 m): viagem acaba; destinatário recebe “chegou”.
- [ ] Parar na notificação (Android) ou no app: “compartilhamento encerrado”.
- [ ] Assistente com `trip:start`: `GET /contacts` + `POST /trips`; o dono
      recebe “Viagem iniciada pelo assistente — Parar”.
- [ ] Android em segundo plano: o serviço nativo inicia se “o tempo todo”
      estiver permitido.
- [ ] iOS: notificação “Iniciar viagem até …?”; um toque liga o GPS.
- [ ] Sem posição em 10 min: `GET /trips/current` mostra encerrada
      (`waiting_device` expirou).
- [ ] Token sem `trip:start` toma 403 em `POST /trips`.
- [ ] Token **não** lê Casa/Trabalho nem cria regra de trajeto.
