#ifndef RUNNER_VAULT_SESSION_PROTOCOL_H_
#define RUNNER_VAULT_SESSION_PROTOCOL_H_

#include <windows.h>

#include <string>

// Transporte entre o processo curto lançado pelo navegador e o VaultSync já
// aberto e destravado.
//
// O C++ nunca interpreta o conteúdo: encaminha o payload que veio do navegador
// e devolve a resposta que o Dart montou. Um byte de operação na ida e um de
// status na volta são tudo o que este lado precisa entender, então não há
// analisador de JSON em nenhuma das duas pontas nativas.
namespace vault_session {

// Ida, primeiro byte da mensagem.
constexpr unsigned char kOpResolve = 0x01;  // + payload bruto do navegador
constexpr unsigned char kOpList = 0x02;     // + payload; devolve candidatas
constexpr unsigned char kOpPick = 0x03;     // + envelope com payload e entryId

// Volta, primeiro byte da mensagem.
constexpr unsigned char kStatusDenied = 0x00;   // sem payload; use a janela
constexpr unsigned char kStatusGranted = 0x01;  // + JSON pronto para o stdout

constexpr DWORD kMaxMessage = 32 * 1024;

// SID do usuário corrente em forma textual, vazio em caso de falha. Serve para
// nomear o pipe e para montar a DACL que só permite esta conta.
std::wstring CurrentUserSid();

// O pipe é nomeado por SID para que contas diferentes na mesma máquina nunca
// compartilhem uma sessão destravada.
std::wstring PipeName();

// Caminho da imagem de um processo, vazio em caso de falha.
std::wstring ProcessImagePath(DWORD process_id);

// PID do pai, ou 0 se não for possível determinar.
DWORD ParentProcessId(DWORD process_id);

// Diagnóstico opcional. Só grava quando a variável de ambiente
// VAULTSYNC_SESSION_LOG aponta para um arquivo, e nunca registra credencial,
// origem ou payload — apenas em que ponto o caminho rápido parou.
void Trace(const char* stage);

}  // namespace vault_session

#endif  // RUNNER_VAULT_SESSION_PROTOCOL_H_
