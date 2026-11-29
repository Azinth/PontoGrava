#!/usr/bin/env node
import { readFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { isIP } from 'node:net';
import { pathToFileURL } from 'node:url';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { loadConfig } from './config.js';
import { createServer } from './index.js';

export const MAX_BODY = 1024 * 1024;
export const FAIL_LIMIT = 10; // falhas de autenticação por IP...
export const FAIL_WINDOW_MS = 60_000; // ...nesta janela
const MCP_PATH = '/mcp';

export const isLoopback = (host) => ['127.0.0.1', '::1', 'localhost'].includes(host);

function reply(res, status, message, headers = {}) {
  if (res.headersSent) return res.end();
  res.writeHead(status, {
    'Content-Type': 'application/json',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    ...headers
  });
  res.end(JSON.stringify({ error: message }));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY) return reject(Object.assign(new Error('grande'), { tooLarge: true }));
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

// Servidor MCP por HTTP(S), sem estado (um McpServer por requisição) e SÓ LEITURA:
// o app mantém o historico.json aberto, então escritas remotas nunca fariam sentido.
// `tls` ausente só é aceito em loopback (checado em main()).
export function createHttpServer(config, { tls, allowedOrigins = [], trustProxy = false } = {}) {
  const failures = new Map();
  const throttled = (ip) => {
    const f = failures.get(ip);
    return !!f && f.reset > Date.now() && f.count >= FAIL_LIMIT;
  };
  const recordFailure = (ip) => {
    const now = Date.now();
    if (failures.size > 1000) {
      for (const [k, v] of failures) if (v.reset <= now) failures.delete(k);
      if (failures.size > 10_000) failures.clear(); // ponytail: sob ataque de muitos IPs só zera o contador
    }
    const f = failures.get(ip);
    if (!f || f.reset <= now) failures.set(ip, { count: 1, reset: now + FAIL_WINDOW_MS });
    else f.count++;
  };

  async function handle(req, res) {
    // Atrás do túnel (ngrok em loopback) todo pedido chega de 127.0.0.1: o IP real vem do
    // X-Forwarded-For, senão um atacante esgotaria o limite de falhas do agente legítimo.
    // Só o ÚLTIMO item vale: é o que o túnel acrescenta; os anteriores o cliente pode forjar.
    const forwarded = trustProxy ? String(req.headers['x-forwarded-for'] ?? '').split(',').pop().trim() : undefined;
    const ip = (isIP(forwarded) ? forwarded : req.socket.remoteAddress) ?? 'desconhecido';
    if (throttled(ip)) return reply(res, 429, 'Muitas tentativas inválidas. Aguarde um minuto.', { 'Retry-After': '60' });

    if (new URL(req.url ?? '/', 'http://x').pathname !== MCP_PATH) return reply(res, 404, 'não encontrado.');
    if (req.method !== 'POST') return reply(res, 405, 'método não permitido.', { Allow: 'POST' });

    // Spec MCP: validar Origin contra DNS rebinding. Agentes não são navegadores e não enviam Origin.
    const origin = req.headers.origin;
    if (origin !== undefined && !allowedOrigins.includes(origin)) return reply(res, 403, 'origem não permitida.');

    const bearer = /^Bearer ([\x21-\x7e]{1,200})$/.exec(req.headers.authorization ?? '')?.[1];
    try {
      if (!bearer) throw new Error('sem chave');
      config.authorize(bearer);
    } catch {
      recordFailure(ip);
      return reply(res, 401, 'Chave MCP ausente, inválida ou revogada.', { 'WWW-Authenticate': 'Bearer' });
    }

    if (!/^application\/json\b/i.test(req.headers['content-type'] ?? '')) {
      return reply(res, 415, 'use Content-Type: application/json.');
    }
    if (Number(req.headers['content-length']) > MAX_BODY) {
      return reply(res, 413, 'corpo grande demais.', { Connection: 'close' });
    }

    let body;
    try {
      body = JSON.parse(await readBody(req));
    } catch (err) {
      if (err.tooLarge) {
        res.writeHead(413, { Connection: 'close', 'Content-Type': 'application/json' });
        return res.end(JSON.stringify({ error: 'corpo grande demais.' }), () => req.destroy());
      }
      return reply(res, 400, 'JSON inválido.');
    }

    // Cada requisição vê só leitura e a chave que ela mesma trouxe (revogação vale na hora).
    const perRequest = { ...config, write: false, authorize: () => config.authorize(bearer) };
    const server = createServer(perRequest);
    const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    res.on('close', () => {
      transport.close();
      server.close();
    });
    await server.connect(transport);
    await transport.handleRequest(req, res, body);
  }

  const handler = (req, res) => {
    res.setHeader('Cache-Control', 'no-store'); // transcrições nunca em cache de proxy
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.on('finish', () => console.error(`${req.socket.remoteAddress} ${req.method} ${res.statusCode}`)); // sem URL, corpo ou cabeçalhos
    handle(req, res).catch((err) => {
      console.error('erro interno:', err?.code ?? err?.name ?? 'desconhecido');
      reply(res, 500, 'Erro interno.');
    });
  };
  const server = tls ? https.createServer({ ...tls, minVersion: 'TLSv1.2' }, handler) : http.createServer(handler);
  server.requestTimeout = 30_000;
  server.headersTimeout = 10_000;
  server.keepAliveTimeout = 5_000;
  server.maxConnections = 64;
  return server;
}

function main(env) {
  const config = loadConfig(env, { checkKey: false });
  const host = env.PONTOGRAVA_MCP_HOST || '127.0.0.1';
  const port = Number(env.PONTOGRAVA_MCP_PORT || 8443);
  if (!Number.isInteger(port) || port < 1024 || port > 65535) throw new Error('PONTOGRAVA_MCP_PORT deve ficar entre 1024 e 65535.');

  const { PONTOGRAVA_TLS_CERT: certFile, PONTOGRAVA_TLS_KEY: keyFile } = env;
  if (!certFile !== !keyFile) throw new Error('Informe PONTOGRAVA_TLS_CERT e PONTOGRAVA_TLS_KEY juntos.');
  const tls = certFile ? { cert: readFileSync(certFile), key: readFileSync(keyFile) } : undefined;
  if (!tls && !isLoopback(host)) throw new Error('Sem TLS só é permitido escutar em 127.0.0.1.');

  const trustProxy = env.PONTOGRAVA_MCP_TRUST_PROXY === '1';
  if (trustProxy && (tls || !isLoopback(host))) throw new Error('PONTOGRAVA_MCP_TRUST_PROXY só vale sem TLS em 127.0.0.1.');

  const server = createHttpServer(config, {
    tls,
    trustProxy,
    allowedOrigins: (env.PONTOGRAVA_MCP_ALLOWED_ORIGINS || '').split(',').filter(Boolean)
  });
  server.on('error', (err) => {
    console.error(`pontograva-mcp-http: ${err.code === 'EADDRINUSE' ? `porta ${port} em uso.` : err.message}`);
    process.exit(1);
  });
  server.listen(port, host, () => {
    console.error(`pontograva-mcp-http pronto ${tls ? 'https' : 'http'}://${host}:${port}${MCP_PATH}`);
  });

  // Se o app que nos subiu morrer, não deixamos uma porta aberta na rede.
  const parent = Number(env.PONTOGRAVA_PARENT_PID);
  const pollMs = Number(env.PONTOGRAVA_PARENT_POLL_MS) || 5000;
  if (parent > 1) {
    setInterval(() => {
      try {
        process.kill(parent, 0);
      } catch {
        process.exit(0);
      }
    }, pollMs);
  }
  process.on('SIGTERM', () => server.close(() => process.exit(0)));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    main(process.env);
  } catch (err) {
    console.error(`pontograva-mcp-http: ${err.message}`);
    process.exit(1);
  }
}
