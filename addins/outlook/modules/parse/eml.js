// Parseur .eml minimal maison (spec MD-6) : headers (dépliés, MIME words),
// From, Date, Subject, body texte / html / multipart. Pas de lib.
import { htmlToText, decodeEntities } from './html.js';

function decodeMimeWord(s) {
  // =?charset?B|Q?payload?=
  return s.replace(/=\?([\w-]+)\?([bBqQ])\?([^?]+)\?=/g, (_m, _cs, enc, payload) => {
    if (enc.toLowerCase() === 'b') {
      return Buffer.from(payload, 'base64').toString('utf-8');
    }
    // Q : underscore = espace, =XX = octet
    return payload
      .replace(/=([0-9a-f]{2})/gi, (_, h) => String.fromCharCode(parseInt(h, 16)))
      .replace(/_/g, ' ');
  });
}

export function parseEml(text) {
  const norm = String(text).replace(/\r\n/g, '\n');
  const blank = norm.indexOf('\n\n');
  const headerBlock = blank === -1 ? norm : norm.slice(0, blank);
  const rawBody = blank === -1 ? '' : norm.slice(blank + 2);

  // Dépliage des headers (continuation sur ligne indentée)
  const lines = headerBlock.split('\n').reduce((acc, line) => {
    if (/^[ \t]/.test(line) && acc.length > 0) acc[acc.length - 1] += ' ' + line.trim();
    else if (line.includes(':')) acc.push(line);
    return acc;
  }, []);
  const headers = {};
  for (const line of lines) {
    const i = line.indexOf(':');
    headers[line.slice(0, i).trim().toLowerCase()] = line.slice(i + 1).trim();
  }

  const subject = decodeMimeWord(headers['subject'] || '').trim();

  // From: Nom <addr>
  const from = headers['from'] || '';
  const m = from.match(/<([^>]+)>/);
  const senderEmail = m ? m[1].trim() : from.includes('@') ? from.trim() : '';
  const senderName = from
    .replace(/<[^>]*>/, '')
    .replace(/^"(.*)"\s*$/, '$1')
    .trim();

  let date = null;
  if (headers['date']) {
    const d = new Date(headers['date']);
    if (!Number.isNaN(d.getTime())) date = d;
  }

  const contentType = (headers['content-type'] || 'text/plain').toLowerCase();
  let body;
  if (contentType.includes('multipart/')) {
    body = multipartToText(rawBody, headers['content-type'] || '');
  } else if (contentType.includes('html')) {
    body = htmlToText(transfer(rawBody, headers['content-transfer-encoding'] || ''));
  } else {
    body = normalize(transfer(rawBody, headers['content-transfer-encoding'] || ''));
  }

  return { subject, senderName, senderEmail, date, body, attachmentCount: 0 };
}

function transfer(raw, cte) {
  if (!cte) return raw;
  if (cte.includes('base64')) {
    return Buffer.from(raw.replace(/\s+/g, ''), 'base64').toString('utf-8');
  }
  if (cte.includes('quoted-printable')) {
    return decodeEntities(
      raw.replace(/=\n/g, '').replace(/=([0-9a-f]{2})/gi, (_, h) =>
        String.fromCharCode(parseInt(h, 16))
      )
    );
  }
  return raw;
}

function multipartToText(body, contentType) {
  const bm = /boundary=("?)([^";]+)\1/i.exec(contentType);
  if (!bm) return htmlToText(body);
  const boundary = '--' + bm[2];
  const parts = body.split(boundary).slice(1, -1); // -1 : marqueur final "--"
  let plain = null;
  let html = null;
  for (const part of parts) {
    const pi = part.indexOf('\n\n');
    if (pi === -1) continue;
    const pHeaders = part.slice(0, pi);
    const pBody = part.slice(pi + 2);
    const pType = (pHeaders.match(/content-type:\s*([^\n]+)/i)?.[1] || '').toLowerCase();
    const pCte = (pHeaders.match(/content-transfer-encoding:\s*([^\n]+)/i)?.[1] || '').toLowerCase();
    const text = transfer(pBody.replace(/\n$/, ''), pCte);
    if (pType.includes('text/plain') && plain === null) plain = text;
    else if (pType.includes('text/html') && html === null) html = text;
  }
  if (plain !== null) return normalize(plain);
  if (html !== null) return htmlToText(html);
  return normalize(body);
}

function normalize(s) {
  return String(s)
    .replace(/[ \t]+\n/g, '\n')
    .replace(/[ \t]{2,}/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}
