import { readFile, mkdir, copyFile, writeFile } from 'node:fs/promises';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

const root = dirname(fileURLToPath(import.meta.url));
const identity = JSON.parse(await readFile(resolve(root, 'identity.json'), 'utf8'));
const hash = createHash('sha256').update(Buffer.from(identity.key, 'base64')).digest('hex');
const derivedId = hash.slice(0, 32).replace(/[0-9a-f]/g, c => String.fromCharCode(97 + parseInt(c, 16)));
if (derivedId !== identity.id) throw new Error('Extension identity mismatch.');
for (const browser of ['chromium', 'firefox']) {
  const output = resolve(root, '../dist/browser-extension', browser);
  await mkdir(output, { recursive: true });
  for (const file of ['background.js', 'content.js', 'autosave.js', 'popup.html', 'popup.css', 'popup.js']) {
    await copyFile(resolve(root, 'src', file), resolve(output, file));
  }
  const manifest = {
    manifest_version: 3, name: 'VaultSync', version: '0.8.0',
    description: 'Preencha um login HTTPS após desbloquear e confirmar no VaultSync Windows.',
    permissions: ['activeTab', 'scripting', 'nativeMessaging', 'contextMenus'],
    // Nada aqui é concedido na instalação. O usuário liga o salvamento
    // automático por site e o próprio navegador pede a permissão daquele host.
    optional_host_permissions: ['https://*/*'],
    action: { default_title: 'VaultSync — preencher login', default_popup: 'popup.html' },
    commands: { 'fill-login': { suggested_key: { default: 'Alt+Shift+V' },
      description: 'Preencher o login da página atual com VaultSync' } },
    background: browser === 'chromium' ? { service_worker: 'background.js' } : { scripts: ['background.js'] },
    content_security_policy: { extension_pages: "script-src 'self'; object-src 'none'; base-uri 'none'" },
    ...(browser === 'chromium' ? { key: identity.key, minimum_chrome_version: '120' } : {
      browser_specific_settings: { gecko: { id: identity.firefox, strict_min_version: '142.0',
        data_collection_permissions: { required: ['authenticationInfo', 'browsingActivity'] } } },
    }),
  };
  await writeFile(resolve(output, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  console.log(`Built ${browser}: ${output}`);
}
