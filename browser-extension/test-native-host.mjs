import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { resolve } from 'node:path';
import { readFile } from 'node:fs/promises';

const identity = JSON.parse(await readFile(new URL('./identity.json', import.meta.url), 'utf8'));
const host = resolve(process.argv[2] ?? '../build/windows/x64/runner/Release/vaultsync.exe');
const chrome = [`chrome-extension://${identity.id}/`, '--parent-window=0'];
const firefox = [resolve('com.vaultsync.browser.firefox.json'), identity.firefox];
function frame(payload) { const body = Buffer.from(JSON.stringify(payload), 'utf8');
  const length = Buffer.alloc(4); length.writeUInt32LE(body.length); return Buffer.concat([length, body]); }

async function check(name, args, input, expected) {
  const child = spawn(host, args, { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
  const chunks = []; child.stdout.on('data', chunk => chunks.push(chunk));
  child.stderr.resume(); child.stdin.on('error', () => {});
  const timer = setTimeout(() => child.kill(), 20000);
  const completion = new Promise((resolve, reject) => {
    child.on('error', reject); child.on('exit', (code, signal) => resolve({ code, signal }));
  });
  if (input.end) child.stdin.end(input.bytes); else child.stdin.write(input.bytes);
  try {
    const exit = await completion;
    assert.equal(exit.signal, null, `${name}: host did not exit`);
    const output = Buffer.concat(chunks);
    assert.ok(output.length >= 4, `${name}: missing framed response`);
    assert.equal(output.readUInt32LE(0), output.length - 4, `${name}: stdout contamination or duplicate response`);
    assert.equal(JSON.parse(output.subarray(4).toString('utf8')).type, expected);
    console.log(`PASS ${name}`);
  } finally { clearTimeout(timer); child.kill(); }
}
await check('unknown Chromium extension', ['chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/'], { bytes: Buffer.alloc(0) }, 'error');
await check('unknown Firefox extension', [resolve('test.json'), 'unknown@local'], { bytes: Buffer.alloc(0) }, 'error');
const over = Buffer.alloc(4); over.writeUInt32LE(16385);
await check('oversized frame', chrome, { bytes: over }, 'cancelled');
await check('empty frame', chrome, { bytes: Buffer.alloc(4) }, 'cancelled');
await check('truncated frame / disconnect', chrome, { bytes: Buffer.from([10, 0, 0, 0, 123]), end: true }, 'cancelled');
for (const [name, args] of [['Chromium', chrome], ['Firefox', firefox]]) {
  await check(`${name} invalid site rejected by Dart before vault access`, args, { bytes: frame({ version: 1,
    type: 'fill', requestId: '12345678-1234-4234-a234-123456789012', origin: 'http://example.test',
    username: true, password: true }) }, 'cancelled');
}
await check('UTF-8 frame rejected safely', chrome, { bytes: frame({ version: 1, type: 'fill',
  requestId: '12345678-1234-4234-a234-123456789012', origin: 'https://exámple.test',
  username: true, password: true }) }, 'cancelled');
