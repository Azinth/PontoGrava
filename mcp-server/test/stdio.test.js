import assert from 'node:assert/strict';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { writeFileSync } from 'node:fs';
import path from 'node:path';
import { KEY, makeFixture, sha } from './helpers.js';

const entry = fileURLToPath(new URL('../src/index.js', import.meta.url));

test('processo real via stdio: stdout só tem protocolo e a escrita fica desligada por padrão', async () => {
  const f = makeFixture();
  const keyFile = path.join(f.base, 'mcp-key.json');
  writeFileSync(keyFile, JSON.stringify({ version: 1, sha256: sha(KEY) }));
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [entry],
    env: { PATH: process.env.PATH, PONTOGRAVA_ROOT: f.root, PONTOGRAVA_HISTORY: f.historyPath, PONTOGRAVA_MCP_KEY: KEY, PONTOGRAVA_MCP_KEY_FILE: keyFile },
    stderr: 'pipe'
  });
  const client = new Client({ name: 'test', version: '0' });
  await client.connect(transport); // qualquer lixo em stdout quebraria o handshake
  const { tools } = await client.listTools();
  assert.ok(tools.some((t) => t.name === 'search_meetings'));
  assert.ok(!tools.some((t) => t.name === 'trash_meeting'));
  const r = await client.callTool({ name: 'list_meetings', arguments: { limit: 1 } });
  assert.equal(r.structuredContent.meetings[0].id, 'Reuniao_2026-10-03_10-00-00');
  await client.close();
});

test('root inexistente: sai com erro claro', async () => {
  const { spawnSync } = await import('node:child_process');
  const r = spawnSync(process.execPath, [entry], { env: { PATH: process.env.PATH, PONTOGRAVA_ROOT: '/nao/existe', PONTOGRAVA_MCP_KEY_FILE: '/nao/existe.json' }, encoding: 'utf8' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Acesso MCP desativado|PONTOGRAVA_ROOT/);
  assert.equal(r.stdout, '');
});
