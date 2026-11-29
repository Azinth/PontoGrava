import { copyFileSync, existsSync, mkdirSync, renameSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { z } from 'zod';
import { readHistory } from './meetings.js';
import { resolveMeetingDir, UserError } from './safe-path.js';
import { guarded } from './tools-read.js';

// Mesmas regras de MeetingFileService.safeFolderName, mas rejeita em vez de cair em "Reunião".
export function safeFolderName(raw) {
  const title = raw.trim();
  const name = title
    .replace(/[/:\n\r\p{Cc}]/gu, '-')
    .replace(/-{2,}/g, '-')
    .trim();
  if (!title || !name || name.startsWith('.')) throw new UserError('nome inválido.');
  if (Buffer.byteLength(name) > 200) throw new UserError('nome longo demais.');
  return { title, name };
}

function assertCanWrite(config, id) {
  if (config.isAppRunning()) {
    // O app mantém historico.json em memória e o regrava a cada alteração: editar com ele aberto se perde.
    throw new UserError('Feche o PontoGrava antes de alterar reuniões (o app sobrescreveria o histórico).');
  }
  const record = readHistory(config).find((r) => r.folderPath === path.join(config.root, id));
  if (record && record.status === 'transcribing') {
    throw new UserError('reunião ainda em transcrição.');
  }
}

// Reescreve historico.json por inteiro, preservando campos desconhecidos; backup do original na 1ª vez.
function updateHistory(config, mutate) {
  const records = readHistory(config);
  if (records.length === 0) return false;
  const next = mutate(records);
  const backup = `${config.historyPath}.mcp-backup`;
  if (!existsSync(backup)) copyFileSync(config.historyPath, backup);
  const tmp = `${config.historyPath}.mcp-tmp`;
  writeFileSync(tmp, JSON.stringify(next, null, 2));
  renameSync(tmp, config.historyPath); // atômico, como o `.atomic` do app
  return true;
}

const relocate = (p, from, to) => (typeof p === 'string' && p.startsWith(from + path.sep) ? to + p.slice(from.length) : p);

function uniqueTrashPath(trashDir, name) {
  let candidate = path.join(trashDir, name);
  for (let n = 2; existsSync(candidate); n++) candidate = path.join(trashDir, `${name} (${n})`);
  return candidate;
}

function moveOrExplain(from, to) {
  try {
    renameSync(from, to);
  } catch (err) {
    if (err.code === 'EXDEV') throw new UserError('destino em outro volume; mova manualmente.');
    if (err.code === 'EPERM' || err.code === 'EACCES') throw new UserError('sem permissão do macOS para mover.');
    throw err;
  }
}

const WRITE = { readOnlyHint: false, idempotentHint: false, openWorldHint: false };

export function registerWriteTools(server, config) {
  const resultShape = { dryRun: z.boolean(), action: z.string(), from: z.string(), to: z.string().nullable(), historyUpdated: z.boolean() };
  const id = z.string().min(1).max(200).describe('Nome da pasta da reunião (de list_meetings).');
  const dryRun = z.boolean().default(true).describe('true (padrão) só mostra o que mudaria.');

  server.registerTool(
    'rename_meeting',
    {
      title: 'Renomear reunião',
      description:
        'Renomeia a pasta da reunião e atualiza o histórico do app. Por padrão é simulação (dry_run). Recusa se o app estiver aberto.',
      inputSchema: { id, new_name: z.string().min(1).max(200), dry_run: dryRun },
      outputSchema: resultShape,
      annotations: { title: 'Renomear reunião', destructiveHint: false, ...WRITE }
    },
    guarded(config, ({ id, new_name, dry_run }) => {
      const src = resolveMeetingDir(config.root, id);
      const { title, name } = safeFolderName(new_name);
      const dest = path.join(config.root, name);
      if (dest.toLowerCase() === src.toLowerCase() && dest !== src) throw new UserError('mudança só de caixa não suportada.');
      if (dest !== src && existsSync(dest)) throw new UserError('já existe uma pasta com esse nome.');
      assertCanWrite(config, id);
      if (dry_run || dest === src) return { dryRun: dry_run, action: 'rename', from: id, to: name, historyUpdated: false };

      renameSync(src, dest); // ponytail: checa-e-move sem trava; ok com um único processo escritor
      try {
        const historyUpdated = updateHistory(config, (records) =>
          records.map((r) =>
            r.folderPath !== src
              ? r
              : {
                  ...r,
                  title,
                  folderPath: dest,
                  audioPath: relocate(r.audioPath, src, dest),
                  transcriptPath: relocate(r.transcriptPath, src, dest),
                  summaryPath: relocate(r.summaryPath, src, dest)
                }
          )
        );
        return { dryRun: false, action: 'rename', from: id, to: name, historyUpdated };
      } catch (err) {
        renameSync(dest, src); // desfaz para não deixar app e disco divergentes
        throw err;
      }
    })
  );

  server.registerTool(
    'trash_meeting',
    {
      title: 'Mover reunião para a Lixeira',
      description:
        'Move a pasta inteira (áudio, transcrição, resumo) para a Lixeira e remove do histórico do app. Recuperável pela Lixeira. Por padrão é simulação; para executar use dry_run=false e confirm=true. Recusa se o app estiver aberto.',
      inputSchema: { id, dry_run: dryRun, confirm: z.boolean().default(false) },
      outputSchema: resultShape,
      annotations: { title: 'Mover reunião para a Lixeira', destructiveHint: true, ...WRITE }
    },
    guarded(config, ({ id, dry_run, confirm }) => {
      const src = resolveMeetingDir(config.root, id);
      assertCanWrite(config, id);
      if (dry_run) return { dryRun: true, action: 'trash', from: id, to: null, historyUpdated: false };
      if (!confirm) throw new UserError('para mover para a Lixeira, passe confirm=true.');

      mkdirSync(config.trashDir, { recursive: true });
      const dest = uniqueTrashPath(config.trashDir, id);
      moveOrExplain(src, dest);
      try {
        const historyUpdated = updateHistory(config, (records) => records.filter((r) => r.folderPath !== src));
        return { dryRun: false, action: 'trash', from: id, to: path.basename(dest), historyUpdated };
      } catch (err) {
        renameSync(dest, src);
        throw err;
      }
    })
  );
}
