import { ResourceTemplate } from '@modelcontextprotocol/sdk/server/mcp.js';
import { readMeetingText, readReportText, scanMeetings } from './meetings.js';
import { listReports, resolveReport, UserError } from './safe-path.js';
import { UNTRUSTED } from './tools-read.js';

const LIST_LIMIT = 100;
const one = (v) => (Array.isArray(v) ? v[0] : v);
// Variáveis do template chegam com %XX; o id decodificado ainda passa por safe-path.
const decode = (s) => {
  try {
    return decodeURIComponent(one(s));
  } catch {
    throw new UserError('uri inválida.');
  }
};

export function registerResources(server, config) {
  for (const [kind, mimeType] of [['summary', 'text/markdown'], ['transcript', 'text/plain']]) {
    server.registerResource(
      `meeting-${kind}`,
      new ResourceTemplate(`pontograva://meeting/{id}/${kind}`, {
        list: () => (config.authorize(), {
          resources: scanMeetings(config)
            .filter((m) => (kind === 'summary' ? m.hasSummary : m.hasTranscript))
            .slice(0, LIST_LIMIT)
            .map((m) => ({
              uri: `pontograva://meeting/${encodeURIComponent(m.id)}/${kind}`,
              name: `${m.date} · ${m.title} (${kind})`,
              mimeType
            }))
        })
      }),
      { title: kind === 'summary' ? 'Resumo da reunião' : 'Transcrição da reunião', description: UNTRUSTED, mimeType },
      (uri, { id }) => (config.authorize(), {
        contents: [{ uri: uri.href, mimeType, text: readMeetingText(config, decode(id), kind, 0, 1000).text }]
      })
    );
  }

  server.registerResource(
    'weekly-report',
    new ResourceTemplate('pontograva://reports/{name}', {
      list: () => (config.authorize(), {
        resources: listReports(config.root).map((n) => ({
          uri: `pontograva://reports/${encodeURIComponent(n)}`,
          name: n,
          mimeType: 'text/plain'
        }))
      })
    }),
    { title: 'Report semanal', description: UNTRUSTED, mimeType: 'text/plain' },
    (uri, { name }) => (config.authorize(), {
      contents: [{ uri: uri.href, mimeType: 'text/plain', text: readReportText(resolveReport(config.root, decode(name))).text }]
    })
  );
}
