# Política de privacidade — VaultSync para Firefox

Última atualização: 7 de setembro de 2026. Aplicável à extensão 0.8.0 em conjunto
com o aplicativo VaultSync para Windows 0.7.0 ou superior.

## Dados processados

Somente após uma ação explícita do usuário, a extensão processa temporariamente:

- a URL e a origem HTTPS da aba ativa, para impedir que uma navegação redirecione a
  credencial para outra página;
- a estrutura dos campos visíveis do formulário principal;
- o nome de usuário e/ou a senha escolhidos e confirmados no aplicativo VaultSync;
- ao usar **Salvar este login**, o usuário e a senha que você acabou de digitar no
  formulário, lidos apenas no instante em que você clica.

## Uso e compartilhamento

A origem do site e os tipos de campo solicitados são enviados pelo canal Native
Messaging ao aplicativo VaultSync instalado no mesmo computador. Após desbloqueio,
seleção e confirmação, os campos escolhidos retornam pelo mesmo canal e são inseridos
somente na página confirmada. O formulário não é enviado automaticamente.

A extensão não envia dados à Mozilla, aos desenvolvedores, a serviços de análise,
anunciantes ou outros servidores. A janela de preenchimento usa o cofre local em
modo somente leitura e não inicia sincronização com o Supabase. A sincronização
criptografada, quando configurada pelo usuário, pertence ao aplicativo principal e
não à extensão.

## Armazenamento e retenção

A extensão não possui armazenamento de credenciais, histórico ou telemetria. Os
dados de uma solicitação permanecem apenas em memória, por no máximo dois minutos,
e são descartados após conclusão, cancelamento, navegação ou fechamento da aba. Isso
vale também para o salvamento: o que é lido do formulário segue direto ao
aplicativo local e não fica na extensão.

O salvamento automático vem **desligado**. Se você ligá-lo, o Firefox pede sua
permissão de acesso a todos os sites HTTPS, e só então a extensão passa a observar o
envio de formulários de login. Nesse modo ela roda em cada página HTTPS que você
abre, e é por isso que a escolha é sua e explícita.

Mesmo ligada, ela lê apenas os campos de usuário e senha do formulário enviado, e
somente no instante do envio: não coleta conteúdo de página, navegação ou histórico,
e nada disso é gravado na extensão. Desmarque no popup ou revogue em `about:addons`
a qualquer momento; sem a permissão, a extensão não roda em página alguma por conta
própria.

Salvar nunca grava sozinho. O aplicativo mostra a origem e a conta e espera sua
confirmação; se a senha de uma conta já guardada for substituída, isso é dito
antes, porque a anterior não pode ser recuperada.

O aplicativo VaultSync não guarda registro de quais sites você preencheu, nem em
memória depois de atendido o pedido, nem em disco.

## Controle do usuário

Cada preenchimento exige uma ação sua no Firefox. Com o cofre destravado, o
VaultSync responde diretamente quando exatamente uma credencial cadastrada
corresponde ao endereço exato da página. Havendo mais de uma conta para o mesmo
site, uma janela lista as opções — título e usuário, nunca a senha — e a credencial
só sai do cofre depois da sua escolha. A senha-mestra é digitada somente na janela
principal do aplicativo. Nenhum preenchimento acontece sem que você o inicie no
navegador.

O cofre tranca sozinho após um período de inatividade, 15 minutos por padrão, e
também ao minimizar a janela do aplicativo. Você pode reduzir esse prazo, aumentá-lo
ou desligar o bloqueio automático nas configurações; com ele desligado, minimizar
também deixa de trancar, e a senha-mestra vale até você trancar ou fechar o
aplicativo. Trancar imediatamente está sempre disponível. Com o cofre trancado, todo
preenchimento volta a exigir que você o desbloqueie.

Você pode cancelar sem transmitir credenciais à página e pode remover ou desativar a
extensão nas configurações do Firefox a qualquer momento.

## Limites

Depois que uma credencial é inserida, scripts do próprio site podem lê-la como
leriam um valor digitado. A extensão recusa páginas HTTP, páginas internas, iframes,
campos de nova senha, códigos de uso único e cartões.
