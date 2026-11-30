import { test } from 'node:test';
import assert from 'node:assert/strict';
import { page, login } from './dom-fixture.mjs';

test('preparação não contém valores; preenchimento exige token e não submete', t => {
  const p = page(); t.after(() => p.window.close());
  let submissions = 0, events = 0;
  p.document.querySelector('form').addEventListener('submit', () => submissions++);
  p.document.getElementById('pass').addEventListener('input', () => events++);
  const prepared = p.fill.prepare();
  assert.equal(prepared.ok, true);
  assert.deepEqual(Object.keys(prepared).sort(), ['nonce', 'ok', 'origin', 'password', 'username']);
  assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo', password: 'fictional-secret' }).ok, true);
  assert.equal(p.document.getElementById('pass').value, 'fictional-secret');
  assert.equal(events, 1); assert.equal(submissions, 0);
  assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo', password: 'again' }).ok, false);
});

for (const [label, mutate] of [
  ['outra origem', (p) => p.dom.reconfigure({ url: 'https://evil.test/login' })],
  ['navegação dentro da origem', (p) => p.dom.reconfigure({ url: 'https://example.test/other' })],
  ['campo substituído', (p) => p.document.getElementById('pass').replaceWith(p.document.getElementById('pass').cloneNode())],
  ['campo oculto', (p) => p.document.getElementById('pass').style.display = 'none'],
  ['campo desativado', (p) => p.document.getElementById('pass').disabled = true],
  ['tipo alterado', (p) => p.document.getElementById('pass').type = 'text'],
  ['destino do form alterado', (p) => p.document.querySelector('form').action = 'https://evil.test'],
  ['campo agora nova senha', (p) => p.document.getElementById('pass').autocomplete = 'new-password'],
]) {
  test(`rejeita ${label} entre escolha e preenchimento`, t => {
    const p = page(); t.after(() => p.window.close()); const prepared = p.fill.prepare();
    assert.equal(prepared.ok, true); mutate(p);
    assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo', password: 'secret' }).ok, false);
    assert.equal(p.document.getElementById('user').value, '');
  });
}

for (const [name, html, url] of [
  ['HTTP', login, 'http://example.test'],
  ['destino externo', login.replace('/login', 'https://evil.test'), undefined],
  ['senhas ambíguas', login.replace('</form>', '<input type="password"></form>'), undefined],
  ['OTP', '<input autocomplete="one-time-code">', undefined],
  ['nova senha', '<input type="password" autocomplete="new-password">', undefined],
  ['campo oculto', '<div style="opacity:0"><input type="password"></div>', undefined],
  ['cartão', '<input autocomplete="cc-number">', undefined],
]) {
  test(`não prepara ${name}`, t => {
    const p = page(html, url); t.after(() => p.window.close());
    assert.equal(p.fill.prepare().ok, false);
  });
}

test('token inválido, campos extras e tamanho excedido são rejeitados', t => {
  const p = page(); t.after(() => p.window.close());
  for (const change of ['token', 'extra', 'length']) {
    const prepared = p.fill.prepare();
    const values = { username: 'demo', password: 'secret', ...(change === 'extra' ? { token: 'bad' } : {}) };
    if (change === 'length') values.password = 'x'.repeat(16385);
    assert.equal(p.fill.fill(change === 'token' ? 'bad' : prepared.nonce, prepared.origin, values).ok, false);
  }
});

test('mudança causada pelo evento de usuário impede liberar a senha', t => {
  const p = page(); t.after(() => p.window.close());
  p.document.getElementById('user').addEventListener('input', () => {
    p.document.getElementById('pass').replaceWith(p.document.getElementById('pass').cloneNode());
  });
  const prepared = p.fill.prepare();
  assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo', password: 'secret' }).ok, false);
  assert.equal(p.document.getElementById('pass').value, '');
});

test('login em duas etapas recebe somente usuário', t => {
  const p = page('<input type="email" autocomplete="username">'); t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  assert.equal(prepared.ok, true); assert.equal(prepared.password, false);
  assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo@example.test' }).ok, true);
});

test('reconhece identificadores de login no padrão da Twitch', t => {
  const html = '<form><input type="text" autocomplete="off" data-a-target="login-username-input">' +
    '<input type="password" autocomplete="current-password" data-a-target="login-password-input"></form>';
  const p = page(html, 'https://www.twitch.tv/login'); t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  assert.equal(prepared.ok, true); assert.equal(prepared.username, true); assert.equal(prepared.password, true);
});

test('seleciona somente formulário focado entre dois logins', t => {
  const p = page(login + login.replaceAll('user', 'other').replaceAll('pass', 'second'));
  t.after(() => p.window.close());
  p.document.getElementById('user').focus();
  const prepared = p.fill.prepare(); assert.equal(prepared.ok, true);
  assert.equal(p.fill.fill(prepared.nonce, prepared.origin, { username: 'demo', password: 'secret' }).ok, true);
  assert.equal(p.document.getElementById('other').value, '');
});

test('capture devolve o que está digitado no formulário', t => {
  const p = page('<form><input type="text" autocomplete="username"><input type="password" autocomplete="current-password"></form>');
  t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  assert.equal(prepared.ok, true);
  const inputs = p.window.document.querySelectorAll('input');
  inputs[0].value = 'kirlian';
  inputs[1].value = 'senha-digitada';
  const captured = p.fill.capture(prepared.nonce, prepared.origin);
  assert.equal(captured.ok, true);
  assert.equal(captured.username, 'kirlian');
  assert.equal(captured.password, 'senha-digitada');
  assert.equal(captured.origin, prepared.origin);
});

test('capture consome o estado: não serve duas vezes', t => {
  const p = page('<form><input type="text" autocomplete="username"><input type="password" autocomplete="current-password"></form>');
  t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  const inputs = p.window.document.querySelectorAll('input');
  inputs[0].value = 'kirlian'; inputs[1].value = 'senha';
  assert.equal(p.fill.capture(prepared.nonce, prepared.origin).ok, true);
  assert.equal(p.fill.capture(prepared.nonce, prepared.origin).ok, false);
});

test('capture recusa nonce ou origem trocados', t => {
  const p = page('<form><input type="text" autocomplete="username"><input type="password" autocomplete="current-password"></form>');
  t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  const inputs = p.window.document.querySelectorAll('input');
  inputs[0].value = 'kirlian'; inputs[1].value = 'senha';
  assert.equal(p.fill.capture('outro-nonce', prepared.origin).ok, false);
});

test('capture recusa formulário sem os dois campos preenchidos', t => {
  const p = page('<form><input type="text" autocomplete="username"><input type="password" autocomplete="current-password"></form>');
  t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  p.window.document.querySelectorAll('input')[0].value = 'kirlian';
  const captured = p.fill.capture(prepared.nonce, prepared.origin);
  assert.equal(captured.ok, false);
});

test('capture recusa login de uma etapa só, sem senha', t => {
  const p = page('<input type="email" autocomplete="username">'); t.after(() => p.window.close());
  const prepared = p.fill.prepare();
  assert.equal(prepared.password, false);
  p.window.document.querySelector('input').value = 'demo@example.test';
  assert.equal(p.fill.capture(prepared.nonce, prepared.origin).ok, false);
});
