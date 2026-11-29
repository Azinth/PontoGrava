import assert from 'node:assert/strict';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { loadConfig } from '../src/config.js';
import { createHttpServer, FAIL_LIMIT, MAX_BODY } from '../src/http.js';
import { KEY, makeFixture, sha } from './helpers.js';

const entry = fileURLToPath(new URL('../src/http.js', import.meta.url));
const closers = [];
after(() => closers.forEach((fn) => fn()));

const hasOpenssl = (() => {
  try {
    execFileSync('openssl', ['version'], { stdio: 'ignore' });
    return true;
  } catch {
    return false;
  }
})();

function makeCert() {
  const dir = mkdtempSync(path.join(tmpdir(), 'pg-tls-'));
  execFileSync(
    'openssl',
    ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-sha256', '-days', '2', '-subj', '/CN=pg-test', '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1', '-keyout', `${dir}/key.pem`, '-out', `${dir}/cert.pem`],
    { stdio: 'ignore' }
  );
  return { dir, cert: path.join(dir, 'cert.pem'), key: path.join(dir, 'key.pem') };
}

// Sobe o servidor HTTP numa porta livre de loopback, com chave real conferida por hash.
async function start({ write = false, tls, allowedOrigins, trustProxy } = {}) {
  const f = makeFixture();
  const keyFile = path.join(f.base, 'mcp-key.json');
  writeFileSync(keyFile, JSON.stringify({ version: 1, sha256: sha(KEY) }));
  const config = loadConfig(
    { PONTOGRAVA_ROOT: f.root, PONTOGRAVA_HISTORY: f.historyPath, PONTOGRAVA_MCP_KEY_FILE: keyFile, PONTOGRAVA_MCP_WRITE: write ? '1' : '' },
    { checkKey: false }
  );
  assert.equal(config.write, write);
  const server = createHttpServer(config, { tls, allowedOrigins, trustProxy });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  closers.push(() => server.close());
  return { ...f, keyFile, port, config, url: `${tls ? 'https' : 'http'}://127.0.0.1:${port}/mcp`, close: () => server.close() };
}

function request(s, { method = 'POST', pathname = '/mcp', headers = {}, body, ca, tls } = {}) {
  return new Promise((resolve, reject) => {
    const mod = ca || tls ? https : http;
    const req = mod.request({ host: '127.0.0.1', port: s.port, method, path: pathname, headers, ca }, (res) => {
      let text = '';
      res.on('data', (c) => (text += c));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text }));
    });
    req.on('error', reject);
    req.end(body);
  });
}

const rpc = (method, params = {}, id = 1) => JSON.stringify({ jsonrpc: '2.0', id, method, params });
const good = (extra = {}) => ({
  Authorization: `Bearer ${KEY}`,
  'Content-Type': 'application/json',
  Accept: 'application/json, text/event-stream',
  ...extra
});

async function mcpClient(s, key = KEY) {
  const client = new Client({ name: 'http-test', version: '0' });
  await client.connect(new StreamableHTTPClientTransport(new URL(s.url), { requestInit: { headers: { Authorization: `Bearer ${key}` } } }));
  return client;
}

test('cliente MCP real por HTTP: lista tools de leitura e chama ferramentas', async () => {
  const s = await start();
  const client = await mcpClient(s);
  const names = (await client.listTools()).tools.map((t) => t.name);
  assert.ok(names.includes('list_meetings') && names.includes('search_meetings'));
  const r = await client.callTool({ name: 'list_meetings', arguments: { limit: 1 } });
  assert.equal(r.structuredContent.meetings[0].id, 'Reuniao_2026-10-03_10-00-00');
  const read = await client.callTool({ name: 'read_transcript', arguments: { id: 'SYNC dia 03-09-2026' } });
  assert.match(read.structuredContent.text, /acompanhamento/);
  await client.close();
});

test('HTTP é sempre só leitura, mesmo com PONTOGRAVA_MCP_WRITE=1', async () => {
  const s = await start({ write: true });
  const client = await mcpClient(s);
  const names = (await client.listTools()).tools.map((t) => t.name);
  assert.ok(!names.includes('rename_meeting') && !names.includes('trash_meeting'));
  const r = await client.callTool({ name: 'trash_meeting', arguments: { id: 'SYNC dia 03-09-2026', dry_run: false, confirm: true } }).catch((e) => e);
  assert.ok(r instanceof Error || r.isError, 'chamada deve falhar');
  await client.close();
});

test('auth: sem chave, chave errada, esquema errado e chave com lixo => 401', async () => {
  const s = await start();
  const body = rpc('tools/list');
  for (const auth of [undefined, '', 'Bearer', 'Bearer pgmcp_errada', `Basic ${KEY}`, `bearer ${KEY}`, `Bearer ${KEY} extra`, `Bearer ${KEY}\u0000`]) {
    const headers = good();
    if (auth === undefined) delete headers.Authorization;
    else headers.Authorization = auth;
    const r = await request(s, { headers, body }).catch(() => ({ status: 'erro-de-cabecalho' }));
    assert.ok(r.status === 401 || r.status === 'erro-de-cabecalho', `${auth} => ${r.status}`);
    if (r.status === 401) {
      assert.equal(r.headers['www-authenticate'], 'Bearer');
      assert.ok(!r.text.includes(sha(KEY)) && !r.text.includes(s.base));
    }
  }
});

test('revogar ou trocar a chave bloqueia a próxima requisição com o servidor no ar', async () => {
  const s = await start();
  assert.equal((await request(s, { headers: good(), body: rpc('tools/list') })).status, 200);
  writeFileSync(s.keyFile, JSON.stringify({ version: 1, sha256: sha('pgmcp_nova') })); // app gerou outra
  assert.equal((await request(s, { headers: good(), body: rpc('tools/list') })).status, 401);
  rmSync(s.keyFile); // app revogou
  assert.equal((await request(s, { headers: good(), body: rpc('tools/list') })).status, 401);
});

test('roteamento e método: só POST /mcp', async () => {
  const s = await start();
  assert.equal((await request(s, { pathname: '/', headers: good(), body: '{}' })).status, 404);
  assert.equal((await request(s, { pathname: '/mcp/../admin', headers: good(), body: '{}' })).status, 404);
  assert.equal((await request(s, { pathname: '/mcp?x=1', headers: good(), body: rpc('tools/list') })).status, 200);
  for (const method of ['GET', 'DELETE', 'PUT', 'OPTIONS']) {
    const r = await request(s, { method, headers: good() });
    assert.equal(r.status, 405, method);
    assert.equal(r.headers.allow, 'POST');
  }
});

test('Origin: qualquer Origin é recusado, salvo os liberados (DNS rebinding)', async () => {
  const s = await start();
  const r = await request(s, { headers: good({ Origin: 'https://evil.example' }), body: rpc('tools/list') });
  assert.equal(r.status, 403);
  assert.equal((await request(s, { headers: good({ Origin: 'null' }), body: rpc('tools/list') })).status, 403);
  const open = await start({ allowedOrigins: ['https://ok.example'] });
  assert.equal((await request(open, { headers: good({ Origin: 'https://ok.example' }), body: rpc('tools/list') })).status, 200);
  assert.equal((await request(open, { headers: good({ Origin: 'https://evil.example' }), body: rpc('tools/list') })).status, 403);
  // CORS: nunca devolvemos cabeçalhos de liberação para navegador
  assert.equal(r.headers['access-control-allow-origin'], undefined);
});

test('corpo: Content-Type, JSON inválido e tamanho máximo', async () => {
  const s = await start();
  assert.equal((await request(s, { headers: good({ 'Content-Type': 'text/plain' }), body: '{}' })).status, 415);
  assert.equal((await request(s, { headers: good(), body: '{nao-e-json' })).status, 400);
  const big = JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list', params: { pad: 'x'.repeat(MAX_BODY + 10) } });
  const r = await request(s, { headers: good({ 'Content-Length': Buffer.byteLength(big) }), body: big }).catch((e) => ({ status: e.code }));
  assert.ok(r.status === 413 || r.status === 'ECONNRESET' || r.status === 'EPIPE', String(r.status));
  assert.equal((await request(s, { headers: good(), body: rpc('tools/list') })).status, 200); // servidor segue de pé
});

test('respostas não vazam detalhes: cabeçalhos de segurança e erro interno genérico', async () => {
  const s = await start();
  const r = await request(s, { headers: good(), body: rpc('tools/list') });
  assert.equal(r.headers['cache-control'], 'no-store');
  assert.equal(r.headers['x-powered-by'], undefined);
  const denied = await request(s, { headers: { 'Content-Type': 'application/json' }, body: '{}' });
  assert.equal(denied.headers['x-content-type-options'], 'nosniff');
  assert.deepEqual(Object.keys(JSON.parse(denied.text)), ['error']);
});

test('throttle: após FAIL_LIMIT falhas o IP leva 429, até com a chave certa', async () => {
  const s = await start();
  for (let i = 0; i < FAIL_LIMIT; i++) {
    assert.equal((await request(s, { headers: good({ Authorization: 'Bearer errada' }), body: rpc('tools/list') })).status, 401);
  }
  const blocked = await request(s, { headers: good(), body: rpc('tools/list') });
  assert.equal(blocked.status, 429);
  assert.equal(blocked.headers['retry-after'], '60');
});

test('trustProxy: o limite de falhas vale pelo IP que o túnel acrescenta no X-Forwarded-For', async () => {
  const s = await start({ trustProxy: true });
  const as = (xff, extra = {}) => good({ 'X-Forwarded-For': xff, ...extra });
  // o atacante varia o começo do cabeçalho, mas o túnel acrescenta o IP real no fim
  for (let i = 0; i < FAIL_LIMIT; i++) {
    await request(s, { headers: as(`10.0.0.${i}, 203.0.113.9`, { Authorization: 'Bearer errada' }), body: rpc('tools/list') });
  }
  assert.equal((await request(s, { headers: as('203.0.113.9'), body: rpc('tools/list') })).status, 429);
  assert.equal((await request(s, { headers: as('198.51.100.7'), body: rpc('tools/list') })).status, 200);
  // cabeçalho que não é IP é ignorado (cai no endereço do socket)
  assert.equal((await request(s, { headers: as('nao-e-ip'), body: rpc('tools/list') })).status, 200);
});

test('sem trustProxy o X-Forwarded-For é ignorado', async () => {
  const s = await start();
  for (let i = 0; i < FAIL_LIMIT; i++) {
    await request(s, { headers: good({ 'X-Forwarded-For': `203.0.113.${i}`, Authorization: 'Bearer errada' }), body: rpc('tools/list') });
  }
  assert.equal((await request(s, { headers: good({ 'X-Forwarded-For': '198.51.100.7' }), body: rpc('tools/list') })).status, 429);
});

test('TLS: handshake com o certificado, recusa sem confiar nele e recusa HTTP puro', { skip: !hasOpenssl }, async () => {
  const c = makeCert();
  const { readFileSync } = await import('node:fs');
  const s = await start({ tls: { cert: readFileSync(c.cert), key: readFileSync(c.key) } });
  const ok = await request(s, { headers: good(), body: rpc('tools/list'), ca: readFileSync(c.cert) });
  assert.equal(ok.status, 200);
  assert.match(ok.text, /list_meetings/);
  await assert.rejects(request(s, { headers: good(), body: rpc('tools/list'), tls: true }), /self[- ]signed|unable to verify|certificate/i);
  const plain = await request(s, { headers: good(), body: rpc('tools/list') }).catch((e) => ({ status: e.code ?? 'erro' }));
  assert.notEqual(plain.status, 200);
  // TLS antigo é recusado (minVersion TLSv1.2)
  await assert.rejects(
    new Promise((resolve, reject) => {
      const req = https.request({ host: '127.0.0.1', port: s.port, ca: readFileSync(c.cert), maxVersion: 'TLSv1.1', minVersion: 'TLSv1', method: 'POST', path: '/mcp' }, resolve);
      req.on('error', reject);
      req.end();
    })
  );
});

function runMain(env) {
  return spawn(process.execPath, [entry], { env: { PATH: process.env.PATH, ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
}

test('processo real: sem TLS só escuta em loopback; porta e cert inválidos saem com 1', () => {
  const s = makeFixture();
  const base = { PONTOGRAVA_ROOT: s.root };
  const run = (extra) => spawnSync(process.execPath, [entry], { env: { PATH: process.env.PATH, ...base, ...extra }, encoding: 'utf8', timeout: 8000 });
  const lan = run({ PONTOGRAVA_MCP_HOST: '0.0.0.0' });
  assert.equal(lan.status, 1);
  assert.match(lan.stderr, /Sem TLS/);
  assert.equal(lan.stdout, '');
  assert.equal(run({ PONTOGRAVA_MCP_PORT: '80' }).status, 1);
  assert.match(run({ PONTOGRAVA_MCP_TRUST_PROXY: '1', PONTOGRAVA_MCP_HOST: '0.0.0.0' }).stderr, /Sem TLS|TRUST_PROXY/);
  assert.equal(run({ PONTOGRAVA_MCP_PORT: 'abc' }).status, 1);
  assert.match(run({ PONTOGRAVA_TLS_CERT: '/x.pem' }).stderr, /juntos/);
  assert.equal(run({ PONTOGRAVA_ROOT: '/nao/existe' }).status, 1);
});

test('processo real com TLS: sobe, atende com a chave e encerra quando o processo pai morre', { skip: !hasOpenssl }, async () => {
  const c = makeCert();
  const f = makeFixture();
  const keyFile = path.join(f.base, 'mcp-key.json');
  writeFileSync(keyFile, JSON.stringify({ version: 1, sha256: sha(KEY) }));
  const parent = spawn('sleep', ['2']);
  const port = 20000 + Math.floor(Math.random() * 20000);
  const child = runMain({
    PONTOGRAVA_ROOT: f.root,
    PONTOGRAVA_HISTORY: f.historyPath,
    PONTOGRAVA_MCP_KEY_FILE: keyFile,
    PONTOGRAVA_MCP_PORT: String(port),
    PONTOGRAVA_TLS_CERT: c.cert,
    PONTOGRAVA_TLS_KEY: c.key,
    PONTOGRAVA_PARENT_PID: String(parent.pid),
    PONTOGRAVA_PARENT_POLL_MS: '300'
  });
  closers.push(() => child.kill());
  let stderr = '';
  child.stderr.on('data', (d) => (stderr += d));
  const exited = new Promise((resolve) => child.on('exit', (code) => resolve(code)));
  const started = Date.now();
  while (!/pronto https/.test(stderr) && Date.now() - started < 8000) await new Promise((r) => setTimeout(r, 50));
  assert.match(stderr, /pronto https:\/\/127\.0\.0\.1:\d+\/mcp/);
  const { readFileSync } = await import('node:fs');
  const r = await request({ port }, { headers: good(), body: rpc('tools/list'), ca: readFileSync(c.cert) });
  assert.equal(r.status, 200);
  assert.ok(!stderr.includes(KEY), 'a chave nunca aparece nos logs');
  assert.equal(await Promise.race([exited, new Promise((r) => setTimeout(() => r('não encerrou'), 6000))]), 0); // pai (sleep 2) morreu
});

test('local (stdio) e remoto (HTTP do túnel) rodam juntos, com a mesma pasta e a mesma chave', async () => {
  const f = makeFixture();
  const keyFile = path.join(f.base, 'mcp-key.json');
  writeFileSync(keyFile, JSON.stringify({ version: 1, sha256: sha(KEY) }));
  const env = { PATH: process.env.PATH, PONTOGRAVA_ROOT: f.root, PONTOGRAVA_HISTORY: f.historyPath, PONTOGRAVA_MCP_KEY_FILE: keyFile };

  // remoto: o mesmo processo que o app sobe no modo túnel (loopback, sem TLS, IP pelo proxy)
  const port = 20000 + Math.floor(Math.random() * 20000);
  const http = runMain({ ...env, PONTOGRAVA_MCP_PORT: String(port), PONTOGRAVA_MCP_TRUST_PROXY: '1' });
  closers.push(() => http.kill());
  await new Promise((resolve, reject) => {
    http.stderr.on('data', (d) => String(d).includes('pronto http://') && resolve());
    http.on('exit', () => reject(new Error('servidor HTTP saiu')));
  });

  // local: o processo stdio que um agente no próprio Mac sobe
  const local = new Client({ name: 'local', version: '0' });
  await local.connect(new StdioClientTransport({ command: process.execPath, args: [path.join(path.dirname(entry), 'index.js')], env: { ...env, PONTOGRAVA_MCP_KEY: KEY }, stderr: 'pipe' }));
  const remote = new Client({ name: 'remoto', version: '0' });
  await remote.connect(new StreamableHTTPClientTransport(new URL(`http://127.0.0.1:${port}/mcp`), { requestInit: { headers: { Authorization: `Bearer ${KEY}` } } }));

  const ask = (c) => c.callTool({ name: 'list_meetings', arguments: { limit: 1 } });
  const results = await Promise.all([ask(local), ask(remote), ask(local), ask(remote)]);
  for (const r of results) assert.equal(r.structuredContent.meetings[0].id, 'Reuniao_2026-10-03_10-00-00');
  await Promise.all([local.close(), remote.close()]);
});
