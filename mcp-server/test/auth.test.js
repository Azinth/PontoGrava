import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { loadConfig, makeAuthorize } from '../src/config.js';
import { call, connect, KEY, makeFixture, sha } from './helpers.js';

const entry = fileURLToPath(new URL('../src/index.js', import.meta.url));

function setup(keyOnDisk = KEY) {
  const f = makeFixture();
  const keyFile = path.join(f.base, 'mcp-key.json');
  if (keyOnDisk) writeFileSync(keyFile, JSON.stringify({ version: 1, sha256: sha(keyOnDisk) }));
  const env = { PONTOGRAVA_ROOT: f.root, PONTOGRAVA_HISTORY: f.historyPath, PONTOGRAVA_MCP_KEY_FILE: keyFile };
  return { ...f, keyFile, env };
}

test('mesmo vetor de hash do app Swift (SHA-256 de "abc")', () => {
  assert.equal(sha('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
});

test('chave correta autoriza; ausente, errada ou vazia são recusadas', () => {
  const s = setup();
  assert.doesNotThrow(() => makeAuthorize({ ...s.env, PONTOGRAVA_MCP_KEY: KEY })());
  for (const bad of [undefined, '', 'pgmcp_outra', KEY + 'x', KEY.toUpperCase()]) {
    assert.throws(() => makeAuthorize({ ...s.env, PONTOGRAVA_MCP_KEY: bad })(), /inválida ou revogada/, String(bad));
  }
});

test('sem arquivo de hash (acesso desativado) ou com arquivo corrompido: recusa', () => {
  const none = setup(null);
  assert.throws(() => makeAuthorize({ ...none.env, PONTOGRAVA_MCP_KEY: KEY })(), /desativado/);
  const broken = setup();
  for (const content of ['{', '{}', '{"sha256":"zz"}', '{"sha256":""}', '[]']) {
    writeFileSync(broken.keyFile, content);
    assert.throws(() => makeAuthorize({ ...broken.env, PONTOGRAVA_MCP_KEY: KEY })(), /desativado|inválida/, content);
  }
});

test('loadConfig falha cedo sem chave válida; mensagem não revela a chave esperada', () => {
  const s = setup();
  assert.throws(() => loadConfig({ ...s.env, PONTOGRAVA_MCP_KEY: 'errada' }), (e) => !e.message.includes(sha(KEY)));
  assert.ok(loadConfig({ ...s.env, PONTOGRAVA_MCP_KEY: KEY }).root);
});

test('processo real sem chave sai com código 1 e stdout vazio', () => {
  const s = setup();
  const r = spawnSync(process.execPath, [entry], { env: { PATH: process.env.PATH, ...s.env }, encoding: 'utf8' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /inválida ou revogada/);
  assert.equal(r.stdout, '');
});

test('revogar com o servidor em execução bloqueia tools e resources na chamada seguinte', async () => {
  const s = setup();
  const config = loadConfig({ ...s.env, PONTOGRAVA_MCP_KEY: KEY });
  const c = await connect(config);
  assert.equal((await call(c, 'list_meetings')).isError, undefined);
  assert.ok((await c.listResources()).resources.length > 0);

  rmSync(s.keyFile); // equivale a "Revogar acesso" no app
  const r = await call(c, 'list_meetings');
  assert.equal(r.isError, true);
  assert.match(r.content[0].text, /desativado/);
  assert.equal((await call(c, 'read_transcript', { id: 'SYNC dia 03-09-2026' })).isError, true);
  await assert.rejects(c.listResources());
  await assert.rejects(c.readResource({ uri: 'pontograva://meeting/SYNC%20dia%2003-09-2026/transcript' }));
});

test('gerar nova chave invalida a antiga', async () => {
  const s = setup();
  const config = loadConfig({ ...s.env, PONTOGRAVA_MCP_KEY: KEY });
  const c = await connect(config);
  writeFileSync(s.keyFile, JSON.stringify({ version: 1, sha256: sha('pgmcp_nova') })); // app regenerou
  assert.match((await call(c, 'list_meetings')).content[0].text, /inválida ou revogada/);
});
