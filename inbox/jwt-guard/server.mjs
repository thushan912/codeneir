import http from 'node:http';
import { createRemoteJWKSet, jwtVerify } from 'jose';

const PORT = Number(process.env.PORT || 8080);
const UPSTREAM = process.env.UPSTREAM_URL || 'http://cypht:80';
const PUBLIC_HOSTNAME = process.env.PUBLIC_HOSTNAME || 'inbox.codeneir.com';
const HEALTH_PATH = process.env.HEALTH_PATH || '/__guard_health';
const DISABLED = String(process.env.GUARD_DISABLED || 'false').toLowerCase() === 'true';

const TEAM_DOMAIN = String(process.env.CF_ACCESS_TEAM_DOMAIN || '')
  .replace(/^https?:\/\//i, '')
  .replace(/\/+$/, '');
const AUD = String(process.env.CF_ACCESS_AUD || '').trim();

const upstreamUrl = new URL(UPSTREAM);
const upstreamPort = upstreamUrl.port || (upstreamUrl.protocol === 'https:' ? 443 : 80);
const upstreamModule = upstreamUrl.protocol === 'https:' ? await import('node:https') : http;

let JWKS = null;
let ISSUER = '';
if (TEAM_DOMAIN && AUD) {
  ISSUER = `https://${TEAM_DOMAIN}`;
  JWKS = createRemoteJWKSet(new URL(`${ISSUER}/cdn-cgi/access/certs`));
}

function sendJson(res, status, payload, extraHeaders = {}) {
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
    ...extraHeaders,
  });
  res.end(body);
}

function isInternalHealthRequest(req) {
  // Cloudflare adds Cf-Connecting-IP on public requests. The container health
  // check comes from inside the Docker network and does not carry it.
  return !req.headers['cf-connecting-ip'] && !req.headers['cf-access-jwt-assertion'];
}

const server = http.createServer(async (req, res) => {
  if (req.url === HEALTH_PATH) {
    if (!isInternalHealthRequest(req)) {
      return sendJson(res, 404, { error: 'Not found' });
    }
    return sendJson(res, 200, {
      ok: true,
      jwt: DISABLED ? 'disabled' : 'enabled',
      configured: Boolean(JWKS),
    });
  }

  if (!DISABLED) {
    if (!JWKS) {
      return sendJson(res, 503, { error: 'JWT guard is not configured' });
    }

    const token = req.headers['cf-access-jwt-assertion'];
    if (!token) {
      return sendJson(res, 401, { error: 'Missing Cloudflare Access JWT' });
    }

    try {
      await jwtVerify(token, JWKS, {
        issuer: ISSUER,
        audience: AUD,
      });
    } catch (err) {
      console.warn('Access JWT rejected:', err.code || err.message);
      return sendJson(res, 401, { error: 'Invalid Cloudflare Access JWT' });
    }
  }

  const headers = { ...req.headers };
  delete headers['cf-access-jwt-assertion'];
  delete headers['cf-access-authenticated-user-email'];

  headers.host = PUBLIC_HOSTNAME;
  headers['x-forwarded-host'] = PUBLIC_HOSTNAME;
  headers['x-forwarded-proto'] = 'https';
  const remote = req.socket.remoteAddress || '';
  headers['x-forwarded-for'] = headers['x-forwarded-for']
    ? `${headers['x-forwarded-for']}, ${remote}`
    : remote;

  const proxyReq = upstreamModule.request(
    {
      protocol: upstreamUrl.protocol,
      hostname: upstreamUrl.hostname,
      port: upstreamPort,
      path: req.url,
      method: req.method,
      headers,
    },
    (proxyRes) => {
      const responseHeaders = { ...proxyRes.headers };
      const contentType = String(responseHeaders['content-type'] || '');
      if (contentType.includes('text/html') || contentType.includes('application/json')) {
        responseHeaders['cache-control'] = 'no-store, no-cache, must-revalidate, private';
        responseHeaders['pragma'] = 'no-cache';
      }
      responseHeaders['x-content-type-options'] = 'nosniff';
      res.writeHead(proxyRes.statusCode || 502, responseHeaders);
      proxyRes.pipe(res);
    },
  );

  proxyReq.on('error', (err) => {
    console.error('Upstream request failed:', err.message);
    if (!res.headersSent) {
      sendJson(res, 502, { error: 'Bad gateway' });
    } else {
      res.destroy();
    }
  });

  req.pipe(proxyReq);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(
    `JWT guard listening on :${PORT} -> ${UPSTREAM} ` +
      `(jwt ${DISABLED ? 'disabled' : 'enabled'}, configured=${Boolean(JWKS)})`,
  );
});

function shutdown(signal) {
  console.log(`Received ${signal}, shutting down`);
  server.close(() => process.exit(0));
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
