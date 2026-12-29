# Trajeto automático — Pino

Compartilha a localização **só na ida e na volta** do trabalho, com cercas
nativas (Casa e Trabalho). Fora do trajeto o GPS fica parado. Recurso
opcional, 18+, desligado por padrão.

## O que o usuário vê

Menu do mapa → **Trajeto automático**. Marca Casa e Trabalho (raio 150–500 m,
padrão 200 m), escolhe os grupos e a precisão (exata ou aproximada), pode
restringir a dias e horários (sugestão: dias úteis, 7h–9h30 e 17h–19h30) e a
duração máxima (30–180 min, padrão 90). A automação fica **neste aparelho**.

Durante o trajeto o mapa mostra **Trajeto automático**. Dá para **Parar este
trajeto**, **Pausar hoje** ou **Desativar**.

## Deploy (Hugo)

Não rode estes comandos sem querer publicar.

1. `supabase db push --remote --dry-run` e depois `supabase db push --remote`
   (migration `20261230000000_commute.sql`).
2. `supabase functions deploy send-push` (textos novos de push).
3. **Não** é preciso redeploy do `integration-api`: `sharing:stop` já encerra
   a sessão de trajeto no banco. Tokens `pino_` **não** criam regra e **não**
   leem Casa/Trabalho.
4. Play Console: declaração de localização em segundo plano + vídeo (roteiro
   abaixo) + declaração do serviço em primeiro plano (`location`).
5. App Store Connect: notas da revisão (abaixo).

Se o projeto **não** tiver `pg_cron`, a limpeza de sessões vencidas e da fila
de push (24 h) roda nas RPCs `commute_start`, `commute_location` e
`ingest_location`. Com `pg_cron`, o job `pino-commute-cleanup` roda a cada
minuto.

## Google Play — declaração de localização em segundo plano

**Texto sugerido (colar no Play Console):**

> O Pino usa localização em segundo plano somente no recurso opcional “Trajeto
> automático”. O usuário marca Casa e Trabalho, escolhe os grupos e ativa o
> recurso. O sistema monitora duas cercas geográficas. Ao sair de Casa ou do
> Trabalho na janela configurada, o app compartilha a posição com os grupos
> escolhidos durante o trajeto (no máximo 90 minutos) e para ao chegar, ao
> voltar, ao tocar em Parar ou ao expirar o prazo. Sem o trajeto automático
> ligado, o Pino não rastreia em segundo plano além do compartilhamento
> manual já existente, que o usuário liga na hora, e da viagem opcional
> “Compartilhar até chegar” (também ligada na hora, até um destino). Não há
> histórico de trajetos.

**Vídeo (até ~30 s):**

1. Abrir o Pino logado, mapa visível.
2. Menu → Trajeto automático.
3. Mostrar a tela de aviso em destaque (“Concordo e continuar”).
4. Pedido de “Permitir o tempo todo”.
5. Marcar Casa e Trabalho, escolher um grupo, ativar.
6. Voltar ao mapa; (se possível) sair da cerca e mostrar o indicador
   “Trajeto automático” e a notificação com ação Parar.

## App Store — notas da revisão

O Pino pede localização **Sempre** só ao ativar o Trajeto automático
(opcional). Com “Ao usar”, o compartilhamento **manual** continua
funcionando. As cercas usam `startMonitoring(for:)` (iOS 15). Não há
histórico. Conta de revisão: a mesma do TestFlight, com um grupo Família e
dois pontos que o revisor possa marcar no mapa.

Diretrizes: 2.5.4, 5.1.1, 5.1.5.

## Checklist em aparelho real

- [ ] Ativar com aviso em destaque e “Sempre” / “o tempo todo”.
- [ ] Recusar a permissão: recurso fica desligado; manual continua.
- [ ] Sair de Casa na janela: sessão inicia, notificação (Android) com Parar.
- [ ] Chegar no Trabalho: sessão acaba, GPS desliga.
- [ ] Sair fora da janela: nada é compartilhado.
- [ ] Parar na notificação: a mesma perna não reinicia.
- [ ] `sharing:stop` da API de integrações: encerra a sessão e bloqueia a perna.
- [ ] Arrastar o app dos recentes no Android: o trajeto **continua** (serviço
      sem `stopWithTask`); o compartilhamento **manual** ainda encerra.
- [ ] Reiniciar o aparelho: cercas voltam (depois do primeiro desbloqueio no iOS).
- [ ] Xiaomi: autostart. Samsung: tirar dos apps em suspensão.
- [ ] Sair da conta: cercas saem do aparelho.
- [ ] Segundo celular: mostra que a automação está no outro.

## Compartilhamento manual e bateria

O GPS do compartilhamento manual (precisão máxima, 25 s no Android) **não**
foi alterado neste PR: mudar a cadência afetaria quem já usa “até desligar”.
O trajeto automático usa 150 m / 30 s (adaptativo) e wakelocks curtos.
