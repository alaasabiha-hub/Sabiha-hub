import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../tools/qa-invoice-portal-site/', import.meta.url);
const html = await readFile(new URL('index.html', root), 'utf8');
const js = await readFile(new URL('portal.js', root), 'utf8');
const headers = await readFile(new URL('_headers', root), 'utf8');

assert.match(html, /id="login-form"/);
assert.match(html, /id="invoice-panel" hidden/);
assert.match(html, /meta name="referrer" content="no-referrer"/);
assert.match(js, /\/rest\/v1\/rpc\/resolve_invoice_document/);
assert.match(js, /Authorization: 'Bearer ' \+ accessToken/);
assert.match(js, /history\.replaceState\(null, '', location\.pathname\)/);
assert.match(js, /sabiha-invoice:\/\/invoice/);
assert.match(js, /textContent/);
assert.doesNotMatch(js, /localStorage|sessionStorage|innerHTML|console\.log/);
assert.match(headers, /Cache-Control: no-store/);
assert.match(headers, /frame-ancestors 'none'/);
assert.match(headers, /connect-src https:\/\/aspijgoujajgyfgvdcav\.supabase\.co/);
assert.doesNotMatch(headers, /connect-src[^\n]*https:\/\/[^ ;]*production/i);

console.log('QA invoice portal static security checks passed.');
