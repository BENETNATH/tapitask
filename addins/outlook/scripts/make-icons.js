// Génère les icônes manifest (32/64/80 px, carrés pleins) en PNG,
// sans aucune dépendance : zlib natif + chunks écrits à la main.
// Usage : node scripts/make-icons.js
import { deflateSync } from 'node:zlib';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const outDir = join(dirname(fileURLToPath(import.meta.url)), '..', 'icons');
const [R, G, B] = [0x18, 0x5a, 0xbc]; // #185ABC

// CRC-32 (table classique)
const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();
function crc32(buf) {
  let c = 0xffffffff;
  for (const b of buf) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, 'ascii'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}

function png(size) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0); // largeur
  ihdr.writeUInt32BE(size, 4); // hauteur
  ihdr[8] = 8; // profondeur
  ihdr[9] = 6; // RGBA
  // scanlines : octet de filtre 0 + pixels
  const row = Buffer.alloc(1 + size * 4);
  for (let x = 0; x < size; x++) row.set([R, G, B, 255], 1 + x * 4);
  const raw = Buffer.concat(Array.from({ length: size }, () => row));
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw)),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

mkdirSync(outDir, { recursive: true });
for (const size of [32, 64, 80]) {
  writeFileSync(join(outDir, `icon-${size}.png`), png(size));
  console.log(`icons/icon-${size}.png`);
}
