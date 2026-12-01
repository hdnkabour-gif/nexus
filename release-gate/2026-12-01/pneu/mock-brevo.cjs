// Mock of Brevo's transactional e-mail API (POST /v3/smtp/email) over HTTPS, for the drill's MOCK mode and
// for the negative mail paths in every mode, so no real e-mail is ever sent by them. The behaviour comes
// from the api-key header, which is always a public mock value here (mock-ok, mock-401, mock-429,
// mock-timeout); a real key never reaches this server. Records one JSON line per request (no body text).
const https = require('https'); const fs = require('fs');
const dir = process.argv[2]; const port = Number(process.argv[3] || 443);
https.createServer({ key: fs.readFileSync(dir + '/mock.key'), cert: fs.readFileSync(dir + '/mock.crt') }, (req, res) => {
  let body = ''; req.on('data', (c) => { body += c; });
  req.on('end', () => {
    const key = String(req.headers['api-key'] || ''); let j = {}; try { j = JSON.parse(body); } catch (e) { /* recorded as no fields */ }
    const behaviour = /^mock-(ok|401|429|timeout)$/.test(key) ? key : 'unexpected-key';
    fs.appendFileSync(dir + '/requests.jsonl', JSON.stringify({ method: req.method, path: req.url, behaviour,
      to_count: (j.to || []).length, subject: j.subject || null }) + '\n');
    const send = (code, obj) => { res.writeHead(code, { 'content-type': 'application/json' }); res.end(JSON.stringify(obj)); };
    if (behaviour === 'mock-timeout') return;                       // never answers: the client times out
    if (behaviour === 'mock-401') return send(401, { code: 'unauthorized', message: 'Key not found' });
    if (behaviour === 'mock-429') return send(429, { code: 'too_many_requests', message: 'Daily limit reached' });
    if (behaviour === 'mock-ok') return send(201, { messageId: `<mock-${Date.now()}@smtp-relay.mailin.fr>` });
    return send(400, { code: 'invalid_parameter', message: 'unexpected key' });
  });
}).listen(port, '127.0.0.1');
