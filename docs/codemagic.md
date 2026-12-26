# Publicação: GitHub Actions, Supabase, App Store e Play Store

O deploy automático segue o modelo do `ilover-mobile` (`.github/workflows/main.yml`): GitHub Actions na `main`, secrets no environment **`cicd`**, iOS no TestFlight, Android só como artifact (sem Play). A diferença é que aqui existem os flavors `dev` e `prod`, e só o `prod` é publicado. Não há job de backend (Supabase/Firebase): ver `AGENTS.md`.

O flavor `dev` aponta para o Supabase local (`10.0.2.2`) e serve só no emulador. Por isso ele não tem workflow de loja.

## CI/CD no GitHub Actions

Em todo push na `main` (e via **Run workflow**), [`.github/workflows/deploy.yml`](../.github/workflows/deploy.yml) (`name: Deploy`) executa em paralelo:

1. **Android** (`build-android`, `ubuntu-latest`): gera APK release do flavor `prod` e sobe o artifact `android-apk`. Sem publicação na Play Store.
2. **iOS** (`build-ios`, `macos-15`, Xcode 26.3): gera IPA `prod` assinado, publica no TestFlight e sobe o artifact `ios-ipa`.

Checagens (`analyze`, `test`, APK debug `dev`, simulador iOS, pgTAP) continuam em [`.github/workflows/ci.yml`](../.github/workflows/ci.yml), que **não** publica.

`concurrency.group: deploy-main` com `cancel-in-progress: false` evita que um push rápido aborte um upload de TestFlight em andamento.

Os triggers automáticos do Codemagic (`push` em `main` / tags `v*`) estão desligados para não duplicar build number. Os workflows em [`codemagic.yaml`](../codemagic.yaml) continuam disponíveis para disparo **manual** no painel.

Flutter pinado em **3.44.6** (mesmo do `ci.yml`). `IS_BETA: "false"`. Bundle iOS: `br.com.radarfamiliar`. Apple ID: `6831807632`.

### Secrets (Environment `cicd`)

Os secrets ficam no **Environment** `cicd` (Settings → Environments → cicd), **não** em Repository secrets. Cada job de deploy declara `environment: cicd`.

Crie o environment `cicd` se ainda não existir, e adicione:

| Secret | Obrigatório | Uso |
| --- | --- | --- |
| `SUPABASE_URL` | sim | URL `https://…supabase.co` do projeto na nuvem |
| `SUPABASE_PUBLISHABLE_KEY` | sim | Publishable key (`sb_publishable_…` ou `anon`). Nunca a secret key |
| `GOOGLE_MAPS_API_KEY` | não | Maps SDK Android/iOS; sem ela o app usa OpenStreetMap |
| `APP_STORE_CONNECT_ISSUER_ID` | iOS | Issuer ID da API key (Users and Access → Integrations) |
| `APP_STORE_CONNECT_KEY_IDENTIFIER` | iOS | Key ID da API key (papel **App Manager**) |
| `APP_STORE_CONNECT_PRIVATE_KEY` | iOS | Conteúdo do arquivo `.p8` |
| `CERTIFICATE_PRIVATE_KEY` | iOS | Chave privada do certificado iOS Distribution (PEM) |

Não é necessário secret do Play Console: o Android no Actions só gera APK como artifact. A **secret key** do Supabase (antiga `service_role`) **não** entra no environment.

O `scripts/ci/write_env.sh prod` gera `env/prod.json` e `ios/Flutter/Secrets.xcconfig` durante a build (fora do git) a partir desses secrets.

### Versionamento

Lógica: [`scripts/ci/version_helpers.sh`](../scripts/ci/version_helpers.sh). O `pubspec.yaml` é só referência local; em CI o número é recalculado e nunca deve ser alterado sem pedido explícito.

- **iOS:** maior entre TestFlight (`--platform IOS --all-versions`), App Store, `pubspec.yaml` e `GITHUB_RUN_NUMBER`, mais 1.
- **Android:** maior entre `pubspec.yaml` e `GITHUB_RUN_NUMBER`, mais 1.

Build name: `MAJOR.MINOR` do `pubspec.yaml` + esse número (ex.: `1.0.7`). Com `IS_BETA: "true"` ficaria `1.0.7-beta`. `validate_build_number` falha se o número não for estritamente maior que o já conhecido.

### Assinatura iOS no Actions

1. `keychain initialize`
2. `app-store-connect fetch-signing-files br.com.radarfamiliar --type IOS_APP_STORE --create`
3. `keychain add-certificates`
4. `xcode-project use-profiles --project ios/Runner.xcodeproj --export-options-plist="$RUNNER_TEMP/export_options.plist"` — o CLI casa o perfil pelo bundle id das configs `Release-prod` / scheme `prod`; não há flag `--flavor`.
5. `flutter build ipa --release --flavor prod … --export-options-plist=…`
6. `app-store-connect publish --path <ipa>`

## Codemagic (só manual)

| Workflow | Quando roda | O que faz |
| --- | --- | --- |
| `checks` | **manual** | `flutter analyze` e `flutter test` (Linux) |
| `android-prod` | **manual** | AAB e APK universal `prod` assinados (`radar_upload`); sem publicação automática no Play |
| `ios-prod` | **manual** | IPA `prod` assinado e enviado para o TestFlight |

## Ordem

1. Supabase na nuvem (seção 1). Sem ele, a build de produção não tem backend.
2. Tirar o app da dependência das RPCs do protótipo (seção 1.5). Sem isso, a build de produção abre e falha no mapa.
3. Environment GitHub `cicd` com os secrets da tabela acima, depois o primeiro push na `main` (ou **Run workflow**).
4. Apple: App ID, app no App Store Connect, assinatura (seção 3); o job `build-ios` envia ao TestFlight.
5. Google Play (seção 4): o primeiro `.aab` ainda é manual (Codemagic `android-prod` ou build local). O Actions só gera APK.
6. Opcionais: chave do Google Maps e Firebase/push (seção 5).

## 1. Supabase na nuvem (região São Paulo)

### 1.1 Criar o projeto

1. Em [supabase.com/dashboard](https://supabase.com/dashboard), crie uma organização (o plano Free serve para começar) e depois **New project**:
   - Name: `radar-familiar`
   - Region: **South America (São Paulo)** (`sa-east-1`)
   - Database password: gere uma senha forte e guarde-a num gerenciador de senhas. Ela é pedida no `supabase link` e no `supabase db push`, e não vai em nenhum arquivo do repositório.
2. Anote o **Project ref**: o trecho `abcd1234` de `https://abcd1234.supabase.co`, que também aparece em Settings → General.
3. Em **Settings → API Keys**, copie:
   - **Project URL**, que vira `SUPABASE_URL`.
   - **Publishable key** (`sb_publishable_...`), que vira `SUPABASE_PUBLISHABLE_KEY`. Ela pode ir no app, porque quem protege os dados é o RLS. Também funciona a chave legada `anon`.
   - A **secret key** (antiga `service_role`) **não** é usada: o projeto não tem Edge Functions, e o app nunca deve recebê-la. Não a coloque no environment `cicd`, no Codemagic nem em `env/*.json`.

No plano Free, um projeto sem uso por 7 dias é pausado e não há backup point-in-time. Para usuários reais, avalie o plano Pro.

### 1.2 Subir as migrations

Na raiz do repositório:

```powershell
supabase login
supabase link --project-ref <project-ref>   # pede a senha do banco
supabase db push --remote --dry-run                # lista as migrations que vão subir
supabase db push --remote
supabase migration list --remote            # local e remoto devem bater
```

`supabase db push` envia só `supabase/migrations/*.sql` (schema, RLS e RPCs). Ele **não** roda `supabase/seed.sql`. Nunca use `--include-seed` neste projeto: o seed cria as funções `dev_*` (amigos falsos em `auth.users`), que são só para o banco local.

### 1.3 Auth (Google + e-mail e senha)

Guia completo: [auth.md](auth.md). Resumo no painel **Authentication**:

1. **Providers → Google**: ative e configure Client ID/secret (tipo *Web application* no Google Cloud). Redirect URLs do app: `br.com.radarfamiliar://login-callback`.
2. **Providers → Email**: ligado, com **Confirm email** ligado. Login diário é **senha**, não OTP.
3. **Emails → Templates**, em **Confirm sign up** (e recuperação, se usar): assunto `Seu código do Pino`, corpo `supabase/templates/otp.html` com `{{ .Token }}` — o código de 6 dígitos só na **confirmação do cadastro**.
4. **SMTP (obrigatório para usuários reais):** Resend ou Brevo com remetente de **domínio verificado** (não `@gmail.com` como remetente). Gmail direto no Supabase só serve para teste pontual com senha de app. Ver [supabase-prod.md](supabase-prod.md).

### 1.4 `env/prod.json` (local) e variáveis de CI

Para rodar contra a nuvem na sua máquina, copie `env/prod.example.json` para `env/prod.json` (ele fica fora do git) e preencha:

```json
{
  "FLAVOR": "prod",
  "SUPABASE_URL": "https://<project-ref>.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_...",
  "GOOGLE_MAPS_API_KEY": ""
}
```

```powershell
flutter run --flavor prod --dart-define-from-file=env/prod.json
```

No GitHub Actions, os mesmos valores ficam no environment `cicd` (seção acima). No Codemagic (manual), no grupo `radar_prod` (seção 2). O `scripts/ci/write_env.sh` gera `env/prod.json` e `ios/Flutter/Secrets.xcconfig` durante a build, e falha se faltar `SUPABASE_URL` ou `SUPABASE_PUBLISHABLE_KEY`, ou se a URL de produção não for `https://`.

### 1.5 Antes da primeira build de produção: RPCs do protótipo

Resolvido: `proto_set_sharing` está na migration `20261105100004_proto_production.sql`. Amizades e convites de grupo estão em `20261120000000_friends.sql` (`proto_ensure_group` foi removido). As funções `dev_*` (amigos simulados) continuam só no seed, e os botões delas só aparecem no flavor `dev`.

## 2. Repositório e Codemagic (fallback manual)

1. **Repositório remoto:** o Codemagic lê o código do GitHub, GitLab ou Bitbucket, e hoje o projeto está só nesta máquina. Crie um repositório **privado** (por exemplo `HugoPoletto34/radar-familiar`), depois `git remote add origin ...` e `git push -u origin main`.
2. Em [codemagic.io](https://codemagic.io), entre com a mesma conta do ilover. Em **Add application**, escolha o repositório e o tipo Flutter, com configuração por **codemagic.yaml**.
3. **Team settings → Integrations → Developer Portal:** a chave `apple_key` do ilover serve se o app ficar no mesmo time Apple. Se for outro time, crie uma API key no App Store Connect (Users and Access → Integrations → App Store Connect API, papel **App Manager**) e cadastre-a com o nome `apple_key`.
4. **Code signing identities:**
   - **iOS certificates:** o certificado *Apple Distribution* do ilover serve, porque um certificado vale para todos os apps do time.
   - **iOS provisioning profiles:** depois de criar o App ID (seção 3), use "Fetch profiles" ou crie um perfil *App Store* para `br.com.radarfamiliar`. O `ios_signing` do workflow escolhe o perfil pelo bundle id.
   - **Android keystores:** crie a identidade **`radar_upload`** (seção abaixo). **Não** use `kapital_android` — é de outro app.
5. **Environment variables**, grupo **`radar_prod`**. Marque todas como *Secure*:

| Variável | Valor |
| --- | --- |
| `SUPABASE_URL` | `https://<project-ref>.supabase.co` |
| `SUPABASE_PUBLISHABLE_KEY` | `sb_publishable_...` |
| `GOOGLE_MAPS_API_KEY` | opcional (seção 5) |
| `GOOGLE_PLAY_SERVICE_ACCOUNT_CREDENTIALS` | opcional; JSON da service account do Play Console |

6. No `codemagic.yaml`, preencha `IOS_APPLE_ID` com o Apple ID numérico do app, depois de criá-lo no App Store Connect.
7. Para disparar builds de loja no Codemagic: **Start new build** no painel (os triggers de push/tag estão desligados). O caminho automático é o push na `main` no GitHub Actions.

O build number no Codemagic é o maior entre loja, `pubspec.yaml` e contador do Codemagic, mais 1 — a mesma família de `scripts/ci/version_helpers.sh` usada no Actions.

### Criar keystore `radar_upload` no Codemagic

O workflow `android-prod` declara `android_signing: - radar_upload` no `codemagic.yaml`. Se o time só tiver outra referência (por exemplo `kapital_android`), a build falha com *No keystores with reference 'radar_upload'*. O Radar Familiar precisa da sua própria identidade de upload.

**1. Gerar o arquivo `.jks` (uma vez, fora do git):**

Na raiz do repositório, no PowerShell:

```powershell
.\scripts\ci\generate-upload-keystore.ps1
```

O script grava em `android/upload-keystore.jks` (ignorado pelo git), pede **senha do keystore**, **senha da chave** (Enter repete a do keystore) e **alias** (padrão `upload`), e roda `keytool` com RSA 2048 e validade 10000 dias. Anote **alias**, **senha do keystore** e **senha da chave** — os mesmos valores vão no painel do Codemagic e, se quiser, em `android/key.properties` local. Guarde cópia do `.jks`; o Codemagic não permite baixar de volta.

Alternativa manual: `keytool -genkey -v -keystore android/upload-keystore.jks ...` com os mesmos parâmetros.

**2. Painel Codemagic (admin do time):**

1. **Teams** → seu time → **codemagic.yaml settings** → **Code signing identities**.
2. Aba **Android keystores** → **Add** (ou arraste o arquivo).
3. **Reference name:** exatamente `radar_upload` (tem que bater com o `codemagic.yaml`).
4. Preencha **Keystore password**, **Key alias** (`<KEY_ALIAS>`, por exemplo `upload`) e **Key password** com os valores do passo 1.

**3. Variáveis `CM_KEYSTORE_*` na build (não é grupo `radar_prod`):**

Com a referência `radar_upload` no YAML, o Codemagic injeta na máquina de build ([documentação](https://docs.codemagic.io/yaml-code-signing/signing-android/)):

| Variável na build | Origem no painel |
| --- | --- |
| `CM_KEYSTORE_PATH` | caminho do `.jks` no runner |
| `CM_KEYSTORE_PASSWORD` | Keystore password |
| `CM_KEY_ALIAS` | Key alias |
| `CM_KEY_PASSWORD` | Key password |

O `scripts/ci/android_signing.sh` copia esses valores para `android/key.properties`. Não crie variáveis manuais com esses nomes no grupo `radar_prod`.

**Reaproveitar keystore local:** se você já gerou `upload-keystore.jks` ou `radar-upload.jks` na sua máquina, use o **mesmo arquivo** no upload do Codemagic. O repositório não contém `.jks` nem `.keystore` (estão no `.gitignore`); só paths de exemplo na documentação.

## 3. Apple (App Store / TestFlight)

1. **Apple Developer Program** ativo (o mesmo do ilover, se for o mesmo time).
2. **Certificates, Identifiers & Profiles → Identifiers:** crie o App ID explícito `br.com.radarfamiliar`. Ligue *Push Notifications* só quando o push for implementado no iOS.
3. **App Store Connect → Apps → New App:** plataforma iOS, nome "Pino" (se estiver ocupado, escolha outro), idioma principal português (Brasil), bundle id `br.com.radarfamiliar`, SKU `radar-familiar`. Copie o **Apple ID** numérico para `IOS_APPLE_ID`.
4. Rode `ios-prod`. A build aparece no TestFlight: adicione testadores internos.
5. Antes de enviar para revisão:
   - **Política de privacidade** publicada numa URL.
   - **App Privacy:** localização precisa, e-mail e identificador do usuário, ligados à identidade e não usados para rastreamento.
   - **Conta para o revisor:** e-mail/senha fixos — veja [apple-app-store-review.md](apple-app-store-review.md) (`revisor.apple@radarfamiliar.com`, script `create-apple-reviewer.ps1`).
   - Screenshots de iPhone 6,9" e 6,5".

O iOS ganhou os flavors no Xcode: configurações `Debug/Release/Profile-dev` e `-prod`, schemes `dev` e `prod`. No `dev`, o bundle é `br.com.radarfamiliar.dev` e o nome é "Pino Dev". No `prod`, `br.com.radarfamiliar` e "Pino". Isso foi feito editando o `project.pbxproj` sem Mac: a primeira build `ios-prod` é o teste real. Se o Xcode reclamar, abra `ios/Runner.xcworkspace` num Mac e confira em Runner → Info → Configurations.

## 4. Google Play

1. Conta de desenvolvedor do Google Play (taxa única).
2. Keystore de upload: gere e cadastre no Codemagic conforme **[Criar keystore `radar_upload` no Codemagic](#criar-keystore-radar_upload-no-codemagic)** (seção 2).

3. Para builds locais de release, crie `android/key.properties`, que fica fora do git:

```properties
storeFile=C:\\Projetos\\RadarFamiliar\\android\\upload-keystore.jks
storePassword=<STORE_PASSWORD>
keyAlias=<KEY_ALIAS>
keyPassword=<KEY_PASSWORD>
```

4. No Play Console, crie o app `br.com.radarfamiliar` e suba **à mão** o primeiro `.aab` do workflow `android-prod` na faixa de teste interno (o mesmo build também gera um `.apk` em `build/app/outputs/flutter-apk/`, útil para testes fora da loja). A API do Play não cria apps.
5. Para publicar direto pelo Codemagic: crie uma service account com acesso ao app, salve o JSON em `GOOGLE_PLAY_SERVICE_ACCOUNT_CREDENTIALS` e descomente `google_play:` no `codemagic.yaml`.
6. No Play Console, preencha também a Segurança de dados (localização precisa, e-mail) e a declaração de permissão de localização.

## 5. Opcionais

- **Google Maps:** crie uma chave no Google Cloud (exige conta de faturamento) com *Maps SDK for Android* e *Maps SDK for iOS*, restrita ao pacote e ao bundle `br.com.radarfamiliar`. Coloque-a em `GOOGLE_MAPS_API_KEY`. Sem chave, o app usa os tiles do OpenStreetMap, cuja política de uso não permite um app publicado. Para produção, use a chave do Google ou um provedor de tiles com plano próprio.
- **Firebase (push):** crie o projeto e registre os apps Android (`br.com.radarfamiliar`, `.dev`) e iOS. Coloque os `google-services.json` em `android/app/src/<flavor>/`. No iOS, o `GoogleService-Info.plist` e a chave APNs ficam para quando o push no iOS for implementado. O app funciona sem Firebase.
