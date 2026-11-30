# VaultSync para Chrome, Edge e Firefox — 0.6.3

Extensão de preenchimento **manual e confirmado**, para usar o cofre do VaultSync
no Windows. Não é uma extensão de sincronização e não guarda o cofre no navegador.
Os pacotes Chrome/Edge compartilham código e ID; o Firefox tem seu próprio manifesto.

## Instalação neste computador

A ponte nativa é registrada pelo script `scripts/Install-BrowserIntegration.ps1`,
apontando para a pasta que contém o executável Windows **0.6.0+6011** e suas DLLs.
Ela registra apenas `com.vaultsync.browser` no HKCU de Chrome, Edge e Firefox,
com a lista exata das extensões autorizadas. Não usa administrador nem abre porta
de rede. Não altera o provedor Android, o cofre, a senha-mestra ou o vínculo Supabase.

Depois de registrar a ponte, carregue a extensão em cada navegador:

### Chrome

1. Abra `chrome://extensions`.
2. Ative **Modo do desenvolvedor**.
3. Escolha **Carregar sem compactação** e selecione a pasta
   `dist/browser-extension/chromium` do projeto VaultSync.
4. Fixe o VaultSync na barra de extensões, se desejar.

### Edge

1. Abra `edge://extensions`.
2. Ative **Modo do desenvolvedor**.
3. Escolha **Carregar sem compactação** e selecione a mesma pasta
   `dist/browser-extension/chromium`.

O ID esperado em ambos é `hpbedlmfjlacnebchlbdfkeldmnoiamd`. Não remova a chave
pública do manifesto: ela mantém esse ID estável durante o desenvolvimento.

### Firefox

1. Abra `about:debugging#/runtime/this-firefox`.
2. Escolha **Carregar extensão temporária…** / **Load Temporary Add-on…**.
3. Selecione `dist/browser-extension/firefox/manifest.json`.

Requer Firefox 142+ e Windows. O ID é `vaultsync-browser@local`.
O Firefox informará o tratamento de dados de autenticação e de navegação: o site
vai somente ao aplicativo local, e a credencial escolhida vai à página confirmada.
Não há telemetria, servidor da extensão, histórico de navegação ou envio ao Supabase.

**Essa instalação Firefox é temporária e precisa ser refeita após fechar o
navegador.** O arquivo `VaultSync-Firefox-0.6.3-unsigned.zip` é um pacote de teste,
não um complemento permanentemente instalável. Instalação permanente requer
assinatura pela Mozilla, inclusive para distribuição privada/unlisted. Nenhum
pacote é enviado à Mozilla automaticamente. Não desative a exigência de assinatura.

## Usar

1. Abra um login HTTPS compatível. Se houver vários formulários, toque no campo
   desejado antes de abrir a extensão.
2. Clique no VaultSync e em **Preencher nesta página**.
3. Uma janela separada do aplicativo abre **sempre bloqueada**, mesmo que o
   programa principal esteja aberto. Use Windows Hello já configurado ou a senha-mestra.
4. Confira o endereço HTTPS, selecione a conta, marque a autorização e confirme.
5. Confira os campos no navegador. A extensão **não clica em Entrar nem envia o formulário**.

Também é possível iniciar diretamente de duas formas:

- clique com o botão direito dentro do campo e escolha **Preencher com VaultSync**;
- pressione **Alt+Shift+V** na aba do login.

As duas formas abrem diretamente a janela de confirmação do VaultSync. Se houver
mais de um formulário, prefira o menu de contexto dentro do campo desejado.
No Firefox privativo, a aba fornecida pelo próprio clique/atalho é usada diretamente.
Se o fluxo não puder iniciar, o motivo também aparece por oito segundos no topo
da página, além do ícone e do popup da extensão.

Na Twitch, abra primeiro **Entrar** para exibir o formulário e toque no campo de
usuário antes de abrir a extensão. A página da Twitch é HTTPS; liberar HTTP não
é necessário para esse site.

A lista mostra a URL salva para ajudar na escolha. Não existe escolha automática
por domínio; escolher uma conta manualmente exige conferir sua relação com o site.
O aplicativo principal continua sendo responsável por editar e sincronizar. Caso
falte uma credencial, sincronize e faça uma nova solicitação.

## Proteções e limites

- Permissões: `activeTab`, `scripting`, `nativeMessaging` e `contextMenus`. Sem `<all_urls>`,
  leitura permanente de páginas, scripts remotos, cookies, clipboard ou storage.
- Apenas o popup da própria extensão pode iniciar o processo. Páginas não podem
  solicitar diretamente senhas ao host. A comunicação usa os pipes do navegador,
  não HTTP, WebSocket, arquivos temporários de senhas ou parâmetros de linha de comando.
- A janela isolada abre o mesmo cofre em **somente leitura**, não inicializa
  Supabase nem reaproveita a sessão desbloqueada do aplicativo principal.
- Solicitação ligada a ID aleatório, aba, janela, URL completa, origem HTTPS e
  referências dos campos. Prazo de dois minutos e uso único. Navegação, troca de
  aba na mesma janela, fechamento ou cancelamento invalidam a solicitação.
- O formulário é revalidado antes de cada campo. Destino externo, campos
  substituídos/ocultos, nova senha, OTP e cartões não recebem senhas. Não há
  preenchimento em iframes, shadow DOM, páginas HTTP ou telas internas do navegador.
- Os campos confirmados passam transitoriamente pela memória da extensão e pelo
  DOM do site. Scripts daquele site podem lê-los, como em uma digitação normal.
  Esta versão não protege contra um site comprometido, malware na conta Windows,
  depuradores privilegiados ou outra extensão com acesso à mesma página.
- A proteção contra captura da janela é de melhor esforço. O Windows Hello
  mantém a limitação criptográfica já documentada no README principal.

Uma falha aparece no popup ao reabrir a extensão e no texto do botão da barra.
“Conexão encerrada” pode indicar host não instalado, janela fechada ou timeout.
Não mude permissões do navegador para tentar contornar uma recusa de segurança.

## Compilar e testar

Na pasta `browser-extension`, usando Node 24.19+:

```powershell
npm ci --ignore-scripts
npm test
npm run build
node test-native-host.mjs
npm exec --yes --ignore-scripts --package=web-ext@10.6.0 -- web-ext lint --source-dir=../dist/browser-extension/firefox
```

O teste nativo espera o executável Windows release já compilado. Ele usa somente
mensagens inválidas e não abre o conteúdo do cofre. Os testes DOM e de navegador
usam APIs simuladas e dados fictícios, sem rede. Eles não substituem o teste de
ponta a ponta após carregar a extensão em cada navegador real.

No projeto principal: `flutter test`, `flutter analyze` e `flutter build windows
--release --no-pub --dart-define-from-file=supabase.local.json`.

Referências: [Chrome Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging),
[Edge Native Messaging](https://learn.microsoft.com/en-us/microsoft-edge/extensions/developer-guide/native-messaging),
[Firefox Native Messaging](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Native_messaging),
[assinatura Firefox](https://extensionworkshop.com/documentation/publish/signing-and-distribution-overview/),
[consentimento de dados Firefox](https://extensionworkshop.com/documentation/develop/firefox-builtin-data-consent/).
