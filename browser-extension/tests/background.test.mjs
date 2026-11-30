import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import vm from 'node:vm';
import { page } from './dom-fixture.mjs';

const source = await readFile(new URL('../src/background.js', import.meta.url), 'utf8');
function event() { const handlers = []; return { addListener: fn => handlers.push(fn), emit: (...args) => handlers.forEach(fn => fn(...args)), handlers }; }
const settle = () => new Promise(resolve => setTimeout(resolve, 25));
function fixture(t, firefox = false) {
  const p = page(); t.after(() => p.window.close());
  const timers = new Set(); t.after(() => timers.forEach(clearTimeout));
  const tab = { id: 7, windowId: 3, active: true, discarded: false, url: 'https://example.test/login' };
  const sent = [], injections = [], menus = [], notices = [];
  const port = { onMessage: event(), onDisconnect: event(), disconnected: false,
    postMessage: value => sent.push(value), disconnect() { this.disconnected = true; this.onDisconnect.emit(); } };
  const api = {
    runtime: { id: 'extension-id', onMessage: event(), onInstalled: event(), getURL: name => `ext://own/${name}`,
      connectNative: () => port, lastError: undefined },
    commands: { onCommand: event() },
    contextMenus: { create: value => menus.push(value), onClicked: event() },
    tabs: { query: async () => [tab], get: async () => tab, onUpdated: event(), onRemoved: event(), onActivated: event() },
    windows: { update: async () => {}, onRemoved: event() },
    action: { setBadgeText: async () => {}, setBadgeBackgroundColor: async () => {}, setTitle: async () => {} },
    scripting: { executeScript: async options => {
      if (options.files) return [{ frameId: 0 }];
      if (!options.args) return [{ frameId: 0, result: p.fill.prepare() }];
      if (options.args.length === 1) { notices.push(options.args[0]); return [{ frameId: 0, result: true }]; }
      injections.push(options.args);
      return [{ frameId: 0, result: p.fill.fill(...options.args) }];
    } },
  };
  const context = vm.createContext({ [firefox ? 'browser' : 'chrome']: api, URL, crypto: { randomUUID },
    setTimeout: (fn, ms) => { const timer = setTimeout(fn, ms); timers.add(timer); return timer; }, clearTimeout });
  vm.runInContext(source, context);
  const listener = api.runtime.onMessage.handlers[0];
  const sender = { id: api.runtime.id, url: api.runtime.getURL('popup.html') };
  const request = message => new Promise(resolve => listener(message, sender, resolve));
  const response = () => ({ version: 1, type: 'fill_result', requestId: sent[0].requestId,
    origin: sent[0].origin, username: 'fictional-user', password: 'fictional-password' });
  return { ...p, api, tab, sent, injections, menus, notices, port, listener, sender, request, response };
}

for (const firefox of [false, true]) {
  test(`fluxo completo sintético (${firefox ? 'Firefox' : 'Chrome/Edge'})`, async t => {
    const f = fixture(t, firefox);
    assert.equal((await f.request({ type: 'fill', tabId: 7 })).busy, true);
    assert.equal(f.sent.length, 1); assert.equal(f.injections.length, 0);
    assert.deepEqual(Object.keys(f.sent[0]).sort(), ['origin', 'password', 'requestId', 'type', 'username', 'version']);
    f.port.onMessage.emit(f.response()); await settle();
    assert.equal(f.document.getElementById('pass').value, 'fictional-password');
    assert.equal(f.port.disconnected, true);
  });
}

test('site, content script e extensão estrangeira não iniciam acesso ao cofre', t => {
  const f = fixture(t);
  for (const sender of [{ id: 'other', url: 'ext://own/popup.html' },
    { id: 'extension-id', url: 'https://example.test' }, { ...f.sender, tab: f.tab }]) {
    assert.equal(f.listener({ type: 'fill', tabId: 7 }, sender, () => assert.fail('unexpected response')), false);
  }
  assert.equal(f.sent.length, 0);
});

test('menu no campo inicia preenchimento mantendo a página selecionada', async t => {
  const f = fixture(t, true);
  f.api.runtime.onInstalled.emit();
  assert.equal(f.menus.length, 1);
  assert.equal(f.menus[0].contexts[0], 'editable');
  f.api.contextMenus.onClicked.emit({ menuItemId: 'vaultsync-fill-login' }, f.tab);
  await settle();
  assert.equal(f.sent.length, 1);
});

test('atalho de teclado inicia preenchimento na aba ativa', async t => {
  const f = fixture(t);
  f.api.commands.onCommand.emit('fill-login', f.tab);
  await settle();
  assert.equal(f.sent.length, 1);
});

test('falha iniciada pelo menu aparece na própria página', async t => {
  const f = fixture(t, true);
  f.tab.url = 'about:privatebrowsing';
  f.api.contextMenus.onClicked.emit({ menuItemId: 'vaultsync-fill-login' }, f.tab);
  await settle();
  assert.equal(f.sent.length, 0);
  assert.match(f.notices[0], /HTTPS/);
});

for (const kind of ['navigate', 'reload', 'activate', 'closed', 'cancel', 'expired-origin', 'forged-id']) {
  test(`não entrega credencial após ${kind}`, async t => {
    const f = fixture(t); await f.request({ type: 'fill', tabId: 7 });
    const response = f.response();
    if (kind === 'navigate') { f.tab.url = 'https://evil.test'; f.api.tabs.onUpdated.emit(7, { url: f.tab.url }); }
    if (kind === 'reload') f.api.tabs.onUpdated.emit(7, { status: 'loading' });
    if (kind === 'activate') f.api.tabs.onActivated.emit({ tabId: 8, windowId: 3 });
    if (kind === 'closed') f.api.tabs.onRemoved.emit(7);
    if (kind === 'cancel') await f.request({ type: 'cancel', tabId: 7 });
    if (kind === 'expired-origin') response.origin = 'https://evil.test';
    if (kind === 'forged-id') response.requestId = randomUUID();
    f.port.onMessage.emit(response); await settle();
    assert.equal(f.injections.length, 0);
    assert.equal(f.document.getElementById('pass').value, '');
  });
}

test('duplo clique não cria outra autorização nativa', async t => {
  const f = fixture(t); await f.request({ type: 'fill', tabId: 7 });
  await f.request({ type: 'fill', tabId: 7 }); assert.equal(f.sent.length, 1);
});

test('resposta repetida não preenche duas vezes', async t => {
  const f = fixture(t); await f.request({ type: 'fill', tabId: 7 });
  const response = f.response(); f.port.onMessage.emit(response); await settle();
  f.port.onMessage.emit(f.response()); await settle(); assert.equal(f.injections.length, 1);
});

// O salvamento automático é a única mensagem aceita de um content script, e o
// harness não expõe api.permissions — o que já cobre o caso de navegador sem a
// API: o pedido é descartado em vez de virar acesso ao cofre.
test('autosave de subframe ou de origem divergente é descartado', async t => {
  const f = fixture(t);
  const contentSender = { id: f.api.runtime.id, tab: f.tab, frameId: 0 };
  const cases = [
    [{ ...contentSender, frameId: 1 }, 'https://example.test'],
    [{ ...contentSender, id: 'other' }, 'https://example.test'],
    [{ id: f.api.runtime.id, url: 'ext://own/popup.html' }, 'https://example.test'],
    [contentSender, 'https://outro.test'],
    [contentSender, 'http://example.test'],
  ];
  for (const [sender, origin] of cases) {
    f.listener({ type: 'autosave', origin, username: 'a', password: 'b' }, sender, () => {});
  }
  await settle();
  assert.equal(f.sent.length, 0, 'nenhum pedido deveria ter chegado ao host nativo');
});

test('autosave sem usuário ou senha não vira pedido', async t => {
  const f = fixture(t);
  const sender = { id: f.api.runtime.id, tab: f.tab, frameId: 0 };
  for (const message of [
    { type: 'autosave', origin: 'https://example.test', username: '', password: 'b' },
    { type: 'autosave', origin: 'https://example.test', username: 'a', password: '' },
    { type: 'autosave', origin: 'https://example.test', username: 'a' },
  ]) {
    f.listener(message, sender, () => {});
  }
  await settle();
  assert.equal(f.sent.length, 0);
});
