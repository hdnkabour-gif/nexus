// Local HTTPS terminator for the production test only (self-signed, 127.0.0.1): forwards to the app
// with X-Forwarded-Proto=https, like Railway's edge. Usage: node tls-proxy.mjs <key> <cert> <listenPort> <targetPort>
import https from 'node:https'; import http from 'node:http'; import { readFileSync } from 'node:fs';
const [key, cert, listen, target] = process.argv.slice(2);
https.createServer({ key: readFileSync(key), cert: readFileSync(cert) }, (req, res) => {
  const up = http.request({ host: '127.0.0.1', port: +target, method: req.method, path: req.url, headers: { ...req.headers, 'x-forwarded-proto': 'https', 'x-forwarded-for': '127.0.0.1' } }, (r) => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
  up.on('error', () => { res.writeHead(502); res.end(); }); req.pipe(up);
}).listen(+listen, '127.0.0.1');
