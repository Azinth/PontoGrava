import { execFileSync } from 'node:child_process';
import { createHash, timingSafeEqual } from 'node:crypto';
import { readFileSync, realpathSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import path from 'node:path';
import { UserError } from './safe-path.js';

function appIsRunning() {
  try {
    execFileSync('pgrep', ['-x', 'PontoGrava'], { stdio: 'ignore' });
    return true;
  } catch {
    return false; // pgrep sai com 1 quando não há processo
  }
}

// A chave é gerada no app (Ajustes > MCP). O app grava só o SHA-256 dela em mcp-key.json;
// o cliente MCP recebe a chave em PONTOGRAVA_MCP_KEY. Revogar no app apaga o arquivo.
// Lido a cada chamada, então a revogação vale mesmo para um servidor já em execução.
export function makeAuthorize(env) {
  const keyFile =
    env.PONTOGRAVA_MCP_KEY_FILE ||
    path.join(homedir(), 'Library', 'Application Support', 'PontoGrava', 'mcp-key.json');
  return function authorize(key = env.PONTOGRAVA_MCP_KEY) {
    let expected;
    try {
      expected = Buffer.from(JSON.parse(readFileSync(keyFile, 'utf8')).sha256, 'hex');
    } catch {
      throw new UserError('Acesso MCP desativado: gere uma chave no PontoGrava (Ajustes > MCP).');
    }
    const given = createHash('sha256')
      .update(typeof key === 'string' ? key : '')
      .digest();
    if (expected.length !== given.length || !timingSafeEqual(expected, given)) {
      throw new UserError('Chave MCP inválida ou revogada: gere outra no PontoGrava (Ajustes > MCP).');
    }
  };
}

// Tudo que o servidor toca é decidido aqui; o resto do código só recebe este objeto.
export function loadConfig(env = process.env, { checkKey = true } = {}) {
  const rawRoot = env.PONTOGRAVA_ROOT || path.join(homedir(), 'Documents', 'PontoGrava');
  let root;
  try {
    root = realpathSync(rawRoot);
    if (!statSync(root).isDirectory()) throw new Error('não é pasta');
  } catch {
    throw new Error('PONTOGRAVA_ROOT não existe ou não é uma pasta.');
  }
  const authorize = makeAuthorize(env);
  if (checkKey) authorize(); // stdio: sem chave válida o servidor nem sobe (HTTP confere por requisição)
  return {
    authorize,
    root,
    historyPath:
      env.PONTOGRAVA_HISTORY ||
      path.join(homedir(), 'Library', 'Application Support', 'PontoGrava', 'historico.json'),
    trashDir: env.PONTOGRAVA_TRASH_DIR || path.join(homedir(), '.Trash'),
    write: env.PONTOGRAVA_MCP_WRITE === '1',
    isAppRunning: appIsRunning
  };
}
