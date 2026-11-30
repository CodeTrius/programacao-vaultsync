# VaultSync

MVP de um gerenciador de credenciais para Android e Windows construído com
Flutter, com cofre local criptografado e sincronização zero-knowledge via
Supabase.

## Implementado

- criação e desbloqueio por senha-mestra;
- cofre local cifrado integralmente com AES-256-GCM;
- derivação da chave com Argon2id (64 MiB, 3 iterações);
- cadastro, edição, exclusão, busca e favoritos;
- gerador de senhas com fonte aleatória segura;
- cópia de senha com limpeza do clipboard após 30 segundos;
- bloqueio quando o aplicativo vai para segundo plano;
- gravação atômica com arquivo temporário e recuperação durante falhas;
- login Supabase persistido no armazenamento protegido do sistema;
- sincronização automática ao desbloquear e após alterações, sem repetir a senha;
- desbloqueio rápido opcional por biometria/PIN no Android e Windows Hello;
- exportação de backup criptografado e restauração por adição com prévia;
- preenchimento automático nativo, com seleção e confirmação, no Android 12+;
- extensões para Chrome, Edge e Firefox no Windows, com desbloqueio e confirmação por site;
- verificação remota periódica e nova tentativa automática quando a conexão volta;
- upload e download somente do envelope já cifrado;
- revisão atômica no servidor, RLS e uma linha de cofre por usuário;
- mesclagem por credencial entre dispositivos e tombstones de exclusão;
- uma única interface responsiva para Android e Windows.

A senha-mestra não é armazenada. Quando o desbloqueio rápido é ativado, somente
a chave AES do cofre é guardada no armazenamento protegido daquele dispositivo;
ela exige a autenticação local e pode ser desativada pelo usuário. O arquivo `vault.vlt` contém somente os
parâmetros públicos do KDF, nonce, texto cifrado e tag de autenticação.

## Ativar a sincronização

1. Crie um projeto no Supabase.
2. No SQL Editor, execute
   `supabase/migrations/202608280001_create_vault_sync.sql`.
3. Em **Authentication > URL Configuration**, adicione em
   **Additional Redirect URLs**: `com.vaultsync.app://login-callback`.
4. Copie `supabase.example.json` para `supabase.local.json`.
5. Preencha a URL e a **publishable key** mostradas no painel Connect.
6. Inicie o aplicativo passando esse arquivo:

```powershell
& 'C:\Users\Kirlian\flutter\bin\flutter.bat' run -d windows `
  --dart-define-from-file=supabase.local.json
```

Para gerar a versão de distribuição, use o script em vez de chamar
`flutter build` à mão:

```powershell
.\scripts\Build-Windows.ps1
```

A URL e a chave entram por `String.fromEnvironment`, ou seja, em tempo de
compilação. Um `flutter build` sem `--dart-define-from-file` produz um
executável que abre normalmente **e com a sincronização desligada**, sem erro
visível. O script sempre passa o arquivo, confere que os valores chegaram ao
binário e publica em `dist/` preservando `native-messaging\`.

Use a mesma conta e a mesma senha-mestra nos dois dispositivos. A senha da conta
Supabase deve ser diferente da senha-mestra. O app mantém a senha-mestra somente
em um buffer volátil durante a sessão desbloqueada, zera esse buffer ao bloquear
e nunca envia a senha ao backend.

Com a conta conectada, a sincronização ocorre ao desbloquear o cofre, cerca de um
segundo após salvar/favoritar/excluir e a cada 30 segundos enquanto o aplicativo
permanece aberto. Sem internet, a alteração continua cifrada no dispositivo e é
reenviada automaticamente quando a conexão volta ou no próximo desbloqueio. O
botão de sincronização continua disponível para forçar uma verificação imediata.

O arquivo `supabase.local.json` é ignorado pelo Git. O aplicativo persiste
os tokens da sessão Supabase no armazenamento protegido do sistema. Se o acesso
rápido estiver ativado, armazena também a chave do cofre em um namespace separado;
as senhas da conta e do cofre não são gravadas. A opção **Sair da conta** remove
a sessão de sincronização; desative o acesso rápido separadamente para remover
a chave local.
No Windows, abra o aplicativo ao menos uma vez antes de confirmar o e-mail para
que o protocolo de retorno seja registrado para o usuário atual.

## Executar

### Extensões Windows (0.6.3)

Foram adicionados os pacotes de teste para Chrome, Edge e Firefox. A extensão
abre uma janela isolada do VaultSync, exige desbloqueio e confirmação do endereço
HTTPS e preenche somente o login escolhido. A conexão usa Native Messaging,
sem servidor local ou cofre salvo no navegador. Não envia o formulário.

Consulte [instalação, teste e limites das extensões](browser-extension/README.md).
No Firefox, o carregamento temporário funciona para desenvolvimento; instalação
permanente ainda depende de assinatura pela Mozilla. Não foi solicitada publicação
ou assinatura automática. Não há mudança de SQL ou formato de cofre nesta versão.

### Preenchimento automático no Android (0.5.0)

1. No cofre aberto, toque em **Preenchimento automático > Ativar no Android**.
2. Selecione **VaultSync** e confirme a escolha na tela do sistema. Isso muda o
   provedor de preenchimento do aparelho (por exemplo, substitui Samsung Pass).
3. Abra um login compatível, toque no campo e escolha **Desbloquear VaultSync**.
4. Desbloqueie com a senha-mestra ou a autenticação local já configurada.
5. Escolha a credencial, confira o aplicativo/pacote de destino, marque a
   autorização e toque em **Confirmar e preencher**. O formulário não é enviado.

A autenticação usa outra instância Flutter com acesso somente leitura ao cofre
local: não inicializa Supabase, não sincroniza, não cria nem altera credenciais.
Sincronize no aplicativo principal antes, se precisar de alterações recentes.
Ela começa bloqueada mesmo se a tela principal já estava desbloqueada. A senha
não é copiada para a área de transferência nem exibida na seleção.

O serviço só retém identificadores dos campos e metadados de destino, nunca uma
lista de senhas abertas. Solicitações expiram em dois minutos; uma autenticação
por solicitação pode estar ativa de cada vez. A autorização devolve um dataset
efêmero do Android 12+, sem substituir a sugestão bloqueada por senhas em cache.
Uma nova tentativa exige novo desbloqueio e consentimento. Cancelar ou colocar a
tela em segundo plano cancela a operação. Após expirar, saia e reabra o formulário.
A tela de autorização bloqueia capturas de tela e sobreposições do sistema.

**Limites desta primeira versão:** domínios informados por aplicativos/WebViews
não são verificados por Digital Asset Links nem por certificados de navegadores.
O domínio aparece explicitamente como **não verificado**. Confira também o nome
do pacote do aplicativo que receberá a senha; não autorize destinos desconhecidos.
Não há seleção automática por URL, submissão automática, captura de senhas novas,
serviço de acessibilidade, sugestões inline no teclado nem extensão Windows.
O menu do campo depende da compatibilidade do app/navegador. Formulários ambíguos,
campos de cartão/OTP e campos identificados como nova senha não recebem senhas.
O preenchimento está desativado abaixo do Android 12; o restante do app permanece
disponível nas versões Android já suportadas. A limitação criptográfica do acesso
rápido, descrita abaixo, também se aplica a esta tela.

Validação automatizada: `flutter test` e `flutter analyze`; testes da política
Android em `android/app/src/test` com `gradlew :app:testDebugUnitTest`.
Todos os testes usam dados fictícios. O teste final em outros apps precisa ser
feito no aparelho, após selecionar o VaultSync como provedor. Para verificar
cancelamento, escolha a sugestão e volte sem autorizar: nenhum campo deve mudar.

Referências: [serviços Autofill do Android](https://developer.android.com/identity/autofill/autofill-services),
[origem web e consentimento](https://developer.android.com/reference/android/service/autofill/AutofillService),
[dataset efêmero](https://developer.android.com/reference/android/view/autofill/AutofillManager#EXTRA_AUTHENTICATION_RESULT_EPHEMERAL_DATASET).

### Correções de segurança (0.4.1)

- Bloquear o cofre limpa os campos do editor e fecha sua rota, mesmo com a senha
  revelada. Nenhuma credencial continua acessível por esse diálogo após bloquear.
- A limpeza da senha copiada pertence à sessão, não à tela. Bloquear manualmente
  solicita a limpeza imediata. Ir para outro aplicativo bloqueia o cofre, mas
  mantém o prazo de 30 segundos para permitir colar. Se o Android suspender o app
  ou negar leitura em segundo plano, a limpeza pendente é repetida ao retornar.
  Conteúdo diferente copiado por outro aplicativo não é apagado. Isso não remove
  cópias já guardadas no histórico do Windows, em teclados ou em outros apps.
- Antes da primeira sincronização nesta versão (inclusive após atualizar), abra
  **Conta e opções**, confira o e-mail e escolha **Vincular este cofre à conta
  acima**. Faça isso em cada dispositivo. O vínculo fica no armazenamento
  protegido e sobrevive a logout/reinício. Outra conta não pode sincronizar esse
  cofre; entre novamente na conta original. Não há transferência automática nem
  botão para sobrescrever o vínculo. A atualização não apaga o cofre existente.
- Requisições usam a identidade e o token capturados no começo da operação;
  respostas de uma sessão encerrada não são adotadas.
- Depois de uma mesclagem salva, disco e memória avançam juntos mesmo quando o
  envio falha. A fila de nova tentativa preserva os dados já recebidos.

Não há mudança de SQL, formato de arquivo, senha-mestra ou criptografia do backup.
Os testes usam apenas dados fictícios e um servidor HTTP de teste em loopback.
O desbloqueio rápido ainda tem a limitação criptográfica documentada abaixo;
esta versão não é uma auditoria independente nem uma versão de produção.

### Backup e restauração (0.4.0)

No cofre aberto, use **Backup e restauração**. Para exportar, escolha **Exportar
backup criptografado** e um destino no seletor do sistema. O arquivo `.vaultsync`
contém somente o envelope cifrado do cofre naquele momento: não leva senha-mestra,
chave aberta, tokens Supabase nem configuração de biometria. Guarde uma cópia
independente dos dispositivos sincronizados e preserve a senha-mestra usada
quando o backup foi criado. O arquivo não recupera uma senha esquecida.

Para restaurar, selecione o arquivo, informe a senha-mestra do backup e confira
a prévia. Nada é gravado até **Confirmar restauração**. Credenciais atuais não
são apagadas ou substituídas: itens idênticos (conteúdo e favorito) são ignorados;
versões diferentes são adicionadas como entradas separadas, com novos IDs para
que exclusões antigas não apaguem a restauração. Tombstones do backup não são
importados. As entradas adicionadas seguem a sincronização automática normal.

Em um aparelho novo, **Já tenho um backup — restaurar** permite criar o cofre
diretamente; ele usará a senha-mestra do backup. Em um cofre existente, a senha
atual permanece inalterada, mesmo que o backup tenha outra senha. Para validar
sem importar, confira a prévia e escolha **Cancelar prévia — não importar**.

O limite é 16 MB por arquivo e 10.000 credenciais no cofre restaurado. Arquivos
danificados, versões incompatíveis e senhas erradas são rejeitados. No Android,
o seletor de arquivos pode levar o app ao segundo plano: o bloqueio é preservado,
mas o arquivo cifrado selecionado permanece na tela. Desbloqueie e continue.
Prévias e campos de senha são descartados ao bloquear. Uma mudança no cofre
durante a prévia exige nova validação antes da confirmação.

### Testar o desbloqueio rápido (0.3.1)

1. Abra o cofre usando a senha-mestra e toque no ícone de impressão digital.
2. Ative o recurso e confirme a autenticação do dispositivo.
3. Bloqueie e abra usando o novo botão; confira a sincronização.
4. Feche e reabra o app; a opção deve continuar disponível.
5. Cancele a confirmação: o cofre deve continuar bloqueado. Use a senha-mestra
   para verificar que a alternativa continua funcionando.

A ativação vale somente para aquele dispositivo. A cada abertura o app exige
autenticação do sistema (biometria/PIN no Android, Windows Hello no Windows)
antes de acessar a chave no armazenamento protegido do sistema. A confirmação
é aplicada pelo app: a chave armazenada não é vinculada criptograficamente a
cada confirmação biométrica/Hello. Isso não protege contra malware executando
no contexto do app ou da mesma conta Windows.

Se o aplicativo ficar oculto/minimizado durante a confirmação, a tentativa é
cancelada por segurança. Ao retornar, tente novamente. Perder foco brevemente
para a caixa de autenticação não desativa o bloqueio automático.

### Ambiente de desenvolvimento

O Flutter deste computador está em `C:\Users\Kirlian\flutter`:

```powershell
& 'C:\Users\Kirlian\flutter\bin\flutter.bat' pub get
& 'C:\Users\Kirlian\flutter\bin\flutter.bat' run -d windows
```

Para validar o código:

```powershell
& 'C:\Users\Kirlian\flutter\bin\flutter.bat' analyze
& 'C:\Users\Kirlian\flutter\bin\flutter.bat' test
```

## Próximas etapas

1. notificação instantânea opcional por Supabase Realtime, substituindo a
   verificação periódica;
2. autenticação multifator para a conta de sincronização;
3. ampliar compatibilidade do autofill Android e verificar a origem dos sites;
4. ampliar os formulários suportados e assinar/distribuir as extensões de navegador;
5. auditoria de segurança, assinatura dos binários e atualização segura.

## Aviso de segurança

Este é um protótipo funcional e ainda não passou por auditoria independente. Não
deve armazenar credenciais reais de alto valor antes de revisão do modelo de
ameaças, testes de invasão, assinatura dos binários e implementação segura do
fluxo de atualização.
