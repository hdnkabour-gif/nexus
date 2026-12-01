// Readiness probe of the mock Brevo, run in a host-network container (the namespace the app runs share):
// which addresses listen on :443 (from /proc/net/tcp*), and does a TLS request with the run's test CA succeed
// within 3 s. Prints {"ready":bool,"listen":[hex addresses]}; never hangs.
const fs = require('fs'); const https = require('https');
const listen = new Set();
for (const f of ['/proc/net/tcp', '/proc/net/tcp6']) {
  try {
    for (const line of fs.readFileSync(f, 'utf8').trim().split('\n').slice(1)) {
      const p = line.trim().split(/\s+/); const [addr, port] = p[1].split(':');
      if (p[3] === '0A' && parseInt(port, 16) === 443) listen.add(addr);
    }
  } catch (e) { /* file absent: reported as no listener */ }
}
const done = (ready) => { console.log(JSON.stringify({ ready, listen: [...listen] })); process.exit(0); };
setTimeout(() => done(false), 4000).unref();
const req = https.get({ host: 'api.brevo.com', port: 443, path: '/', ca: fs.readFileSync('/m/ca.crt'), timeout: 3000 }, (r) => { r.resume(); done(true); });
req.on('timeout', () => { req.destroy(); done(false); });
req.on('error', () => done(false));
