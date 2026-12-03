#!/usr/bin/env node
// LG ThinQ sign-in helper: gets a ThinQ v2 refresh token and stores it in your macOS Keychain.
//
//   node scripts/thinq-login.mjs --country NG --language en-NG
//
// Works with any sign-in method the LG account page offers (LG account, Google, Apple, Amazon, Facebook).
// The token is handed to the `security` tool on stdin, so it never appears on screen, in your shell
// history or in the process list. Requires Node 18+ and macOS.
//
// This uses LG's unofficial ThinQ v2 API, the same one the LG ThinQ mobile app uses. Not affiliated with LG.
import { createHmac, randomUUID } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import * as readline from 'node:readline/promises';

const arg = (name, fallback) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 && process.argv[i + 1] ? process.argv[i + 1] : (process.env[name.toUpperCase()] || fallback);
};
const COUNTRY = arg('country', 'US').toUpperCase();
const LANG = arg('language', `en-${COUNTRY}`);
const SERVICE = 'lg-thinq-refresh', ACCOUNT = 'ac-widget';

// Public constants of the LG ThinQ Android app (also used by open-source projects such as wideq / ThinQ2-python).
const CLIENT_ID = 'LGAO221A02', OAUTH_SECRET = 'c053c2a6ddeb7ad97cb0eed0dcb31cf8';
const API_KEY = 'VGhpblEyLjAgU0VSVklDRQ==', APP_CLIENT_ID = 'c713ea8e50f657534ff8b9d373dfebfc2ed70b88285c26b8ade49868c0b164d9';

const rfc2822 = (d = new Date()) => {
  const D = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'], M = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const p = n => String(n).padStart(2, '0');
  return `${D[d.getUTCDay()]}, ${p(d.getUTCDate())} ${M[d.getUTCMonth()]} ${d.getUTCFullYear()} ${p(d.getUTCHours())}:${p(d.getUTCMinutes())}:${p(d.getUTCSeconds())} +0000`;
};
const sign = (msg) => createHmac('sha1', Buffer.from(OAUTH_SECRET)).update(msg).digest('base64');
async function json(res) { const t = await res.text(); try { return JSON.parse(t); } catch { return { _status: res.status }; } }
const fail = (msg) => { console.error('\n✗ ' + msg); process.exit(1); };

// 1. Ask LG which account servers serve this country.
const gateway = (await json(await fetch('https://route.lgthinq.com:46030/v1/service/application/gateway-uri', { headers: {
  'x-api-key': API_KEY, 'x-thinq-app-ver': '3.6.1200', 'x-thinq-app-type': 'NUTS', 'x-thinq-app-level': 'PRD', 'x-thinq-app-os': 'ANDROID',
  'x-thinq-app-logintype': 'LGE', 'x-service-code': 'SVC202', 'x-country-code': COUNTRY, 'x-language-code': LANG, 'x-service-phase': 'OP',
  'x-origin': 'app-native', 'x-message-id': randomUUID().replace(/-/g, ''), 'x-client-id': APP_CLIENT_ID, 'Accept': 'application/json' } }))).result;
if (!gateway?.empSpxUri) fail(`LG didn't recognise country "${COUNTRY}" / language "${LANG}". Use the values from your LG ThinQ app.`);

const spx = new URL(gateway.empSpxUri.endsWith('/') ? gateway.empSpxUri : gateway.empSpxUri + '/');
const callback = new URL('login/iabClose', spx).href;
const login = new URL('login/signIn', spx);
login.host = 'us.m.lgaccount.com';   // the global sign-in page; it redirects back to your region
for (const [k, v] of Object.entries({ country: COUNTRY, language: LANG, client_id: CLIENT_ID, svc_list: 'SVC202', svc_integrated: 'Y',
  show_thirdparty_login: 'LGE,MYLG,GGL,AMZ,FBK,APPL', division: 'ha', callback_url: callback, oauth2State: randomUUID().replace(/-/g, ''),
  show_select_country: 'N' })) login.searchParams.set(k, v);

// 2. You sign in in your browser; LG redirects to a page whose address contains a one-time code.
console.log(`\nLG ThinQ sign-in (${COUNTRY}, ${LANG})\n`);
console.log('1) Open this link in your browser and sign in the way you normally sign in to LG ThinQ:\n\n' + login.href + '\n');
console.log(`2) After signing in the browser lands on ${spx.host}/…/login/iabClose (the page may be blank or show an error).`);
console.log('   Copy the FULL address from the address bar and paste it here.\n');
const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
const pasted = (await rl.question('Paste URL: ')).trim();
rl.close();

let url;
try { url = new URL(pasted); } catch { fail('That was not a URL. Run the command again.'); }
const params = Object.fromEntries(url.searchParams);
if (url.hash.length > 1) Object.assign(params, Object.fromEntries(new URLSearchParams(url.hash.slice(1))));

// 3. Exchange the code for a refresh token.
async function exchange(code, redirectUri) {
  const base = params.oauth2_backend_url
    ? (params.oauth2_backend_url.endsWith('/') ? params.oauth2_backend_url : params.oauth2_backend_url + '/')
    : `https://${COUNTRY.toLowerCase()}.lgeapi.com/`;
  const ts = rfc2822(), body = new URLSearchParams({ code, grant_type: 'authorization_code', redirect_uri: redirectUri }).toString();
  const r = await json(await fetch(base + 'oauth/1.0/oauth2/token', { method: 'POST', body, headers: {
    'x-lge-app-os': 'ADR', 'x-lge-appkey': CLIENT_ID, 'x-lge-oauth-signature': sign(`/oauth/1.0/oauth2/token?${body}\n${ts}`),
    'x-lge-oauth-date': ts, 'Accept': 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' } }));
  return r.refresh_token || null;
}

let refresh = params.refresh_token || null;
if (!refresh && params.code) refresh = (await exchange(params.code, 'lgaccount.lgsmartthinq:/')) || (await exchange(params.code, callback));
if (!refresh) fail('LG did not return a token. The code in the URL is single-use and expires quickly: run the command again and paste the URL right away.');

// 4. Store it in the Keychain without ever printing it.
const r = spawnSync('security', ['-i'], { input: `add-generic-password -U -s ${SERVICE} -a ${ACCOUNT} -w ${refresh}\n`, stdio: ['pipe', 'ignore', 'pipe'] });
const saved = spawnSync('security', ['find-generic-password', '-s', SERVICE, '-a', ACCOUNT], { stdio: 'ignore' }).status === 0;
if (!saved) fail('Could not save to the Keychain: ' + r.stderr.toString());
console.log(`\n✓ Saved to your login Keychain (service "${SERVICE}", account "${ACCOUNT}"). The token was not shown or written anywhere else.`);
