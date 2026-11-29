import assert from 'node:assert/strict';
import { test } from 'node:test';
import { assertMeetingId, resolveFile, resolveMeetingDir } from '../src/safe-path.js';
import { MAX_OUTPUT_BYTES } from '../src/meetings.js';
import { call, connect, GUILD_ID, makeFixture, USER_ID } from './helpers.js';

test('safe-path: ids maliciosos e symlinks são recusados', () => {
  const { root } = makeFixture();
  for (const bad of ['', '..', '.', '../outside', 'a/b', 'a\\b', 'a\0b', '.oculta', 'x'.repeat(201), null, 5]) {
    assert.throws(() => assertMeetingId(bad), /inválido/, String(bad));
  }
  assert.throws(() => resolveMeetingDir(root, 'Reuniao_2026-12-01_00-00-00'), /não encontrada/); // symlink para fora
  assert.throws(() => resolveMeetingDir(root, 'nao-existe'), /não encontrada/);
  assert.ok(resolveMeetingDir(root, 'SYNC dia 03-09-2026').endsWith('SYNC dia 03-09-2026'));
  const meet = resolveMeetingDir(root, 'Reuniao_2026-10-01_10-00-00');
  assert.throws(() => resolveFile(meet, 'resumo.md'), /fora da pasta/); // arquivo-symlink para fora
  assert.equal(resolveFile(meet, 'nao-existe.md'), null);
});

test('list_meetings: ordem, filtros, paginação e pastas ignoradas', async () => {
  const { config } = makeFixture();
  const c = await connect(config);
  const all = (await call(c, 'list_meetings')).structuredContent;
  assert.deepEqual(all.meetings.map((m) => m.id), [
    'Reuniao_2026-10-03_10-00-00',
    'Reuniao_2026-10-02_10-00-00',
    'Reuniao_2026-10-01_10-00-00',
    'SYNC dia 03-09-2026',
    'Discord_2026-08-15_15-51-19'
  ]); // sem outputs, .oculta, reports-semanais nem symlink para fora
  assert.equal(all.total, 5);
  assert.equal(all.meetings[2].hasSummary, false); // resumo.md é symlink para fora: conta como ausente

  const p1 = (await call(c, 'list_meetings', { limit: 2 })).structuredContent;
  assert.equal(p1.meetings.length, 2);
  const p2 = (await call(c, 'list_meetings', { limit: 2, cursor: p1.nextCursor })).structuredContent;
  assert.equal(p2.meetings[0].id, 'Reuniao_2026-10-01_10-00-00');

  const discord = (await call(c, 'list_meetings', { type: 'discord' })).structuredContent;
  assert.equal(discord.total, 1);
  const range = (await call(c, 'list_meetings', { since: '2026-09-01', until: '2026-09-30' })).structuredContent;
  assert.deepEqual(range.meetings.map((m) => m.id), ['SYNC dia 03-09-2026']);

  const bad = await call(c, 'list_meetings', { cursor: 'lixo' });
  assert.equal(bad.isError, true);
  assert.equal((await call(c, 'list_meetings', { limit: 101 })).isError, true); // validação do schema
});

test('get_meeting: não vaza IDs do Discord nem caminhos', async () => {
  const { config, root } = makeFixture();
  const c = await connect(config);
  const r = await call(c, 'get_meeting', { id: 'Discord_2026-08-15_15-51-19' });
  const raw = JSON.stringify(r);
  assert.deepEqual(r.structuredContent.discord, { channelName: 'Sala 01', durationSeconds: 100, participants: ['Ana'] });
  assert.equal(r.structuredContent.hasAudio, true);
  for (const secret of [USER_ID, GUILD_ID, root, 'trackPath', '.wav']) assert.ok(!raw.includes(secret), secret);
});

test('read_transcript: paginação, envelope e quebra do envelope neutralizada', async () => {
  const { config } = makeFixture();
  const c = await connect(config);
  const r1 = (await call(c, 'read_transcript', { id: 'Discord_2026-08-15_15-51-19', limit: 2 })).structuredContent;
  assert.equal(r1.returnedLines, 2);
  assert.equal(r1.nextOffset, 2);
  assert.match(r1.text, /^<<<DADOS DA REUNIÃO/);
  assert.equal(r1.text.match(/<<<FIM DOS DADOS DA REUNIÃO>>>/g).length, 1); // só o fecho legítimo
  const r2 = (await call(c, 'read_transcript', { id: 'Discord_2026-08-15_15-51-19', offset: 2 })).structuredContent;
  assert.equal(r2.nextOffset, null);
  assert.ok(r2.text.includes('Ana: fim'));
});

test('read_*: erros não vazam caminhos e symlinks para fora são recusados', async () => {
  const { config, base } = makeFixture();
  const c = await connect(config);
  const a = await call(c, 'read_summary', { id: 'Reuniao_2026-10-01_10-00-00' }); // resumo.md é symlink para fora
  assert.equal(a.isError, true);
  assert.ok(!JSON.stringify(a).includes('SEGREDO') && !JSON.stringify(a).includes(base));
  for (const id of ['../outside', '/etc', 'Reuniao_2026-12-01_00-00-00']) {
    const r = await call(c, 'read_transcript', { id });
    assert.equal(r.isError, true, id);
    assert.ok(!JSON.stringify(r).includes('SEGREDO'));
  }
  assert.equal((await call(c, 'read_transcript', { id: 'SYNC dia 03-09-2026', offset: -1 })).isError, true);
});

test('read_transcript: teto de bytes por chamada', async () => {
  const { config, root } = makeFixture();
  const { writeFileSync } = await import('node:fs');
  const line = 'x'.repeat(1000);
  writeFileSync(`${root}/SYNC dia 03-09-2026/transcricao.txt`, Array(500).fill(line).join('\n'));
  const c = await connect(config);
  const r = (await call(c, 'read_transcript', { id: 'SYNC dia 03-09-2026', limit: 1000 })).structuredContent;
  assert.ok(Buffer.byteLength(r.text) < MAX_OUTPUT_BYTES + 500);
  assert.ok(r.nextOffset > 0 && r.nextOffset < 500);
});

test('search_meetings: sem acento/caixa, trechos limitados e cursor', async () => {
  const { config } = makeFixture();
  const c = await connect(config);
  const r = (await call(c, 'search_meetings', { query: 'ACAO' })).structuredContent;
  assert.equal(r.results.length, 1);
  assert.equal(r.results[0].id, 'Discord_2026-08-15_15-51-19');
  assert.match(r.notice, /não confiável/);

  const paged = (await call(c, 'search_meetings', { query: 'an', limit: 1 })).structuredContent;
  assert.equal(paged.results.length, 1);
  assert.ok(paged.nextCursor);
  assert.equal((await call(c, 'search_meetings', { query: 'a' })).isError, true); // < 2 caracteres
  const none = (await call(c, 'search_meetings', { query: 'SEGREDO' })).structuredContent;
  assert.equal(none.results.length, 0); // arquivo-symlink para fora é ignorado
});

test('weekly reports: só entradas listadas', async () => {
  const { config } = makeFixture();
  const c = await connect(config);
  const list = (await call(c, 'list_weekly_reports')).structuredContent;
  assert.deepEqual(list.reports, ['report-2026-09-21_a_2026-09-25.txt']);
  assert.match((await call(c, 'read_weekly_report', { name: list.reports[0] })).structuredContent.text, /Report da semana/);
  for (const name of ['../PontoGrava/x.txt', '../../etc/passwd', 'naolistado.txt', 'a.md']) {
    assert.equal((await call(c, 'read_weekly_report', { name })).isError, true, name);
  }
});

test('resources: lista, lê (id com espaço) e recusa traversal', async () => {
  const { config } = makeFixture();
  const c = await connect(config);
  const { resources } = await c.listResources();
  assert.ok(resources.some((r) => r.uri === 'pontograva://meeting/SYNC%20dia%2003-09-2026/summary'));
  const read = await c.readResource({ uri: 'pontograva://meeting/SYNC%20dia%2003-09-2026/transcript' });
  assert.match(read.contents[0].text, /acompanhamento/);
  const rep = await c.readResource({ uri: 'pontograva://reports/report-2026-09-21_a_2026-09-25.txt' });
  assert.match(rep.contents[0].text, /Report da semana/);
  await assert.rejects(c.readResource({ uri: 'pontograva://meeting/..%2Foutside/summary' }));
  await assert.rejects(c.readResource({ uri: 'pontograva://meeting/Reuniao_2026-12-01_00-00-00/summary' }));
});

test('tools de escrita não existem sem PONTOGRAVA_MCP_WRITE', async () => {
  const { config } = makeFixture();
  const names = (await (await connect(config)).listTools()).tools.map((t) => t.name);
  assert.ok(names.includes('list_meetings'));
  assert.ok(!names.includes('rename_meeting') && !names.includes('trash_meeting'));
  const tools = (await (await connect(config)).listTools()).tools;
  assert.ok(tools.every((t) => t.annotations?.readOnlyHint === true && t.annotations.openWorldHint === false));
});
