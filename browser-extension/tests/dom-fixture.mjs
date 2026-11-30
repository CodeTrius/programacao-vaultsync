import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { JSDOM } from 'jsdom';

const content = await readFile(new URL('../src/content.js', import.meta.url), 'utf8');
export const login = '<form action="/login"><input id="user" autocomplete="username"><input id="pass" type="password" autocomplete="current-password"></form>';
export function page(html = login, url = 'https://example.test/login') {
  // Only local synthetic HTML; no resources/network or untrusted page scripts.
  const dom = new JSDOM(html, { url, runScripts: 'outside-only', pretendToBeVisual: true });
  const { window } = dom;
  window.crypto.randomUUID = randomUUID;
  window.HTMLElement.prototype.getBoundingClientRect = () => ({ width: 200, height: 30 });
  window.eval(content);
  return { dom, window, document: window.document, fill: window.__vaultsyncFillV1 };
}
