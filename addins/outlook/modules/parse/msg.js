// Wrapper du msgreader vendé (vendor/msgreader.esm.js, ISC 1.0.1) :
// File/ArrayBuffer .msg binaire → { subject, senderName, senderEmail, date,
// body (texte), attachmentCount }.
import vendor from '../../vendor/msgreader.esm.js';
import { htmlToText } from './html.js';

// Le bundle exporte `default` = { default: MsgReader } (interop CJS du
// bundler) ; pattern d'interop pinned : mod.default ?? mod
const MsgReader = vendor.default ?? vendor;

export async function parseMsgFile(file) {
  const buf =
    file instanceof ArrayBuffer ? file : await (file.arrayBuffer ? file.arrayBuffer() : file);
  const d = new MsgReader(buf).getFileData();
  if (!d || d.error) throw new Error(d?.error || 'Fichier .msg illisible');
  return {
    subject: d.subject || '',
    senderName: d.senderName || d.recipients?.[0]?.name || '',
    senderEmail: d.senderEmailAddress || d.recipientEmailAddress || '',
    date: d.dateReceived ? new Date(d.dateReceived) : null,
    body: bodyToText(d.body),
    attachmentCount: (d.attachments || []).length,
  };
}

export { htmlToText };

function bodyToText(body) {
  if (body == null) return '';
  let s = body;
  if (typeof s !== 'string') {
    // corps binaire (RTF etc.) : on décède en UTF-8, on encaisse le reste
    const bytes = s instanceof Uint8Array ? s : Uint8Array.from(s);
    s = new TextDecoder('utf-8').decode(bytes);
  }
  return htmlToText(s);
}
