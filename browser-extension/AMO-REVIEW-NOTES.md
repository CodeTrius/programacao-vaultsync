# VaultSync 0.8.0 — notas para revisão da Mozilla

## Finalidade e distribuição

Extensão não listada (self-distributed) para preenchimento manual e confirmado de
credenciais mantidas pelo aplicativo VaultSync no Windows. Não há anúncio,
telemetria, conteúdo remoto nem intenção de publicação pública nesta versão.

## Como funciona

1. O usuário inicia pelo popup, pelo menu de contexto dentro de um campo ou pelo
   atalho `Alt+Shift+V`.
2. A extensão examina somente o documento principal da aba HTTPS ativa e identifica
   um formulário de login compatível.
3. A origem HTTPS e os tipos de campo são enviados ao host nativo local
   `com.vaultsync.browser` usando a API Native Messaging do Firefox.
4. Com o aplicativo aberto e o cofre destravado, o VaultSync responde diretamente,
   **sem abrir janela**, desde que exatamente uma credencial cadastrada tenha o
   host exatamente igual ao da página. É o cadastro correto do endereço que
   habilita o preenchimento.
5. Havendo mais de uma conta cadastrada para o host, uma janela separada do
   VaultSync lista as candidatas — título e usuário, nunca a senha — obtidas do
   aplicativo destravado. O usuário toca em uma e só então a credencial escolhida
   sai do cofre.
6. Com o aplicativo fechado ou trancado, ou sem credencial para o host, essa mesma
   janela apenas informa o motivo e oferece abrir o VaultSync. **A senha-mestra não
   é digitada nela em nenhuma hipótese**: ela roda em outro processo, que termina ao
   responder, e desbloquear ali deixaria o aplicativo principal trancado.
7. Somente os campos solicitados retornam à extensão e são preenchidos na mesma aba,
   URL, origem e referências DOM. O formulário nunca é enviado automaticamente.

A extensão não distingue os dois casos: envia a mesma solicitação e recebe a mesma
resposta. A decisão é inteiramente do aplicativo Windows.

A extensão não funciona sem o aplicativo e o manifesto Native Messaging instalados
separadamente no Windows. Revisores sem esse componente verão apenas uma mensagem
de conexão encerrada; isso é esperado e não causa acesso de rede alternativo.

## Salvar um login (novo em 0.7.0)

1. Depois de digitar o login na página, o usuário abre o popup e escolhe
   **Salvar este login no VaultSync**.
2. A extensão injeta o mesmo detector usado para preencher, na mesma aba HTTPS
   ativa, e lê os valores atualmente digitados nos campos de usuário e senha do
   formulário principal.
3. Esses valores vão pelo Native Messaging ao aplicativo local, que **não grava
   nada de imediato**: ele exibe origem e conta na janela principal e aguarda a
   confirmação do usuário. Substituir a senha de uma conta já guardada é
   sinalizado como tal, porque a anterior se perde.
4. Sem o aplicativo aberto e destravado o pedido é recusado e nada é gravado.

Não há permissão nova. A leitura acontece somente no instante do clique, sob a
mesma `activeTab` já usada para preencher — **não existe script persistente
observando páginas**, e a extensão continua sem `<all_urls>`. A captura é
consumida de uma vez e recusa se a página, a URL ou o formulário mudarem.

A extensão não guarda o que capturou: os valores existem apenas na mensagem
enviada ao aplicativo local.

## Salvamento automático (novo em 0.8.0, opcional e desligado)

`optional_host_permissions: ["https://*/*"]` **não concede nada na instalação**. A
extensão é instalada sem `host_permissions` e não roda em página alguma por conta
própria. O recurso só existe se o usuário optar:

1. No popup, o usuário marca **Salvar automaticamente em todos os sites**.
2. O próprio Firefox exibe o pedido de permissão para todos os sites HTTPS — a
   chamada `permissions.request` parte do gesto do usuário e não pode ser feita
   fora dele.
3. Concedida, `scripting.registerContentScripts` registra `content.js` +
   `autosave.js` para as origens concedidas, lidas de `permissions.getAll()`. Não
   há storage: o conjunto de permissões é a própria configuração, e desmarcar no
   popup ou revogar em `about:addons` desregistra os scripts imediatamente,
   pelos listeners de `permissions.onRemoved`.

Justificativa do escopo amplo: o recurso serve para reconhecer um cadastro em um
site **onde o usuário ainda não tem credencial** — exatamente o caso em que uma
permissão por site não ajudaria, porque ele teria de prevê-lo antes de visitar o
site. Quem não quiser esse alcance simplesmente não liga o interruptor e usa o
botão **Salvar este login**, que não pede permissão alguma.

`autosave.js` observa somente o evento `submit` confiável do documento principal,
reusa o detector de `content.js` — a mesma heurística do preenchimento, não outra —
e envia usuário e senha ao aplicativo local. O aplicativo continua exigindo
confirmação antes de gravar; nada é salvo sozinho.

A mensagem do content script é aceita apenas quando vem do documento principal
(`frameId === 0`) de uma aba HTTPS cuja origem confere com a anunciada e cuja
permissão ainda está concedida. Todo o restante da API segue recusando content
scripts, como antes.

## Permissões

- `activeTab`: acesso temporário somente após uma ação do usuário.
- `scripting`: injeta o detector/preenchedor local na aba confirmada.
- `nativeMessaging`: conversa com o aplicativo VaultSync instalado localmente.
- `contextMenus`: oferece “Preencher com VaultSync” apenas em campos editáveis HTTPS.

Não há `<all_urls>` obrigatório, cookies, clipboard, downloads, histórico, storage
ou scripts remotos. O único acesso a páginas é o opcional descrito acima, desligado
por padrão e concedido pelo usuário através do próprio navegador. Iframes, HTTP, shadow DOM, OTP, cartões e campos de nova senha são recusados.

## Dados e retenção

O código processa a origem da página e, quando o aplicativo nativo atende, o
usuário e/ou senha correspondentes. Esses valores ficam apenas em memória durante uma
solicitação de até dois minutos. A extensão não grava credenciais, histórico ou
telemetria e não envia dados a servidores. Consulte `PRIVACY.md`.

Nada sobre quais sites foram preenchidos é gravado em disco, nem pela extensão nem
pelo aplicativo.

## Sessão destravada

A partir da versão 0.7.0 do aplicativo Windows, o cofre destravado atende
preenchimentos sem abrir janela. As restrições:

- exige o aplicativo aberto e destravado;
- o cofre tranca sozinho após inatividade, 15 minutos por padrão, e o usuário pode
  reduzir o prazo ou desligar o recurso;
- entrega sem janela apenas quando exatamente uma credencial cadastrada corresponde
  ao host exato da origem; com mais de uma, a escolha é do usuário, e a credencial
  escolhida ainda precisa casar a origem — o identificador sozinho não basta;
- o pedido trafega por um named pipe local restrito por ACL ao SID do usuário, e o
  aplicativo verifica que o processo que pediu é o próprio executável do VaultSync
  lançado por um navegador conhecido.

Risco residual, declarado: um atacante que já execute código na conta do usuário e
consiga lançar esse executável a partir de um processo de navegador obtém as
credenciais cujo endereço cadastrado ele souber, enquanto a sessão estiver
destravada. A verificação eleva a barreira, não a fecha. É o compromisso inerente a
destravar uma vez e preencher várias sem confirmação por preenchimento.

## Código-fonte e reprodução

Não existe minificação, ofuscação, transpilação ou código gerado difícil de ler. O
build apenas copia `src/` e gera os dois manifestos em `dist/browser-extension/`.

Com Node.js 24.19 ou superior:

```powershell
npm ci --ignore-scripts
npm test
npm run build
npm exec --yes --ignore-scripts --package=web-ext@10.6.0 -- web-ext lint --source-dir=../dist/browser-extension/firefox
```

O arquivo enviado à AMO corresponde ao conteúdo de
`dist/browser-extension/firefox` após esses comandos.
