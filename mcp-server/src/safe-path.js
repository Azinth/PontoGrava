import { lstatSync, readdirSync, realpathSync, statSync } from 'node:fs';
import path from 'node:path';

// Erro que pode ser mostrado ao cliente (mensagem curta, sem caminho absoluto).
export class UserError extends Error {}

// Único arquivo de texto que o servidor lê dentro de uma reunião.
export const MEETING_FILES = Object.freeze({
  transcript: 'transcricao.txt',
  summary: 'resumo.md'
});
export const MANIFEST = path.join('.discord', 'manifest.json');
export const REPORTS_DIR = 'reports-semanais';

const MAX_ID = 200;

export function assertMeetingId(id) {
  if (
    typeof id !== 'string' ||
    id.length === 0 ||
    id.length > MAX_ID ||
    /[/\\\0]/.test(id) ||
    id.startsWith('.') // cobre ".", ".." e pastas ocultas (.discord, .pontograva-renomeando-*)
  ) {
    throw new UserError('id de reunião inválido.');
  }
}

function isInside(parent, child) {
  return child === parent || child.startsWith(parent + path.sep);
}

// id -> pasta real da reunião. Só aceita filho direto do root (symlink para fora é recusado).
export function resolveMeetingDir(root, id) {
  assertMeetingId(id);
  let real;
  try {
    real = realpathSync(path.join(root, id));
  } catch {
    throw new UserError('reunião não encontrada.');
  }
  if (path.dirname(real) !== root || !statSync(real).isDirectory()) {
    throw new UserError('reunião não encontrada.');
  }
  return real;
}

// Arquivo de dentro de `dir` (relativo, vindo de allowlist). Retorna null se não existir.
export function resolveFile(dir, relative) {
  const candidate = path.join(dir, relative);
  let real;
  try {
    lstatSync(candidate);
    real = realpathSync(candidate);
  } catch {
    return null;
  }
  if (!isInside(dir, real) || !statSync(real).isFile()) {
    throw new UserError('arquivo fora da pasta da reunião.');
  }
  return real;
}

// Nome de relatório: precisa ser exatamente uma entrada listada em reports-semanais/.
export function resolveReport(root, name) {
  const dir = path.join(root, REPORTS_DIR);
  let entries;
  try {
    entries = readdirSync(dir);
  } catch {
    throw new UserError('relatório não encontrado.');
  }
  if (typeof name !== 'string' || !name.endsWith('.txt') || !entries.includes(name)) {
    throw new UserError('relatório não encontrado.');
  }
  const real = resolveFile(realpathSync(dir), name);
  if (!real) throw new UserError('relatório não encontrado.');
  return real;
}

export function listReports(root) {
  try {
    return readdirSync(path.join(root, REPORTS_DIR))
      .filter((n) => n.endsWith('.txt') && !n.startsWith('.'))
      .sort();
  } catch {
    return [];
  }
}
