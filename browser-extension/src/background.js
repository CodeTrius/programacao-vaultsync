/* Native messages and credentials remain in memory for a single requested fill.
   No storage, telemetry, page message listener or all-sites permission. */
const api = globalThis.browser ?? globalThis.chrome;
let pending = null;
const statuses = new Map();
const HOST = 'com.vaultsync.browser';
const AUTOSAVE_SCRIPT = 'vaultsync-autosave';

// O conjunto de origens autorizadas é a própria configuração: nada é guardado
// em storage, e revogar a permissão em about:addons desliga o recurso.
async function grantedOrigins() {
  try {
    const granted = await api.permissions?.getAll();
    return (granted?.origins ?? []).filter(origin => origin.startsWith('https://'));
  } catch (_) { return []; }
}

async function syncAutosave() {
  const origins = await grantedOrigins();
  try {
    const existing = await api.scripting.getRegisteredContentScripts?.({ ids: [AUTOSAVE_SCRIPT] });
    if (existing?.length > 0) await api.scripting.unregisterContentScripts({ ids: [AUTOSAVE_SCRIPT] });
  } catch (_) { /* Nada registrado ainda. */ }
  if (origins.length === 0) return;
  try {
    await api.scripting.registerContentScripts?.([{
      id: AUTOSAVE_SCRIPT,
      matches: origins,
      // content.js primeiro: autosave.js depende do detector que ele define.
      js: ['content.js', 'autosave.js'],
      runAt: 'document_idle',
      allFrames: false,
      persistAcrossSessions: true,
    }]);
  } catch (_) { /* Sem permissão, o recurso simplesmente não liga. */ }
}

// Opcional em toda parte: um navegador sem essas APIs simplesmente não oferece
// o salvamento automático, e o fluxo manual segue igual.
api.permissions?.onAdded?.addListener(() => { void syncAutosave(); });
api.permissions?.onRemoved?.addListener(() => { void syncAutosave(); });
api.runtime.onStartup?.addListener(() => { void syncAutosave(); });

async function status(tabId, message, badge = '') {
  statuses.set(tabId, message);
  while (statuses.size > 20) statuses.delete(statuses.keys().next().value);
  try {
    await api.action.setBadgeText({ tabId, text: badge });
    await api.action.setBadgeBackgroundColor({ tabId, color: '#176c55' });
    await api.action.setTitle({ tabId, title: `VaultSync — ${message}` });
  } catch (_) { /* A closed tab has no badge. */ }
}

function end(session, message, badge = '!') {
  if (pending !== session) return;
  pending = null;
  clearTimeout(session.timer);
  session.port?.disconnect();
  session.port = null;
  status(session.tabId, message, badge);
  if (session.showPageStatus) void pageNotice(session.tabId, message);
}

async function isCurrent(session) {
  if (pending !== session || Date.now() - session.started >= 120000) return false;
  const tab = await api.tabs.get(session.tabId);
  return tab.active && !tab.discarded && tab.windowId === session.windowId &&
    tab.url === session.url && new URL(tab.url).origin === session.origin;
}

async function receiveSave(session, message) {
  if (pending !== session) return;
  if (session.received) { end(session, 'Resposta duplicada.'); return; }
  session.received = true;
  if (message?.version !== 1 || message?.type !== 'save_result' ||
      message.requestId !== session.id || message.origin !== session.origin) {
    end(session, 'Resposta do aplicativo inválida.');
    return;
  }
  end(session, message.pending === true
    ? 'Confirme o salvamento na janela do VaultSync.'
    : 'Esta credencial já está guardada.', 'OK');
}

async function receive(session, message) {
  if (pending !== session) return;
  if (session.received) { end(session, 'Resposta duplicada. Nada foi preenchido.'); return; }
  session.received = true;
  try {
    if (message?.type === 'cancelled') { end(session, 'Preenchimento cancelado.', ''); return; }
    if (message?.version !== 1 || message?.type !== 'fill_result' ||
        message.requestId !== session.id || message.origin !== session.origin) {
      throw new Error('Resposta do aplicativo inválida.');
    }
    const valid = value => typeof value === 'string' && value.length > 0 && value.length <= 16384;
    if ((session.username && !valid(message.username)) || (session.password && !valid(message.password)) ||
        (!session.username && 'username' in message) || (!session.password && 'password' in message)) {
      throw new Error('Campos da resposta inválidos.');
    }
    if (!await isCurrent(session)) throw new Error('A página mudou. Solicite novamente.');
    // Return to the same browser window after the native confirmation.
    await api.windows.update(session.windowId, { focused: true });
    if (!await isCurrent(session)) throw new Error('A página mudou. Solicite novamente.');
    const results = await api.scripting.executeScript({
      target: { tabId: session.tabId, frameIds: [0] },
      func: (nonce, origin, values) => globalThis.__vaultsyncFillV1?.fill(nonce, origin, values) ?? { ok: false },
      args: [session.nonce, session.origin, {
        ...(session.username ? { username: message.username } : {}),
        ...(session.password ? { password: message.password } : {}),
      }],
    });
    if (pending !== session) return;
    if (results.length !== 1 || results[0].frameId !== 0 || results[0].result?.ok !== true) {
      throw new Error('O formulário mudou ou não é compatível. Nada mais será preenchido.');
    }
    end(session, 'Preenchido. Confira os campos antes de entrar.', 'OK');
  } catch (error) {
    end(session, error.message || 'Não foi possível preencher.');
  } finally {
    if (message && typeof message === 'object') { delete message.username; delete message.password; }
  }
}

async function pageNotice(tabId, message) {
  try {
    await api.scripting.executeScript({
      target: { tabId, frameIds: [0] },
      func: text => {
        const old = document.getElementById('__vaultsync_notice_v1');
        old?.remove();
        const notice = document.createElement('div');
        notice.id = '__vaultsync_notice_v1';
        notice.textContent = `VaultSync: ${text}`;
        Object.assign(notice.style, {
          position: 'fixed', top: '20px', left: '50%', transform: 'translateX(-50%)',
          zIndex: '2147483647', maxWidth: 'min(680px, calc(100vw - 32px))',
          padding: '12px 18px', borderRadius: '8px', color: '#ffffff',
          background: '#392e5c', border: '2px solid #a970ff', font: '600 14px sans-serif',
          boxShadow: '0 6px 24px rgba(0,0,0,.45)', textAlign: 'center',
        });
        document.documentElement.appendChild(notice);
        setTimeout(() => notice.remove(), 8000);
      },
      args: [message],
    });
  } catch (_) { /* The badge and popup retain the same status. */ }
}

async function start(tabId, selectedTab = null, showPageStatus = false, saving = false) {
  if (pending) return { busy: true, message: 'Já existe uma solicitação. Confirme ou cancele a janela aberta.' };
  let session;
  try {
    const tab = selectedTab ?? (await api.tabs.query({ active: true, currentWindow: true }))[0];
    if (!tab || tab.id !== tabId || !tab.active || tab.discarded) throw new Error('Selecione novamente a aba de login.');
    const url = new URL(tab.url);
    if (url.protocol !== 'https:' || url.username || url.password || !/^https:\/\/[a-z0-9.-]+(?::[0-9]+)?$/.test(url.origin)) {
      throw new Error('Somente páginas HTTPS são aceitas.');
    }
    session = { id: crypto.randomUUID(), tabId, windowId: tab.windowId, url: tab.url,
      origin: url.origin, started: Date.now(), received: false, port: null, showPageStatus, saving };
    pending = session;
    session.timer = setTimeout(() => end(session, 'Solicitação expirada. Tente novamente.'), 120000);
    await api.scripting.executeScript({ target: { tabId, frameIds: [0] }, files: ['content.js'] });
    const prepared = await api.scripting.executeScript({ target: { tabId, frameIds: [0] },
      func: () => globalThis.__vaultsyncFillV1.prepare() });
    const form = prepared.length === 1 && prepared[0].frameId === 0 ? prepared[0].result : null;
    if (!form?.ok || form.origin !== session.origin || typeof form.nonce !== 'string') {
      throw new Error(form?.error || 'Toque no campo de login e tente novamente. Formulário não identificado.');
    }
    session.nonce = form.nonce; session.username = form.username; session.password = form.password;
    if (!await isCurrent(session)) throw new Error('A página mudou. Solicite novamente.');
    const port = api.runtime.connectNative(HOST);
    session.port = port;
    port.onMessage.addListener(message => {
      void (session.saving ? receiveSave(session, message) : receive(session, message));
    });
    port.onDisconnect.addListener(() => {
      // Chrome exposes lastError; Firefox exposes port.error. Never log either payload.
      const error = api.runtime.lastError ?? port.error;
      if (pending !== session || session.received) return;
      if (session.saving) {
        end(session, 'Não foi possível salvar. Abra e desbloqueie o VaultSync.', '');
        return;
      }
      end(session, error
        ? 'Conexão encerrada. Confira a instalação da integração Windows.'
        : 'Preenchimento cancelado.', '');
    });
    if (session.saving) {
      const captured = await api.scripting.executeScript({ target: { tabId, frameIds: [0] },
        func: (nonce, origin) => globalThis.__vaultsyncFillV1.capture(nonce, origin),
        args: [session.nonce, session.origin] });
      const values = captured.length === 1 && captured[0].frameId === 0 ? captured[0].result : null;
      if (!values?.ok) throw new Error(values?.error ?? 'Não foi possível ler o formulário.');
      port.postMessage({ version: 1, type: 'save', requestId: session.id,
        origin: session.origin, username: values.username, password: values.password });
      delete values.username; delete values.password;
      await status(tabId, 'Enviado ao VaultSync.', '...');
      return { busy: true, message: 'Enviado ao VaultSync. Confirme por lá.' };
    }
    port.postMessage({ version: 1, type: 'fill', requestId: session.id,
      origin: session.origin, username: session.username, password: session.password });
    await status(tabId, 'Confirme o site na janela do VaultSync.', '...');
    return { busy: true, message: 'Confirme o site na janela do VaultSync.' };
  } catch (error) {
    const message = error.message || 'Não foi possível iniciar o preenchimento.';
    if (session) end(session, message); else {
      await status(tabId, message, '!');
      if (showPageStatus) await pageNotice(tabId, message);
    }
    return { busy: false, message };
  }
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  // O salvamento automático é a única mensagem que vem de um content script, e
  // só é aceita do documento principal de uma aba cuja origem confere com a
  // anunciada e cuja permissão o usuário concedeu.
  if (message?.type === 'autosave') {
    if (sender.id !== api.runtime.id || !sender.tab || sender.frameId !== 0) return false;
    void autosave(sender.tab, message);
    return false;
  }
  // Only our popup may trigger a request. Websites/content scripts cannot call this API.
  if (sender.id !== api.runtime.id || sender.url !== api.runtime.getURL('popup.html') || sender.tab ||
      !Number.isInteger(message?.tabId)) return false;
  if (message.type === 'status') {
    sendResponse({ busy: !!pending, message: statuses.get(message.tabId) }); return false;
  }
  if (message.type === 'cancel') {
    if (pending?.tabId === message.tabId) end(pending, 'Preenchimento cancelado.', '');
    sendResponse({ busy: !!pending }); return false;
  }
  if (message.type === 'fill') { start(message.tabId).then(sendResponse); return true; }
  if (message.type === 'save') {
    start(message.tabId, null, false, true).then(sendResponse);
    return true;
  }
  return false;
});
api.runtime.onInstalled.addListener(() => {
  void syncAutosave();
  api.contextMenus.create({
    id: 'vaultsync-fill-login',
    title: 'Preencher com VaultSync',
    contexts: ['editable'],
    documentUrlPatterns: ['https://*/*'],
  });
});
api.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId === 'vaultsync-fill-login' && Number.isInteger(tab?.id)) {
    void start(tab.id, tab, true);
  }
});
api.commands.onCommand.addListener((command, selectedTab) => {
  if (command !== 'fill-login') return;
  if (Number.isInteger(selectedTab?.id)) {
    void start(selectedTab.id, selectedTab, true);
    return;
  }
  api.tabs.query({ active: true, currentWindow: true }).then(([tab]) => {
    if (Number.isInteger(tab?.id)) void start(tab.id, tab, true);
  });
});
async function autosave(tab, message) {
  if (pending) return; // Uma solicitação por vez, como no fluxo manual.
  const valid = value => typeof value === 'string' && value.length > 0 && value.length <= 16384;
  if (!valid(message.username) || !valid(message.password) ||
      typeof message.origin !== 'string') return;
  let origin;
  try {
    const url = new URL(tab.url);
    if (url.protocol !== 'https:' || url.origin !== message.origin) return;
    origin = url.origin;
  } catch (_) { return; }
  // A permissão pode ter sido revogada entre o registro e este envio.
  const allowed = await Promise.resolve(
    api.permissions?.contains({ origins: [`${origin}/*`] })).catch(() => false);
  if (!allowed || pending) return;

  const session = { id: crypto.randomUUID(), tabId: tab.id, windowId: tab.windowId,
    url: tab.url, origin, started: Date.now(), received: false, port: null,
    showPageStatus: false, saving: true };
  pending = session;
  session.timer = setTimeout(() => end(session, 'Solicitação expirada.'), 120000);
  try {
    const port = api.runtime.connectNative(HOST);
    session.port = port;
    port.onMessage.addListener(reply => { void receiveSave(session, reply); });
    port.onDisconnect.addListener(() => {
      if (pending === session && !session.received) {
        end(session, 'Não foi possível salvar. Abra e desbloqueie o VaultSync.', '');
      }
    });
    port.postMessage({ version: 1, type: 'save', requestId: session.id,
      origin, username: message.username, password: message.password });
    await status(tab.id, 'Enviado ao VaultSync.', '...');
  } catch (_) {
    end(session, 'Não foi possível salvar. Abra e desbloqueie o VaultSync.', '');
  } finally {
    delete message.username;
    delete message.password;
  }
}

api.tabs.onRemoved.addListener(tabId => { if (pending?.tabId === tabId) end(pending, 'A aba foi fechada.'); });
api.tabs.onUpdated.addListener((tabId, change) => {
  if (pending?.tabId === tabId && (change.url || change.status === 'loading' || change.discarded)) {
    end(pending, 'A página mudou. Solicite novamente.');
  }
});
api.tabs.onActivated.addListener(({ tabId, windowId }) => {
  if (pending?.windowId === windowId && pending.tabId !== tabId) end(pending, 'A aba mudou. Solicite novamente.');
});
api.windows.onRemoved.addListener(windowId => {
  if (pending?.windowId === windowId) end(pending, 'A janela foi fechada.');
});
