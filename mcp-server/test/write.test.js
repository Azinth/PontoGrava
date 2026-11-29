import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { safeFolderName } from '../src/tools-write.js';
import { call, connect, makeFixture } from './helpers.js';

const history = (p) => JSON.parse(readFileSync(p, 'utf8'));
const withWrite = (f, over = {}) => ({ ...f.config, write: true, ...over });

test('safeFolderName: mesmas regras do app, rejeita o que o app trocaria por "Reunião"', () => {
  assert.deepEqual(safeFolderName('  A/B:C  '), { title: 'A/B:C', name: 'A-B-C' });
  assert.equal(safeFolderName('a\n\nb').name, 'a-b');
  for (const bad of ['', '   ', '.', '..', '.oculto', 'x'.repeat(201)]) assert.throws(() => safeFolderName(bad), /inválido|longo/, bad);
});

test('tools de escrita: anotações e destructiveHint', async () => {
  const f = makeFixture();
  const tools = (await (await connect(withWrite(f))).listTools()).tools;
  const byName = Object.fromEntries(tools.map((t) => [t.name, t.annotations]));
  assert.equal(byName.trash_meeting.destructiveHint, true);
  assert.equal(byName.rename_meeting.destructiveHint, false);
  assert.equal(byName.rename_meeting.readOnlyHint, false);
});

test('rename_meeting: dry_run por padrão não altera nada', async () => {
  const f = makeFixture();
  const c = await connect(withWrite(f));
  const before = readFileSync(f.historyPath, 'utf8');
  const r = await call(c, 'rename_meeting', { id: 'SYNC dia 03-09-2026', new_name: 'Novo / nome' });
  assert.equal(r.structuredContent.dryRun, true);
  assert.equal(r.structuredContent.to, 'Novo - nome');
  assert.ok(existsSync(path.join(f.root, 'SYNC dia 03-09-2026')));
  assert.ok(!existsSync(path.join(f.root, 'Novo - nome')));
  assert.equal(readFileSync(f.historyPath, 'utf8'), before);
});

test('rename_meeting: executa, atualiza o histórico e preserva campos', async () => {
  const f = makeFixture();
  const c = await connect(withWrite(f));
  const r = await call(c, 'rename_meeting', { id: 'SYNC dia 03-09-2026', new_name: 'Planejamento', dry_run: false });
  assert.equal(r.isError, undefined);
  assert.equal(r.structuredContent.historyUpdated, true);
  assert.ok(existsSync(path.join(f.root, 'Planejamento', 'transcricao.txt')));
  assert.ok(!existsSync(path.join(f.root, 'SYNC dia 03-09-2026')));
  const rec = history(f.historyPath).find((x) => x.title === 'Planejamento');
  assert.equal(rec.folderPath, path.join(f.root, 'Planejamento'));
  assert.equal(rec.transcriptPath, path.join(f.root, 'Planejamento', 'transcricao.txt'));
  assert.equal(rec.campoDesconhecido, 'preservar');
  assert.ok(existsSync(`${f.historyPath}.mcp-backup`));
  assert.equal(history(`${f.historyPath}.mcp-backup`).length, 4);
});

test('rename_meeting: recusas (destino existe, app aberto, transcrevendo, nome ruim, symlink)', async () => {
  const f = makeFixture();
  const c = await connect(withWrite(f));
  const run = (id, new_name) => call(c, 'rename_meeting', { id, new_name, dry_run: false });
  assert.match((await run('SYNC dia 03-09-2026', 'Reuniao_2026-10-01_10-00-00')).content[0].text, /já existe/);
  assert.match((await run('Reuniao_2026-10-02_10-00-00', 'Outro')).content[0].text, /transcrição/);
  assert.equal((await run('SYNC dia 03-09-2026', '..')).isError, true);
  assert.equal((await run('../outside', 'x')).isError, true);
  assert.equal((await run('Reuniao_2026-12-01_00-00-00', 'x')).isError, true);
  assert.ok(existsSync(path.join(f.root, 'SYNC dia 03-09-2026')));

  const running = await connect(withWrite(f, { isAppRunning: () => true }));
  const r = await call(running, 'rename_meeting', { id: 'SYNC dia 03-09-2026', new_name: 'Z', dry_run: false });
  assert.match(r.content[0].text, /Feche o PontoGrava/);
  assert.ok(existsSync(path.join(f.root, 'SYNC dia 03-09-2026')));
});

test('trash_meeting: exige dry_run=false e confirm=true; move para a lixeira e limpa o histórico', async () => {
  const f = makeFixture();
  const c = await connect(withWrite(f));
  const id = 'Reuniao_2026-10-03_10-00-00';
  assert.equal((await call(c, 'trash_meeting', { id })).structuredContent.dryRun, true);
  assert.ok(existsSync(path.join(f.root, id)));
  assert.match((await call(c, 'trash_meeting', { id, dry_run: false })).content[0].text, /confirm=true/);
  assert.ok(existsSync(path.join(f.root, id)));

  const r = await call(c, 'trash_meeting', { id, dry_run: false, confirm: true });
  assert.equal(r.structuredContent.historyUpdated, true);
  assert.ok(!existsSync(path.join(f.root, id)));
  assert.ok(existsSync(path.join(f.base, 'Trash', id, 'transcricao.txt'))); // recuperável, não apagado
  assert.ok(!history(f.historyPath).some((x) => x.folderPath.endsWith(id)));
});

test('trash_meeting: nome repetido na lixeira ganha sufixo e app aberto bloqueia', async () => {
  const f = makeFixture();
  const { mkdirSync } = await import('node:fs');
  mkdirSync(path.join(f.base, 'Trash', 'Reuniao_2026-10-03_10-00-00'), { recursive: true });
  const c = await connect(withWrite(f));
  const r = await call(c, 'trash_meeting', { id: 'Reuniao_2026-10-03_10-00-00', dry_run: false, confirm: true });
  assert.equal(r.structuredContent.to, 'Reuniao_2026-10-03_10-00-00 (2)');

  const running = await connect(withWrite(f, { isAppRunning: () => true }));
  const blocked = await call(running, 'trash_meeting', { id: 'SYNC dia 03-09-2026', dry_run: false, confirm: true });
  assert.match(blocked.content[0].text, /Feche o PontoGrava/);
  assert.ok(existsSync(path.join(f.root, 'SYNC dia 03-09-2026')));
});
