import zlib from 'node:zlib';
import { getSetting } from './db.mjs';
import { fetchEntirePrestonInventory } from './preston_scraper.mjs';
import {
  doesVehicleMatchColor,
  doesVehicleMatchModel,
  doesVehicleMatchTrim,
  extractBedLengthFromVehicle,
  extractPriceBoundsFromText,
  formatBedLengthLabel,
  parseNaturalLanguageCriteria,
} from './natural_language_parser.mjs';

const VPIC_BASE = 'https://vpic.nhtsa.dot.gov/api/vehicles';

const GEMINI_INLINE_MIME_TYPES = new Set([
  'application/pdf',
  'image/png',
  'image/jpeg',
  'image/jpg',
  'image/webp',
  'image/heic',
  'image/heif',
  'image/gif',
  'text/plain',
  'text/csv',
  'text/html',
]);

const VIN_TRANSLITERATION = {
  A: 1, B: 2, C: 3, D: 4, E: 5, F: 6, G: 7, H: 8,
  J: 1, K: 2, L: 3, M: 4, N: 5, P: 7, R: 9,
  S: 2, T: 3, U: 4, V: 5, W: 6, X: 7, Y: 8, Z: 9,
  0: 0, 1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 6: 6, 7: 7, 8: 8, 9: 9,
};
const VIN_WEIGHTS = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2];
const VIN_YEAR_CODE_MAP = {
  A: 2010, B: 2011, C: 2012, D: 2013, E: 2014,
  F: 2015, G: 2016, H: 2017, J: 2018, K: 2019,
  L: 2020, M: 2021, N: 2022, P: 2023, R: 2024,
  S: 2025, T: 2026, V: 2027, W: 2028, X: 2029, Y: 2030,
};
const WMI_MAKE_MAP = {
  '1FA': 'Ford', '1FB': 'Ford', '1FC': 'Ford', '1FD': 'Ford',
  '1FM': 'Ford', '1FT': 'Ford', '1ZV': 'Ford', '2FA': 'Ford',
  '2FM': 'Ford', '2FT': 'Ford', '3FA': 'Ford', '3FM': 'Ford',
  '3FT': 'Ford', MAJ: 'Ford', NM0: 'Ford',
  '1LN': 'Lincoln', '2LM': 'Lincoln', '3LN': 'Lincoln', '5LM': 'Lincoln',
  '5LT': 'Lincoln', LJU: 'Lincoln',
  '5NM': 'Hyundai', '5NP': 'Hyundai', '5NT': 'Hyundai', KM8: 'Hyundai',
  KMH: 'Hyundai', KMX: 'Hyundai',
  '1YV': 'Mazda', '3MZ': 'Mazda', '4F2': 'Mazda', '4F4': 'Mazda',
  JM1: 'Mazda', JM3: 'Mazda',
  '1N4': 'Nissan', '1N6': 'Nissan', '3N1': 'Nissan', '3N6': 'Nissan',
  '5N1': 'Nissan', JN1: 'Nissan', JN6: 'Nissan', JN8: 'Nissan',
  '1G1': 'Chevrolet', '1GC': 'Chevrolet', '1GN': 'Chevrolet',
  '2G1': 'Chevrolet', '2GC': 'Chevrolet', '2GN': 'Chevrolet',
  '3G1': 'Chevrolet', '3GC': 'Chevrolet', '3GN': 'Chevrolet', KL7: 'Chevrolet',
  '1GK': 'GMC', '1GT': 'GMC', '2GK': 'GMC', '2GT': 'GMC',
  '3GK': 'GMC', '3GT': 'GMC',
  '1C4': 'Jeep', '1J4': 'Jeep', '1J8': 'Jeep', ZAC: 'Jeep',
  '1C6': 'Ram', '3C6': 'Ram', '3C7': 'Ram',
  '2T1': 'Toyota', '2T2': 'Toyota', '2T3': 'Toyota', '3TM': 'Toyota',
  '3TY': 'Toyota', '4T1': 'Toyota', '4T3': 'Toyota', '4T4': 'Toyota',
  '5TD': 'Toyota', '5TF': 'Toyota', '5YF': 'Toyota', JTD: 'Toyota',
  JTE: 'Toyota', JTM: 'Toyota', JT3: 'Toyota',
  '19X': 'Honda', '1HG': 'Honda', '2HG': 'Honda', '2HK': 'Honda',
  '2HJ': 'Honda', '3CZ': 'Honda', '3HG': 'Honda', '5FN': 'Honda',
  '5FP': 'Honda', '5J6': 'Honda', JHL: 'Honda', JHM: 'Honda',
  '4S3': 'Subaru', '4S4': 'Subaru', JF1: 'Subaru', JF2: 'Subaru',
  '5XX': 'Kia', '5XY': 'Kia', KNA: 'Kia', KND: 'Kia', '3KP': 'Kia',
  '1G4': 'Buick', '2G4': 'Buick', '3G5': 'Buick', KL4: 'Buick',
  '1G6': 'Cadillac', '1GY': 'Cadillac',
};

function pickNonEmpty(preferred, fallback = '') {
  const s = String(preferred ?? '').trim();
  return s ? s : String(fallback ?? '').trim();
}

function inferMimeType(fileName = '', rawMimeType = '') {
  const cleanMime = String(rawMimeType || '').trim().toLowerCase();
  if (cleanMime && cleanMime !== 'application/octet-stream') {
    return cleanMime === 'image/jpg' ? 'image/jpeg' : cleanMime;
  }
  const ext = String(fileName || '')
    .toLowerCase()
    .split('.')
    .pop();
  switch (ext) {
    case 'pdf':
      return 'application/pdf';
    case 'png':
      return 'image/png';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'webp':
      return 'image/webp';
    case 'heic':
      return 'image/heic';
    case 'gif':
      return 'image/gif';
    case 'csv':
      return 'text/csv';
    case 'html':
    case 'htm':
      return 'text/html';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    case 'txt':
    case 'md':
    case 'tsv':
    case 'json':
    case 'xml':
      return 'text/plain';
    default:
      return cleanMime || 'application/octet-stream';
  }
}

function extractDocxText(buffer) {
  try {
    let offset = 0;
    const chunks = [];
    while (offset + 30 <= buffer.length) {
      const sig = buffer.readUInt32LE(offset);
      if (sig !== 0x04034b50) break;
      const compression = buffer.readUInt16LE(offset + 8);
      const compSize = buffer.readUInt32LE(offset + 18);
      const nameLen = buffer.readUInt16LE(offset + 26);
      const extraLen = buffer.readUInt16LE(offset + 28);
      const nameStart = offset + 30;
      const dataStart = nameStart + nameLen + extraLen;
      if (dataStart > buffer.length) break;
      const entryName = buffer.slice(nameStart, nameStart + nameLen).toString('utf8');
      const compEnd = Math.min(buffer.length, dataStart + compSize);
      if (entryName === 'word/document.xml' && compEnd > dataStart) {
        const rawSlice = buffer.slice(dataStart, compEnd);
        const xmlBuf =
          compression === 8
            ? zlib.inflateRawSync(rawSlice)
            : compression === 0
              ? rawSlice
              : null;
        if (xmlBuf) {
          const xmlText = xmlBuf
            .toString('utf8')
            .replace(/<\/w:p>/gi, '\n')
            .replace(/<[^>]+>/g, ' ')
            .replace(/&amp;/g, '&')
            .replace(/&lt;/g, '<')
            .replace(/&gt;/g, '>')
            .replace(/&quot;/g, '"')
            .replace(/\s+/g, ' ')
            .trim();
          chunks.push(xmlText);
        }
      }
      if (compSize === 0) break;
      offset = compEnd;
    }
    return chunks.join('\n').trim();
  } catch {
    return '';
  }
}

function decodeUtf16BeHex(hexStr) {
  const clean = String(hexStr || '').replace(/[^0-9A-Fa-f]/g, '');
  if (clean.length < 2) return '';
  const padded = clean.length % 2 === 1 ? `0${clean}` : clean;
  if (padded.length === 2) {
    return String.fromCharCode(parseInt(padded, 16));
  }
  const units = [];
  for (let i = 0; i + 3 < padded.length; i += 4) {
    units.push(parseInt(padded.slice(i, i + 4), 16));
  }
  return String.fromCharCode(...units);
}

function parsePdfToUnicodeCMap(cmapText) {
  const cmap = new Map();
  for (const blockMatch of cmapText.matchAll(/beginbfchar([\s\S]*?)endbfchar/g)) {
    const block = blockMatch[1] || '';
    for (const m of block.matchAll(/<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>/g)) {
      const cid = parseInt(m[1], 16);
      const dst = decodeUtf16BeHex(m[2]);
      if (!Number.isNaN(cid) && dst) cmap.set(cid, dst);
    }
  }
  for (const blockMatch of cmapText.matchAll(/beginbfrange([\s\S]*?)endbfrange/g)) {
    const block = blockMatch[1] || '';
    for (const m of block.matchAll(
      /<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([^\]]*)\])/g
    )) {
      const start = parseInt(m[1], 16);
      const end = parseInt(m[2], 16);
      if (Number.isNaN(start) || Number.isNaN(end) || end < start || end - start > 4096) continue;
      if (m[3]) {
        const baseVal = parseInt(m[3], 16);
        const hexWidth = Math.max(4, m[3].length);
        for (let idx = 0; start + idx <= end; idx++) {
          const nextHex = (baseVal + idx).toString(16).padStart(hexWidth, '0');
          const dst = decodeUtf16BeHex(nextHex);
          if (dst) cmap.set(start + idx, dst);
        }
      } else if (m[4] != null) {
        let idx = 0;
        for (const hm of m[4].matchAll(/<([0-9A-Fa-f]+)>/g)) {
          if (start + idx > end) break;
          const dst = decodeUtf16BeHex(hm[1]);
          if (dst) cmap.set(start + idx, dst);
          idx++;
        }
      }
    }
  }
  return cmap;
}

function unescapePdfLiteralBytes(literal) {
  const out = [];
  let i = 0;
  while (i < literal.length) {
    const ch = literal.charCodeAt(i);
    if (ch === 0x5c && i + 1 < literal.length) {
      const nxt = literal.charCodeAt(i + 1);
      if (nxt === 0x6e) { out.push(0x0a); i += 2; }
      else if (nxt === 0x72) { out.push(0x0d); i += 2; }
      else if (nxt === 0x74) { out.push(0x09); i += 2; }
      else if (nxt === 0x62) { out.push(0x08); i += 2; }
      else if (nxt === 0x66) { out.push(0x0c); i += 2; }
      else if (nxt === 0x28 || nxt === 0x29 || nxt === 0x5c) { out.push(nxt); i += 2; }
      else if (nxt >= 0x30 && nxt <= 0x37) {
        let octVal = 0;
        let consumed = 0;
        while (
          consumed < 3 &&
          i + 1 + consumed < literal.length &&
          literal.charCodeAt(i + 1 + consumed) >= 0x30 &&
          literal.charCodeAt(i + 1 + consumed) <= 0x37
        ) {
          octVal = (octVal << 3) | (literal.charCodeAt(i + 1 + consumed) - 0x30);
          consumed++;
        }
        out.push(octVal & 0xff);
        i += 1 + consumed;
      } else if (nxt === 0x0d || nxt === 0x0a) {
        i += 2;
        if (nxt === 0x0d && i < literal.length && literal.charCodeAt(i) === 0x0a) i++;
      } else {
        out.push(nxt & 0xff);
        i += 2;
      }
    } else {
      out.push(ch & 0xff);
      i++;
    }
  }
  return Buffer.from(out);
}

function extractPdfReadableText(buffer) {
  const latin = buffer.toString('latin1');
  const streams = [];
  let searchFrom = 0;
  while (searchFrom < latin.length) {
    const sIdx = latin.indexOf('stream', searchFrom);
    if (sIdx < 0) break;
    if (sIdx >= 3 && latin.slice(sIdx - 3, sIdx) === 'end') {
      searchFrom = sIdx + 6;
      continue;
    }
    let dataStart = sIdx + 6;
    if (dataStart < buffer.length && buffer[dataStart] === 0x0d) dataStart++;
    if (dataStart < buffer.length && buffer[dataStart] === 0x0a) dataStart++;
    else if (dataStart === sIdx + 6) {
      searchFrom = sIdx + 6;
      continue;
    }
    const endIdx = latin.indexOf('endstream', dataStart);
    if (endIdx < 0) break;
    let dataEnd = endIdx;
    if (dataEnd > dataStart && buffer[dataEnd - 1] === 0x0a) dataEnd--;
    if (dataEnd > dataStart && buffer[dataEnd - 1] === 0x0d) dataEnd--;
    if (dataEnd > dataStart) {
      const win = latin.slice(Math.max(0, sIdx - 1024), sIdx);
      const lastEndObj = win.lastIndexOf('endobj');
      const dictHeader = lastEndObj >= 0 ? win.slice(lastEndObj + 6) : win;
      const isBinaryImageOrFont =
        /\/Subtype\s*\/Image\b|\/(?:DCTDecode|JPXDecode|CCITTFaxDecode|JBIG2Decode|Length1)\b/.test(
          dictHeader
        );
      if (!isBinaryImageOrFont) {
        const rawSlice = buffer.subarray(dataStart, dataEnd);
        let dec = null;
        try {
          dec = zlib.inflateSync(rawSlice);
        } catch {
          try {
            dec = zlib.inflateRawSync(rawSlice);
          } catch {}
        }
        streams.push(dec || rawSlice);
      }
    }
    searchFrom = endIdx + 9;
  }

  const mergedCmap = new Map();
  const decodedTexts = [];
  for (const st of streams) {
    const txt = st.toString('latin1');
    decodedTexts.push(txt);
    if (txt.includes('begincmap') && (txt.includes('beginbfchar') || txt.includes('beginbfrange'))) {
      for (const [k, v] of parsePdfToUnicodeCMap(txt)) {
        mergedCmap.set(k, v);
      }
    }
  }

  const isBoundary = (s, idx) => {
    if (idx < 0 || idx >= s.length) return true;
    const c = s.charCodeAt(idx);
    return !((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95);
  };
  const indexOfPdfOp = (s, op, fromIdx) => {
    let idx = fromIdx;
    while (idx < s.length) {
      const f = s.indexOf(op, idx);
      if (f < 0) return -1;
      if (isBoundary(s, f - 1) && isBoundary(s, f + op.length)) return f;
      idx = f + op.length;
    }
    return -1;
  };
  const scanPdfBtTokensLinear = (btBlock) => {
    const tokens = [];
    const len = btBlock.length;
    let i = 0;
    while (i < len) {
      const ch = btBlock.charCodeAt(i);
      if (ch === 0x28) {
        let depth = 1;
        i++;
        const start = i;
        while (i < len && depth > 0) {
          const c = btBlock.charCodeAt(i);
          if (c === 0x5c) {
            i += 2;
            continue;
          }
          if (c === 0x28) depth++;
          else if (c === 0x29) {
            depth--;
            if (depth === 0) break;
          }
          i++;
        }
        if (i > start) {
          const raw = unescapePdfLiteralBytes(btBlock.slice(start, i));
          if (raw.length) tokens.push(raw);
        }
        i++;
      } else if (ch === 0x3c) {
        if (i + 1 < len && btBlock.charCodeAt(i + 1) === 0x3c) {
          i += 2;
          continue;
        }
        i++;
        const start = i;
        let validHex = true;
        while (i < len && btBlock.charCodeAt(i) !== 0x3e) {
          const c = btBlock.charCodeAt(i);
          const ok =
            (c >= 0x30 && c <= 0x39) ||
            (c >= 0x41 && c <= 0x46) ||
            (c >= 0x61 && c <= 0x66) ||
            c === 0x20 ||
            c === 0x09 ||
            c === 0x0a ||
            c === 0x0d;
          if (!ok) validHex = false;
          i++;
        }
        if (validHex && i > start && i < len) {
          const hexClean = btBlock.slice(start, i).replace(/\s+/g, '');
          if (hexClean.length) {
            const padded = hexClean.length % 2 === 1 ? `${hexClean}0` : hexClean;
            const raw = Buffer.from(padded, 'hex');
            if (raw.length) tokens.push(raw);
          }
        }
        i++;
      } else {
        i++;
      }
    }
    return tokens;
  };

  const pieces = [];
  for (const txt of decodedTexts) {
    if (txt.includes('begincmap') || !txt.includes('BT')) continue;
    let cursor = 0;
    while (cursor < txt.length) {
      const btIdx = indexOfPdfOp(txt, 'BT', cursor);
      if (btIdx < 0) break;
      const etIdx = indexOfPdfOp(txt, 'ET', btIdx + 2);
      if (etIdx < 0) break;
      const btBlock = txt.slice(btIdx + 2, etIdx);
      cursor = etIdx + 2;
      if (indexOfPdfOp(btBlock, 'Tj', 0) < 0 && indexOfPdfOp(btBlock, 'TJ', 0) < 0) continue;

      for (const rawBytes of scanPdfBtTokensLinear(btBlock)) {

        let word = '';
        if (rawBytes.length >= 4 && rawBytes[0] === 0xfe && rawBytes[1] === 0xff && rawBytes.length % 2 === 0) {
          const units = [];
          for (let j = 2; j + 1 < rawBytes.length; j += 2) {
            units.push((rawBytes[j] << 8) | rawBytes[j + 1]);
          }
          word = String.fromCharCode(...units);
        } else if (mergedCmap.size > 0 && rawBytes.length >= 2 && rawBytes.length % 2 === 0) {
          let hits = 0;
          const pairs = rawBytes.length / 2;
          for (let j = 0; j + 1 < rawBytes.length; j += 2) {
            const cid = (rawBytes[j] << 8) | rawBytes[j + 1];
            if (mergedCmap.has(cid) || rawBytes[j] <= 0x02) hits++;
          }
          if (hits * 2 >= pairs) {
            let acc = '';
            for (let j = 0; j + 1 < rawBytes.length; j += 2) {
              const cid = (rawBytes[j] << 8) | rawBytes[j + 1];
              acc += mergedCmap.get(cid) || '';
            }
            word = acc;
          }
        }
        if (!word) {
          let acc = '';
          for (const b of rawBytes) {
            if (mergedCmap.has(b) && b < 0x20) acc += mergedCmap.get(b);
            else if (b >= 0x20 && b <= 0x7e) acc += String.fromCharCode(b);
            else if (b === 0x09 || b === 0x0a || b === 0x0d) acc += ' ';
          }
          word = acc;
        }
        const trimmed = word.replace(/\s+/g, ' ').trim();
        if (trimmed) pieces.push(trimmed);
      }
    }
  }

  if (pieces.length < 5) {
    const fallbackMatches = [...latin.matchAll(/\(([^\x00-\x1f\\()]{3,120})\)/g)]
      .map((m) => m[1].trim())
      .filter((s) => /[A-Za-z0-9]/.test(s))
      .slice(0, 400);
    pieces.push(...fallbackMatches);
  }

  return pieces.join(' ').replace(/\s+/g, ' ').trim().slice(0, 16000);
}

export function extractReadableTextFromBuffer(buffer, fileName = '', mimeType = '') {
  if (!buffer || buffer.length === 0) return '';
  const cleanMime = String(mimeType || '').toLowerCase();
  const ext = String(fileName || '')
    .toLowerCase()
    .split('.')
    .pop();

  if (
    ext === 'docx' ||
    cleanMime === 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
  ) {
    return extractDocxText(buffer).slice(0, 14000);
  }

  if (
    cleanMime.startsWith('text/') ||
    ['txt', 'csv', 'tsv', 'md', 'json', 'html', 'htm', 'xml'].includes(ext)
  ) {
    const raw = buffer.toString('utf8');
    return raw
      .replace(/<script[\s\S]*?<\/script>/gi, ' ')
      .replace(/<style[\s\S]*?<\/style>/gi, ' ')
      .replace(/<[^>]+>/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()
      .slice(0, 14000);
  }

  if (cleanMime === 'application/pdf' || ext === 'pdf') {
    return extractPdfReadableText(buffer);
  }

  return '';
}

export function isIso3779ValidVin(rawVin = '') {
  const vin = String(rawVin || '').trim().toUpperCase();
  if (!/^[A-HJ-NPR-Z0-9]{17}$/.test(vin)) return false;
  let sum = 0;
  for (let i = 0; i < 17; i++) {
    const val = VIN_TRANSLITERATION[vin[i]];
    if (val === undefined) return false;
    sum += val * VIN_WEIGHTS[i];
  }
  const rem = sum % 11;
  const expected = rem === 10 ? 'X' : String(rem);
  return vin[8] === expected;
}

export function decodeVinLocally(rawVin = '') {
  const vin = String(rawVin || '').trim().toUpperCase();
  if (!/^[A-HJ-NPR-Z0-9]{17}$/.test(vin)) return null;
  const make = WMI_MAKE_MAP[vin.slice(0, 3)] || '';
  const year = VIN_YEAR_CODE_MAP[vin[9]] || null;
  if (!make && !year) return null;
  return { vin, ...(year ? { year } : {}), ...(make ? { make } : {}) };
}

export function extractFirstValidVinFromText(text = '') {
  const upper = String(text || '').toUpperCase();
  const candidates = [];
  for (const m of upper.matchAll(/\b[A-HJ-NPR-Z0-9]{17}\b/g)) {
    candidates.push(m[0]);
  }
  for (const m of upper.matchAll(/\b([A-HJ-NPR-Z0-9]{9})\s+([A-HJ-NPR-Z0-9]{8})\b/g)) {
    candidates.push(`${m[1]}${m[2]}`);
  }
  for (const cand of candidates) {
    if (isIso3779ValidVin(cand) && /\d{4}$/.test(cand)) return cand;
  }
  for (const cand of candidates) {
    if (isIso3779ValidVin(cand)) return cand;
  }
  for (const cand of candidates) {
    const digits = (cand.match(/\d/g) || []).length;
    if (digits >= 4 && (WMI_MAKE_MAP[cand.slice(0, 3)] || /\d{5}$/.test(cand))) {
      return cand;
    }
  }
  return '';
}

function normalizeTitleCaseMake(rawMake = '') {
  const clean = String(rawMake || '').trim();
  if (!clean) return '';
  const upper = clean.toUpperCase();
  if (upper === 'GMC' || upper === 'BMW') return upper;
  if (upper === 'RAM') return 'Ram';
  return clean
    .split(/[\s-]+/)
    .map((w) => (w ? `${w[0].toUpperCase()}${w.slice(1).toLowerCase()}` : ''))
    .join(clean.includes('-') ? '-' : ' ');
}

async function decodeVinHint(vin) {
  if (!vin) return null;
  const localHint = decodeVinLocally(vin);
  try {
    const res = await fetch(
      `${VPIC_BASE}/DecodeVinValues/${encodeURIComponent(vin)}?format=json`,
      {
        headers: { Accept: 'application/json' },
        signal: AbortSignal.timeout(8000),
      }
    );
    if (!res.ok) return localHint;
    const data = await res.json();
    const row = data?.Results?.[0];
    if (!row) return localHint;
    const make = row.Make ? normalizeTitleCaseMake(row.Make) : localHint?.make || '';
    const year = Number(row.ModelYear) || localHint?.year || null;
    if (!make && !year) return localHint;
    return {
      vin,
      year,
      make,
      model: String(row.Model || '').trim(),
      trim: String(row.Trim || row.Series || '').trim(),
      bodyClass: String(row.BodyClass || '').trim(),
      driveType: String(row.DriveType || '').trim(),
      doors: String(row.Doors || '').trim(),
      fuelType: [row.FuelTypePrimary, row.ElectrificationLevel]
        .map((x) => String(x || '').trim())
        .filter(Boolean)
        .join(' • '),
      displacementL: row.DisplacementL ? `${Number(row.DisplacementL).toFixed(1)}L` : '',
    };
  } catch {
    return localHint;
  }
}

function stripWindowStickerBoilerplate(text = '') {
  if (!text) return '';
  return String(text)
    .replace(/You\s+spend\s+\$[\d,]+(?:\.\d+)?\s+more\s+in\s+fuel\s+costs[\s\S]{0,120}?new\s+vehicle\.?/gi, ' ')
    .replace(/Annual\s+fuel\s+cost\s*\$[\d,]+(?:\.\d+)?/gi, ' ')
    .replace(/\$2,000\s*\$2,000/gi, ' ')
    .replace(/The\s+average\s+new\s+vehicle\s+gets[\s\S]{0,180}?per\s+gallon\.?/gi, ' ')
    .replace(/based\s+on\s+15,000\s+miles\s+per\s+year/gi, ' ')
    .replace(/\b\d+YR\/\d{2,3},\d{3}\b/gi, ' ');
}

export function extractDocumentTargetPrice(rawText = '', extraNotes = '') {
  if (String(extraNotes || '').trim()) {
    const notesBounds = extractPriceBoundsFromText(extraNotes);
    if (notesBounds.maxPrice && notesBounds.maxPrice >= 5000) {
      return notesBounds.maxPrice;
    }
  }
  if (!String(rawText || '').trim()) return null;

  const totalMsrpMatch = String(rawText).match(
    /TOTAL\s+MSRP(?:\s*[:\-])?[\s\S]{0,280}?\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)/i
  );
  if (totalMsrpMatch?.[1]) {
    const val = Number(totalMsrpMatch[1].replace(/,/g, ''));
    if (val >= 10000 && val <= 300000) return val;
  }

  const labeledMatch = String(rawText).match(
    /\b(?:Internet\s+Price|Sale\s+Price|Selling\s+Price|Preston\s+Price|Your\s+Price|Net\s+Price|Final\s+Price|Asking\s+Price|Total\s+Price|MSRP)\s*[:\-]?\s*\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)/i
  );
  if (labeledMatch?.[1]) {
    const val = Number(labeledMatch[1].replace(/,/g, ''));
    if (val >= 10000 && val <= 300000) return val;
  }

  const cleaned = stripWindowStickerBoilerplate(rawText);
  const nlBounds = extractPriceBoundsFromText(cleaned);
  if (nlBounds.maxPrice && nlBounds.maxPrice >= 10000 && nlBounds.maxPrice <= 300000) {
    const allRealistic = [...cleaned.matchAll(/\$\s*(\d{2,3},\d{3}(?:\.\d{2})?)\b/g)]
      .map((m) => Number(m[1].replace(/,/g, '')))
      .filter((n) => n >= 12000 && n <= 250000);
    if (allRealistic.length <= 1) return nlBounds.maxPrice;
    return Math.max(...allRealistic);
  }

  const dollarMatches = [...cleaned.matchAll(/\$\s*(\d{2,3},\d{3}(?:\.\d{2})?|\d{5,6})\b/g)]
    .map((m) => Number(m[1].replace(/,/g, '')))
    .filter((n) => n >= 10000 && n <= 250000);
  return dollarMatches.length > 0 ? Math.max(...dollarMatches) : null;
}

function extractExplicitHeaderYear(text = '', model = '') {
  if (!text) return null;
  if (model) {
    const escapedModel = String(model)
      .trim()
      .replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      .replace(/[\s-]+/g, '[\\s-]+');
    const m = String(text).match(
      new RegExp(`\\b(20[12]\\d|2030)\\s+(?:[A-Za-z\\-]+\\s+)?${escapedModel}\\b`, 'i')
    );
    if (m?.[1]) return Number(m[1]);
  }
  const descMatch = String(text).match(/VEHICLE\s+DESCRIPTION[\s\S]{0,80}?\b(20[12]\d|2030)\b/i);
  return descMatch?.[1] ? Number(descMatch[1]) : null;
}

function extractExplicitHeaderTrim(text = '', make = '', model = '') {
  if (!text || !model) return '';
  const escapedModel = String(model)
    .trim()
    .replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    .replace(/[\s-]+/g, '[\\s\\-]+');
  const re = new RegExp(
    `\\b(?:20[12]\\d|2030)\\s+(?:[A-Za-z\\-]+\\s+)?${escapedModel}\\s+([A-Za-z0-9\\-\\s]{2,28}?)(?=\\s+(?:4WD|AWD|FWD|RWD|4X4|4X2|EXTERIOR|INTERIOR|\\d{2,3}"\\s*WHEELBASE)\\b|\\n|$)`,
    'i'
  );
  const m = String(text).match(re);
  if (m?.[1]) {
    const parsed = parseNaturalLanguageCriteria({
      make,
      model,
      notes: m[1].trim(),
    });
    if (parsed.trim) return parsed.trim;
  }
  return '';
}

function extractLabeledExteriorColor(text = '') {
  const m = String(text).match(
    /\bEXTERIOR(?:\s+COLOR)?\s*[:\-]?\s*(?:1\d{2}"\s*WHEELBASE\s+)?([A-Z][A-Z0-9\s\-/]{2,36}?)(?=\s+(?:INTERIOR|2\.\dL|3\.\dL|5\.\dL|\d+-SPEED|ENGINE|TRANSMISSION)\b|\n|$)/i
  );
  if (m?.[1]) {
    const parsed = parseNaturalLanguageCriteria({ notes: m[1].trim() });
    if (parsed.exteriorColor) return parsed.exteriorColor;
  }
  return '';
}

export function classifyBodyCategory(text = '') {
  const s = String(text || '').toLowerCase();
  if (
    /\b(?:f-?150|f-?250|f-?350|f-?450|super\s*duty|ranger|maverick|silverado|sierra|colorado|canyon|ram\s*1500|ram\s*2500|ram\s*3500|tundra|tacoma|frontier|titan|santa\s*cruz|gladiator|ridgeline|pickup|truck|crew\s*cab|supercab|regular\s*cab)\b/i.test(
      s
    )
  ) {
    return 'Pickup Truck';
  }
  if (/\b(?:transit|savana|express|sprinter|promaster|cargo\s*van|passenger\s*van|minivan|odyssey|sienna|pacifica|carnival)\b/i.test(s)) {
    return 'Van / Minivan';
  }
  if (
    /\b(?:expedition|navigator|tahoe|suburban|yukon|escalade|wagoneer|sequoia|armada|infiniti\s*qx80)\b/i.test(
      s
    )
  ) {
    return 'Full-Size 3-Row SUV';
  }
  if (
    /\b(?:explorer|aviator|palisade|telluride|cx-?90|cx-?9|highlander|grand\s*highlander|pilot|pathfinder|traverse|enclave|acadia|atlas|ascent|mdx|3rd[\s-]*row|three[\s-]*row|7[\s-]*passenger|8[\s-]*passenger)\b/i.test(
      s
    )
  ) {
    return '3-Row SUV';
  }
  if (
    /\b(?:nautilus|corsair|gv70|gv80|rx\s*350|nx\s*350|x3|x5|q5|q7|glc|gle|xt5|xt6|xc60|xc90|rdx|luxury\s*suv)\b/i.test(
      s
    )
  ) {
    return 'Luxury SUV';
  }
  if (/\b(?:bronco(?!\s*sport)|wrangler|4runner|land\s*cruiser|defender)\b/i.test(s)) {
    return 'Off-Road SUV';
  }
  if (
    /\b(?:santa\s*fe|cx-?70|murano|edge|blazer|passport|outback|grand\s*cherokee|crown\s*signia|venza|midsize\s*suv)\b/i.test(
      s
    )
  ) {
    return 'Midsize SUV';
  }
  if (
    /\b(?:escape|bronco\s*sport|tucson|kona|venue|cx-?50|cx-?5|cx-?30|rogue|kicks|equinox|trailblazer|trax|rav4|cr-?v|hr-?v|forester|crosstrek|sportage|seltos|compass|cherokee|terrain|encore|compact\s*suv|suv|crossover|sport\s*utility)\b/i.test(
      s
    )
  ) {
    return 'Compact / Midsize SUV';
  }
  if (/\b(?:mustang(?!\s*mach)|corvette|camaro|challenger|miata|mx-?5|supra|z\s*coupe|brz|gr86|coupe|convertible)\b/i.test(s)) {
    return 'Sports Car / Coupe';
  }
  if (
    /\b(?:elantra|sonata|mazda3|altima|sentra|versa|malibu|camry|corolla|accord|civic|prius|jetta|k4|k5|sedan|hatchback)\b/i.test(
      s
    )
  ) {
    return 'Sedan / Hatchback';
  }
  return 'SUV / Crossover';
}

function classifyTrimTier(trim = '') {
  const s = String(trim || '').toLowerCase();
  if (!s) return '';
  if (
    /\b(?:black\s*label|platinum|king\s*ranch|limited|calligraphy|signature|turbo\s*s|turbo\s*premium\s*plus|high\s*country|premier|premiere|denali|reserve|summit|overland|autobiography|touring|prestige)\b/i.test(
      s
    )
  ) {
    return 'luxury';
  }
  if (
    /\b(?:active|lariat|st-?line|st|xlt|sel|preferred|lt|rst|z71|tremor|badlands|outer\s*banks|big\s*bend|rock\s*creek|carbon\s*edition|n\s*line|sv|ex-?l|ex|sport)\b/i.test(
      s
    )
  ) {
    return 'mid';
  }
  if (/\b(?:xl|se|s|base|wt|work\s*truck|ls|lx|le|select)\b/i.test(s)) {
    return 'entry';
  }
  return 'mid';
}

function defaultCrossBrandEquivalents(make, model, bodyCategory, powertrain) {
  const key = `${make || ''} ${model || ''}`.toLowerCase();
  const isHyb = /hybrid|hev|phev/i.test(powertrain || '');
  if (/explorer|highlander|pilot|telluride|atlas|ascent|traverse|mdx/i.test(key) || bodyCategory === '3-Row SUV') {
    return [
      { make: 'Ford', model: 'Explorer' },
      { make: 'Hyundai', model: isHyb ? 'Santa Fe' : 'Palisade' },
      { make: 'Mazda', model: 'CX-90' },
      { make: 'Lincoln', model: 'Aviator' },
      { make: 'Chevrolet', model: 'Traverse' },
      { make: 'Nissan', model: 'Pathfinder' },
    ];
  }
  if (/nautilus|rx|x5|gle|q7|gv80|xc90|mdx|xt5|xt6/i.test(key) || bodyCategory === 'Luxury SUV') {
    return [
      { make: 'Lincoln', model: 'Nautilus' },
      { make: 'Lincoln', model: 'Aviator' },
      { make: 'Lincoln', model: 'Corsair' },
      { make: 'Mazda', model: 'CX-70' },
      { make: 'Mazda', model: 'CX-90' },
      { make: 'Hyundai', model: 'Palisade' },
    ];
  }
  if (
    /outback|santa\s*fe|passport|murano|edge|blazer|grand\s*cherokee|cx-?70|crown\s*signia|venza/i.test(key) ||
    bodyCategory === 'Midsize SUV'
  ) {
    return [
      { make: 'Mazda', model: 'CX-70' },
      { make: 'Mazda', model: 'CX-50' },
      { make: 'Hyundai', model: 'Santa Fe' },
      { make: 'Ford', model: 'Explorer' },
      { make: 'Nissan', model: 'Murano' },
      { make: 'Chevrolet', model: 'Blazer' },
    ];
  }
  if (/rav4|cr-?v|forester|sportage|rogue|tucson|cx-?5|equinox|escape/i.test(key)) {
    return [
      { make: 'Mazda', model: 'CX-50' },
      { make: 'Mazda', model: 'CX-5' },
      { make: 'Hyundai', model: 'Tucson' },
      { make: 'Ford', model: 'Escape' },
      { make: 'Ford', model: 'Bronco Sport' },
      { make: 'Chevrolet', model: 'Equinox' },
      { make: 'Nissan', model: 'Rogue' },
    ];
  }
  if (bodyCategory === 'Pickup Truck') {
    if (/2500|3500|f-?250|f-?350|hd/i.test(key)) {
      return [
        { make: 'Ford', model: 'F-250' },
        { make: 'Ford', model: 'F-350' },
        { make: 'Chevrolet', model: 'Silverado 2500HD' },
      ];
    }
    if (/tacoma|colorado|canyon|frontier|ranger|maverick/i.test(key)) {
      return [
        { make: 'Ford', model: 'Ranger' },
        { make: 'Ford', model: 'Maverick' },
        { make: 'Chevrolet', model: 'Colorado' },
        { make: 'Nissan', model: 'Frontier' },
      ];
    }
    return [
      { make: 'Ford', model: 'F-150' },
      { make: 'Chevrolet', model: 'Silverado 1500' },
      { make: 'Ram', model: '1500' },
      { make: 'GMC', model: 'Sierra 1500' },
    ];
  }
  if (bodyCategory === 'Full-Size 3-Row SUV') {
    return [
      { make: 'Ford', model: 'Expedition' },
      { make: 'Lincoln', model: 'Navigator' },
      { make: 'Chevrolet', model: 'Tahoe' },
      { make: 'Chevrolet', model: 'Suburban' },
    ];
  }
  if (bodyCategory === 'Sedan / Hatchback') {
    return [
      { make: 'Hyundai', model: 'Sonata' },
      { make: 'Hyundai', model: 'Elantra' },
      { make: 'Mazda', model: 'Mazda3' },
      { make: 'Nissan', model: 'Altima' },
      { make: 'Nissan', model: 'Sentra' },
    ];
  }
  return [];
}

export function buildFallbackExtractedProfile({ fileName, readableText, vinDecoded, extraNotes }) {
  const cleanedDocText = stripWindowStickerBoilerplate(readableText);
  const combinedText = [cleanedDocText, extraNotes].filter(Boolean).join('\n').trim();
  const nlParsed = parseNaturalLanguageCriteria({
    make: vinDecoded?.make || '',
    model: vinDecoded?.model || '',
    trim: vinDecoded?.trim || '',
    doors: vinDecoded?.doors || '',
    minYear: vinDecoded?.year || null,
    maxYear: vinDecoded?.year || null,
    notes: combinedText,
  });

  const make = pickNonEmpty(nlParsed.make, vinDecoded?.make || '');
  const model = pickNonEmpty(nlParsed.model, vinDecoded?.model || '');
  const headerTrim = extractExplicitHeaderTrim(combinedText, make, model);
  const trim = headerTrim || pickNonEmpty(nlParsed.trim, vinDecoded?.trim || '');
  const headerYear = extractExplicitHeaderYear(combinedText, model);
  const year = vinDecoded?.year || headerYear || nlParsed.minYear || nlParsed.maxYear || null;

  const powertrainText = `${combinedText} ${vinDecoded?.fuelType || ''} ${nlParsed.engineSpec || ''}`;
  let powertrain = 'Any';
  if (/plug[\s-]*in|\bphev\b/i.test(powertrainText)) powertrain = 'Plug-In Hybrid';
  else if (/\bhybrid\b|\bfhev\b|\bhev\b/i.test(powertrainText)) powertrain = 'Hybrid';
  else if (/\belectric\b|\bbev\b|\blightning\b|\bmach-?e\b|\bioniq\b/i.test(powertrainText))
    powertrain = 'Electric';
  else if (/\bdiesel\b|\bpower\s*stroke\b|\bduramax\b/i.test(powertrainText))
    powertrain = 'Diesel';
  else if (/\bv8\b|5\.0l|7\.3l|6\.2l/i.test(powertrainText)) powertrain = 'V8';
  else if (/ecoboost|turbo/i.test(powertrainText)) powertrain = 'Turbo / EcoBoost';

  const bodyCategory = classifyBodyCategory(
    `${make} ${model} ${trim} ${vinDecoded?.bodyClass || ''} ${combinedText}`
  );

  const targetPrice = extractDocumentTargetPrice(readableText, extraNotes);

  let drivetrain = nlParsed.drivetrain || 'Any';
  if (drivetrain === 'Any' && vinDecoded?.driveType) {
    if (/4wd|4x4|four/i.test(vinDecoded.driveType)) drivetrain = '4WD';
    else if (/awd|all/i.test(vinDecoded.driveType)) drivetrain = 'AWD';
    else if (/fwd|front/i.test(vinDecoded.driveType)) drivetrain = 'FWD';
    else if (/rwd|rear/i.test(vinDecoded.driveType)) drivetrain = 'RWD';
  }

  const labeledColor = extractLabeledExteriorColor(readableText);
  const exteriorColor = labeledColor || nlParsed.exteriorColor || '';

  let maxMileage = null;
  if (String(extraNotes || '').trim()) {
    const notesParsed = parseNaturalLanguageCriteria({ notes: extraNotes });
    maxMileage = notesParsed.maxMileage || null;
  }

  const featurePatterns = [
    ['Leather Seats', /\bleather\b/i],
    ['Sunroof/Moonroof', /\b(?:sunroof|moonroof|panoramic|vista\s*roof)\b/i],
    ['Navigation System', /\b(?:navigation|nav\b|google\s+maps)\b/i],
    ['Apple CarPlay', /\bcarplay\b/i],
    ['Android Auto', /\bandroid\s*auto\b/i],
    ['Blind Spot Monitor', /\b(?:blind\s*spot|blis|co-?pilot360)\b/i],
    ['Heated Seats', /\b(?:heated\s*(?:front\s*)?seats|front\s+row\s+heated\s+seats|heated\s+steering)\b/i],
    ['3rd Row Seating', /\b(?:3rd[\s-]*row|third[\s-]*row|2nd\s+row\s+captain|7[\s-]*passenger|8[\s-]*passenger)\b/i],
    ['Tow Hitch', /\b(?:tow\s*(?:package|hitch|haul|pkg)|trailer\s+tow|max\s*trailer)\b/i],
    ['360 Camera', /\b(?:360[\s°-]*camera|surround\s*view)\b/i],
    ['Remote Start', /\bremote\s*start\b/i],
    ['BlueCruise / Hands-Free', /\b(?:bluecruise|super\s*cruise)\b/i],
  ];
  const keyFeatures = [...(nlParsed.features || []), ...(nlParsed.strictPackages || [])];
  for (const [label, re] of featurePatterns) {
    if (re.test(combinedText) && !keyFeatures.includes(label)) {
      keyFeatures.push(label);
    }
  }

  const isOemMonroneySticker =
    /STANDARD\s+EQUIPMENT\s+INCLUDED|GOVERNMENT\s+5-STAR\s+SAFETY|TOTAL\s+MSRP/i.test(readableText);
  const rawCond = nlParsed.condition || 'Any';
  const condition = isOemMonroneySticker && rawCond === 'Any' ? 'New' : rawCond;

  const summaryVehicleLabel = [
    condition && condition !== 'Any' ? condition : '',
    year || '',
    make,
    model,
    trim,
    drivetrain !== 'Any' ? drivetrain : '',
    powertrain !== 'Any' && !/hybrid/i.test(`${model} ${trim}`) ? powertrain : '',
  ]
    .filter(Boolean)
    .join(' ');

  return {
    documentSummary: summaryVehicleLabel
      ? `Extracted target specifications from "${fileName}": ${summaryVehicleLabel}${
          targetPrice ? ` (~$${Math.round(targetPrice).toLocaleString()})` : ''
        }.`
      : `Analyzed "${fileName}" for vehicle class (${bodyCategory}), budget, and equipment preferences.`,
    extractedGuestName: '',
    referenceVehicle: {
      condition,
      year,
      minYear: year ? year - 2 : nlParsed.minYear || null,
      maxYear: year ? year + 1 : nlParsed.maxYear || null,
      make,
      model,
      trim,
      bodyCategory,
      doors: pickNonEmpty(nlParsed.doors, vinDecoded?.doors || ''),
      cabStyle: nlParsed.cabStyle || '',
      bedLength: nlParsed.bedLength ? String(nlParsed.bedLength).replace(/'$/, '') : '',
      drivetrain,
      powertrain,
      engineSpec: pickNonEmpty(nlParsed.engineSpec, vinDecoded?.displacementL || ''),
      targetPrice,
      maxMileage,
      exteriorColor,
      interiorColor: '',
      keyFeatures: keyFeatures.slice(0, 10),
      equivalentPrestonModels: defaultCrossBrandEquivalents(
        make,
        model,
        bodyCategory,
        powertrain
      ),
    },
  };
}

async function extractDocumentProfileWithGemini({
  apiKey,
  model,
  fileName,
  mimeType,
  base64Data,
  readableText,
  vinDecoded,
  extraNotes,
}) {
  const fallback = buildFallbackExtractedProfile({
    fileName,
    readableText,
    vinDecoded,
    extraNotes,
  });
  if (!apiKey) return fallback;

  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(
    model
  )}:generateContent?key=${encodeURIComponent(apiKey)}`;

  const userParts = [];
  if (base64Data && GEMINI_INLINE_MIME_TYPES.has(mimeType)) {
    userParts.push({
      inlineData: {
        mimeType,
        data: base64Data,
      },
    });
  }

  const contextHints = {
    uploadedFileName: fileName,
    decodedVinFromDocumentIfFound: vinDecoded,
    extractedReadableTextPreview: readableText ? readableText.slice(0, 10000) : undefined,
    salespersonExtraNotes: extraNotes || undefined,
  };

  userParts.push({
    text: `Inspect this uploaded guest/vehicle document ("${fileName}") and extract the exact vehicle Make, Model, Year, Total MSRP / Target Price, Trim, Drivetrain, Color, and key equipment, plus 3 to 6 closest equivalent Preston Automotive Group models.\nIMPORTANT: For targetPrice on a Window Sticker, extract TOTAL MSRP (not fuel cost estimates).\n\nContext:\n${JSON.stringify(
      contextHints
    )}`,
  });

  const systemPrompt = `You are the Preston Automotive Group Gemini Document & Window-Sticker Analyst.
Extract the target vehicle specifications from the uploaded document and suggest 3 to 6 closest equivalent models stocked at Preston Automotive Group (Ford, Lincoln, Hyundai, Mazda, Nissan, Chevrolet, GMC, Jeep, Ram, Toyota, Honda) in case an identical vehicle is not in stock.`;

  try {
    const res = await fetch(endpoint, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: [{ role: 'user', parts: userParts }],
        generationConfig: {
          temperature: 0.1,
          responseMimeType: 'application/json',
          responseSchema: {
            type: 'OBJECT',
            properties: {
              documentSummary: { type: 'STRING' },
              extractedGuestName: { type: 'STRING' },
              condition: { type: 'STRING' },
              year: { type: 'INTEGER', nullable: true },
              make: { type: 'STRING' },
              model: { type: 'STRING' },
              trim: { type: 'STRING' },
              bodyCategory: { type: 'STRING' },
              doors: { type: 'STRING' },
              cabStyle: { type: 'STRING' },
              bedLength: { type: 'STRING' },
              drivetrain: { type: 'STRING' },
              powertrain: { type: 'STRING' },
              engineSpec: { type: 'STRING' },
              targetPrice: { type: 'NUMBER', nullable: true },
              maxMileage: { type: 'INTEGER', nullable: true },
              exteriorColor: { type: 'STRING' },
              interiorColor: { type: 'STRING' },
              keyFeatures: { type: 'ARRAY', items: { type: 'STRING' } },
              equivalentPrestonModels: {
                type: 'ARRAY',
                items: {
                  type: 'OBJECT',
                  properties: {
                    make: { type: 'STRING' },
                    model: { type: 'STRING' },
                  },
                  required: ['make', 'model'],
                },
              },
            },
            required: [
              'documentSummary',
              'condition',
              'make',
              'model',
              'trim',
              'bodyCategory',
              'drivetrain',
              'powertrain',
              'keyFeatures',
              'equivalentPrestonModels',
            ],
          },
        },
      }),
      signal: AbortSignal.timeout(30000),
    });

    if (!res.ok) return fallback;
    const data = await res.json();
    const raw = data?.candidates?.[0]?.content?.parts?.[0]?.text || '{}';
    const parsed = JSON.parse(raw);

    const ref = fallback.referenceVehicle;
    const parsedYr = Number(parsed.year) || null;
    const yr =
      vinDecoded?.year ||
      (parsedYr && parsedYr >= 1990 && parsedYr <= 2032 ? parsedYr : ref.year);
    const mergedEquiv = [
      ...(Array.isArray(parsed.equivalentPrestonModels) ? parsed.equivalentPrestonModels : []),
      ...(ref.equivalentPrestonModels || []),
    ];

    const resolvedMake = pickNonEmpty(vinDecoded?.make, pickNonEmpty(parsed.make, ref.make));
    const resolvedModel = pickNonEmpty(parsed.model, ref.model);
    const resolvedTrim = pickNonEmpty(parsed.trim, ref.trim);
    const parsedPrice = typeof parsed.targetPrice === 'number' ? parsed.targetPrice : 0;
    const hasExplicitTotalMsrp = /TOTAL\s+MSRP/i.test(readableText) && ref.targetPrice >= 10000;
    const resolvedPrice = hasExplicitTotalMsrp
      ? ref.targetPrice
      : parsedPrice >= 10000
        ? parsedPrice
        : ref.targetPrice;

    return {
      documentSummary: pickNonEmpty(parsed.documentSummary, fallback.documentSummary),
      extractedGuestName: String(parsed.extractedGuestName || '').trim(),
      referenceVehicle: {
        condition: ['New', 'Pre-Owned', 'CPO', 'Any'].includes(parsed.condition)
          ? parsed.condition
          : ref.condition,
        year: yr,
        minYear: yr ? yr - 2 : ref.minYear,
        maxYear: yr ? yr + 1 : ref.maxYear,
        make: resolvedMake,
        model: resolvedModel,
        trim: resolvedTrim,
        bodyCategory: pickNonEmpty(
          parsed.bodyCategory,
          classifyBodyCategory(`${resolvedMake} ${resolvedModel} ${resolvedTrim}`)
        ),
        doors: pickNonEmpty(parsed.doors, ref.doors)
          .replace(/[^0-9]/g, '')
          .slice(0, 1),
        cabStyle: pickNonEmpty(parsed.cabStyle, ref.cabStyle),
        bedLength: pickNonEmpty(parsed.bedLength, ref.bedLength)
          .replace(/[^0-9.]/g, '')
          .trim(),
        drivetrain: ['4WD', 'AWD', 'FWD', 'RWD', 'ANY'].includes(
          String(parsed.drivetrain || '').toUpperCase()
        )
          ? String(parsed.drivetrain).toUpperCase() === 'ANY'
            ? 'Any'
            : String(parsed.drivetrain).toUpperCase()
          : ref.drivetrain,
        powertrain: pickNonEmpty(parsed.powertrain, ref.powertrain || 'Any'),
        engineSpec: pickNonEmpty(parsed.engineSpec, ref.engineSpec),
        targetPrice: resolvedPrice,
        maxMileage: ref.maxMileage,
        exteriorColor: pickNonEmpty(parsed.exteriorColor, ref.exteriorColor),
        interiorColor: String(parsed.interiorColor || '').trim(),
        keyFeatures: Array.from(
          new Set([
            ...(Array.isArray(parsed.keyFeatures)
              ? parsed.keyFeatures.map((f) => String(f).trim()).filter(Boolean)
              : []),
            ...(ref.keyFeatures || []),
          ])
        ).slice(0, 10),
        equivalentPrestonModels: mergedEquiv.slice(0, 8),
      },
    };
  } catch {
    return fallback;
  }
}

/**
 * Scores and ranks EVERY vehicle in the entire prestonmotor.com inventory using the strict
 * priority hierarchy: 1) Make & Model -> 2) Model Year -> 3) Price -> 4) Trim/Drivetrain/Features.
 */
export function scoreInventoryEquivalence(referenceVehicle, catalogVehicles) {
  const ref = referenceVehicle || {};
  const refMake = String(ref.make || '').trim().toLowerCase();
  const refModel = String(ref.model || '').trim();
  const refTrim = String(ref.trim || '').trim();
  const refTrimTier = classifyTrimTier(refTrim);
  const refBody =
    ref.bodyCategory || classifyBodyCategory(`${ref.make || ''} ${ref.model || ''} ${ref.trim || ''}`);
  const refPowertrain = String(ref.powertrain || 'Any').toLowerCase();
  const refDt = String(ref.drivetrain || 'Any').toUpperCase();
  const refPrice = typeof ref.targetPrice === 'number' && ref.targetPrice > 0 ? ref.targetPrice : null;
  const refYear = Number(ref.year) || null;
  const refCond = String(ref.condition || 'Any').toLowerCase();
  const refColor = String(ref.exteriorColor || '').trim();
  const refBed = String(ref.bedLength || '').replace(/'$/, '').trim();
  const refCab = String(ref.cabStyle || '').toLowerCase();
  const refDoors = String(ref.doors || '').trim();
  const refFeatures = Array.isArray(ref.keyFeatures) ? ref.keyFeatures : [];
  const equivModels = Array.isArray(ref.equivalentPrestonModels)
    ? ref.equivalentPrestonModels
    : [];

  const scored = [];

  for (const v of catalogVehicles) {
    let points = 30;
    const matchingHighlights = [];
    const keyDifferences = [];

    const vMake = String(v.make || '').trim();
    const vMakeLower = vMake.toLowerCase();
    const vTitle = String(v.title || '').trim();
    const sameModel = Boolean(refModel && doesVehicleMatchModel(refModel, v));
    const sameMake = Boolean(
      (refMake &&
        (vMakeLower === refMake || (!vMakeLower && vTitle.toLowerCase().includes(refMake)))) ||
        (!refMake && sameModel)
    );
    const isExactMakeAndModel =
      (sameMake && sameModel) || Boolean(refModel && sameModel && !vMakeLower);

    const isSuggestedEquivModel =
      !isExactMakeAndModel &&
      equivModels.some((em) => {
        const emMake = String(em.make || '').trim().toLowerCase();
        const emModel = String(em.model || '').trim();
        return (!emMake || emMake === vMakeLower) && emModel && doesVehicleMatchModel(emModel, v);
      });

    const vBody = classifyBodyCategory(
      `${vMake} ${v.model || ''} ${v.trim || ''} ${v.bodyStyle || ''} ${v.bodyType || ''} ${
        v.commentsSummary || ''
      }`
    );

    // 1. PRIORITY #1: Make & Model Hierarchy
    let makeModelTier = 0;
    let matchTier = 'Closest Segment Alternative';

    if (isExactMakeAndModel) {
      makeModelTier = 4;
      points += 52;
      matchingHighlights.push(`Same ${vMake || ref.make} ${v.model || refModel} Make & Model`);
      matchTier = 'Same Make & Model • Closest Spec';
    } else if (isSuggestedEquivModel) {
      makeModelTier = 3;
      points += 24;
      matchingHighlights.push(`Direct ${refBody} Equivalent (${vMake} ${v.model})`);
      if (refMake && refModel) {
        keyDifferences.push(`${vMake} ${v.model} equivalent to ${ref.make} ${refModel}`);
      }
      matchTier = 'Closest Cross-Brand Equivalent';
    } else if (sameMake && vBody === refBody) {
      makeModelTier = 3;
      points += 22;
      matchingHighlights.push(`Same ${vMake} Brand • ${vBody}`);
      if (refModel) {
        keyDifferences.push(`${vMake} ${v.model} vs. ${ref.make} ${refModel}`);
      }
      matchTier = 'Same Brand • Closest Segment';
    } else if (vBody === refBody) {
      makeModelTier = 2;
      points += 15;
      matchingHighlights.push(`Matching ${vBody} Segment`);
      if (refMake && refModel) {
        keyDifferences.push(`${vMake} ${v.model} in same ${vBody} class`);
      }
      matchTier = sameMake ? 'Same Brand • Closest Segment' : 'Closest Cross-Brand Equivalent';
    } else if (refBody.includes('SUV') && vBody.includes('SUV')) {
      makeModelTier = 1;
      points += 6;
      keyDifferences.push(`${vBody} vs. ${refBody}`);
    } else {
      makeModelTier = 0;
      points -= 28;
      keyDifferences.push(`${vBody} body style`);
    }

    // 2. PRIORITY #2: Model Year Closeness
    const vYear = Number(v.year) || null;
    let yearDistance = 99;
    if (refYear && vYear) {
      const yrDiff = Math.abs(vYear - refYear);
      yearDistance = yrDiff;
      if (yrDiff === 0) {
        points += 24;
        matchingHighlights.push(`Exact ${vYear} Model Year`);
      } else if (yrDiff === 1) {
        points += 20;
        matchingHighlights.push(`Closest ${vYear} Model Year`);
        if (isExactMakeAndModel) keyDifferences.push(`${vYear} model year vs. ${refYear}`);
      } else if (yrDiff === 2) {
        points += 15;
        keyDifferences.push(`${vYear} model year vs. ${refYear}`);
      } else if (yrDiff === 3) {
        points += 10;
        keyDifferences.push(`${vYear} model year vs. ${refYear}`);
      } else if (yrDiff === 4) {
        points += 5;
        keyDifferences.push(`${vYear} model year vs. ${refYear}`);
      } else {
        points -= Math.min(15, Math.max(3, (yrDiff - 4) * 3));
        keyDifferences.push(`${vYear} model year vs. ${refYear}`);
      }
    } else if (!refYear) {
      yearDistance = 0;
    }

    // 3. PRIORITY #3: Price Closeness
    const effectivePrice =
      typeof v.price === 'number' && v.price > 0
        ? v.price
        : typeof v.msrp === 'number' && v.msrp > 0
          ? v.msrp
          : null;
    let priceDistance = Number.MAX_SAFE_INTEGER;
    if (refPrice && effectivePrice) {
      const diff = effectivePrice - refPrice;
      priceDistance = Math.abs(diff);
      const pctDiff = priceDistance / refPrice;
      if (pctDiff <= 0.05) {
        points += 18;
        matchingHighlights.push(
          diff <= 0
            ? `$${Math.round(effectivePrice).toLocaleString()} ($${Math.round(Math.abs(diff)).toLocaleString()} under target)`
            : `$${Math.round(effectivePrice).toLocaleString()} (Within 5% of target)`
        );
      } else if (pctDiff <= 0.1) {
        points += 15;
        matchingHighlights.push(
          diff <= 0
            ? `$${Math.round(effectivePrice).toLocaleString()} ($${Math.round(Math.abs(diff)).toLocaleString()} under target)`
            : `$${Math.round(effectivePrice).toLocaleString()} (Within 10% of target)`
        );
      } else if (pctDiff <= 0.18) {
        points += 11;
        if (diff < 0) {
          matchingHighlights.push(`$${Math.round(Math.abs(diff)).toLocaleString()} below target price`);
        } else {
          keyDifferences.push(`$${Math.round(diff).toLocaleString()} above document price`);
        }
      } else if (pctDiff <= 0.28) {
        points += 5;
        keyDifferences.push(
          diff > 0
            ? `$${Math.round(diff).toLocaleString()} higher price tier`
            : `$${Math.round(Math.abs(diff)).toLocaleString()} lower price tier`
        );
      } else {
        points -= Math.min(16, Math.max(1, Math.round((pctDiff - 0.28) * 28)));
        keyDifferences.push(
          diff > 0
            ? `$${Math.round(diff).toLocaleString()} higher price tier`
            : `$${Math.round(Math.abs(diff)).toLocaleString()} lower price tier`
        );
      }
    } else if (!refPrice) {
      priceDistance = 0;
    }

    // 4. Secondary Tie-Breakers: Trim, Powertrain, Drivetrain, Condition, Color, Features
    if (refTrim && doesVehicleMatchTrim(refTrim, v)) {
      points += 8;
      matchingHighlights.push(`${v.trim || refTrim} Trim`);
      if (isExactMakeAndModel && yearDistance <= 1) {
        matchTier = 'Exact / Near-Identical Match';
      }
    } else if (refTrimTier && classifyTrimTier(v.trim) === refTrimTier && v.trim) {
      points += 4;
      matchingHighlights.push(`Comparable ${v.trim} Equipment Tier`);
      if (refTrim && isExactMakeAndModel) {
        keyDifferences.push(`${v.trim} trim vs. ${refTrim}`);
      }
    } else if (refTrim && v.trim && isExactMakeAndModel) {
      keyDifferences.push(`${v.trim} trim vs. ${refTrim}`);
    }

    const vPowerText = `${v.fuelType || ''} ${v.engine || ''} ${vTitle} ${
      v.commentsSummary || ''
    }`.toLowerCase();
    const vIsHybrid = /hybrid|\bfhev\b|\bhev\b|gas\/electric/i.test(vPowerText);
    const vIsPhev = /plug[\s-]*in|\bphev\b/i.test(vPowerText);
    const vIsElectric = /\belectric\b|\bbev\b|\blightning\b|\bmach-?e\b|\bioniq\b/i.test(vPowerText) && !vIsHybrid;
    const vIsDiesel = /\bdiesel\b|power\s*stroke|duramax/i.test(vPowerText);

    if (refPowertrain && refPowertrain !== 'any') {
      if (refPowertrain.includes('plug') && vIsPhev) {
        points += 6;
        matchingHighlights.push('Plug-In Hybrid Powertrain');
      } else if (refPowertrain.includes('hybrid') && (vIsHybrid || vIsPhev)) {
        points += 6;
        matchingHighlights.push('Hybrid Powertrain');
      } else if (refPowertrain.includes('electric') && vIsElectric) {
        points += 6;
        matchingHighlights.push('All-Electric Powertrain');
      } else if (refPowertrain.includes('diesel') && vIsDiesel) {
        points += 6;
        matchingHighlights.push('Diesel Powertrain');
      } else if (refPowertrain.includes('v8') && /\bv8\b|5\.0l|7\.3l|6\.2l/i.test(vPowerText)) {
        points += 5;
        matchingHighlights.push(`${v.engine || 'V8'} Engine`);
      } else if (refPowertrain.includes('turbo') && /ecoboost|turbo/i.test(vPowerText)) {
        points += 5;
        matchingHighlights.push('Turbocharged Engine');
      } else if (refPowertrain.includes('gas') && !vIsElectric && !vIsDiesel) {
        points += 3;
      } else if (refPowertrain.includes('hybrid') && !vIsHybrid) {
        points -= 3;
        keyDifferences.push(`${v.fuelType || 'Gasoline'} vs. Hybrid`);
      }
    }

    const vDt = String(v.drivetrain || '').toUpperCase();
    if (refDt && refDt !== 'ANY') {
      if (vDt.includes(refDt)) {
        points += 6;
        matchingHighlights.push(`${v.drivetrain || refDt} Drivetrain`);
      } else if ((refDt === '4WD' && vDt.includes('AWD')) || (refDt === 'AWD' && vDt.includes('4WD'))) {
        points += 5;
        matchingHighlights.push(`${v.drivetrain} All-Weather Traction`);
      } else if (vDt) {
        points -= 3;
        keyDifferences.push(`${v.drivetrain} vs. ${refDt}`);
      }
    } else if (v.drivetrain) {
      matchingHighlights.push(`${v.drivetrain} Drivetrain`);
    }

    const vcLower = String(v.condition || '').toLowerCase();
    if (refCond && refCond !== 'any') {
      if (
        (refCond === 'new' && vcLower.includes('new')) ||
        (refCond === 'cpo' && vcLower.includes('certified')) ||
        (refCond === 'pre-owned' && !vcLower.includes('new'))
      ) {
        points += 3;
      } else if (v.condition) {
        keyDifferences.push(`${v.condition} condition`);
      }
    }

    if (refBed) {
      const vBed = (
        v.bedLength ||
        extractBedLengthFromVehicle(v, v.fullCommentsSearchText || v.commentsSummary || '')
      )
        .replace(/'$/, '')
        .trim();
      if (vBed && vBed === refBed) {
        points += 5;
        matchingHighlights.push(formatBedLengthLabel(vBed));
      } else if (vBed) {
        keyDifferences.push(`${formatBedLengthLabel(vBed)} vs. ${formatBedLengthLabel(refBed)}`);
      }
    }
    if (refCab && v.cabStyle) {
      if (v.cabStyle.toLowerCase() === refCab) {
        points += 4;
        matchingHighlights.push(v.cabStyle);
      } else {
        keyDifferences.push(`${v.cabStyle} vs. ${ref.cabStyle}`);
      }
    }
    if (refDoors && v.doors && String(v.doors) === refDoors) {
      points += 2;
    }

    if (refColor && v.exteriorColor) {
      if (doesVehicleMatchColor(refColor, v)) {
        points += 3;
        matchingHighlights.push(`${v.exteriorColor} Exterior`);
      } else {
        keyDifferences.push(`${v.exteriorColor} exterior`);
      }
    }

    const fullHay = `${(v.highlights || []).join(' | ')} | ${v.engine || ''} | ${
      v.exteriorColor || ''
    } | ${v.interiorColor || ''} | ${v.fullCommentsSearchText || v.commentsSummary || ''}`.toLowerCase();

    let featureHits = 0;
    for (const feat of refFeatures) {
      const words = String(feat || '')
        .toLowerCase()
        .replace(/[^a-z0-9\s]/g, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 3);
      if (words.length > 0 && words.some((w) => fullHay.includes(w))) {
        featureHits++;
        if (matchingHighlights.length < 6) {
          matchingHighlights.push(feat);
        }
      }
    }
    points += Math.min(6, featureHits);

    if (matchingHighlights.length < 4 && Array.isArray(v.highlights)) {
      for (const h of v.highlights.slice(0, 4)) {
        if (!matchingHighlights.some((mh) => mh.toLowerCase().includes(h.toLowerCase()))) {
          matchingHighlights.push(h);
        }
        if (matchingHighlights.length >= 5) break;
      }
    }

    const [minBand, maxBand] =
      makeModelTier === 4
        ? [86, 99]
        : makeModelTier === 3
          ? [70, 84]
          : makeModelTier === 2
            ? [58, 77]
            : makeModelTier === 1
              ? [46, 66]
              : [35, 52];
    const similarityScore = Math.max(minBand, Math.min(maxBand, Math.round(points)));
    const priceLabel = effectivePrice
      ? `$${Math.round(effectivePrice).toLocaleString()}`
      : 'Call for Price';

    const whyEquivalent = isExactMakeAndModel
      ? `In-stock ${v.condition} ${vTitle} at ${v.location} (${priceLabel}) matches your ${ref.make} ${ref.model} make & model${
          vYear ? ` (${vYear})` : ''
        }${keyDifferences.length > 0 ? ` (${keyDifferences.slice(0, 2).join('; ')})` : ''}.`
      : `Closest ${vBody.toLowerCase()} equivalent at ${v.location}: ${v.condition} ${vTitle} (${priceLabel}) aligns on ${matchingHighlights
          .slice(0, 3)
          .join(', ')}.`;

    scored.push({
      vehicle: v,
      makeModelTier,
      yearDistance,
      priceDistance,
      rawPoints: points,
      similarityScore,
      matchTier,
      whyEquivalent,
      matchingHighlights: Array.from(new Set(matchingHighlights)).slice(0, 6),
      keyDifferences: Array.from(new Set(keyDifferences)).slice(0, 3),
    });
  }

  // Strict Priority Sort: 1) Make & Model -> 2) Year Closeness -> 3) Price Closeness -> 4) Spec Points
  scored.sort((a, b) => {
    if (b.makeModelTier !== a.makeModelTier) return b.makeModelTier - a.makeModelTier;
    if (refYear && a.yearDistance !== b.yearDistance) return a.yearDistance - b.yearDistance;
    if (refPrice && a.priceDistance !== b.priceDistance) return a.priceDistance - b.priceDistance;
    if (b.rawPoints !== a.rawPoints) return b.rawPoints - a.rawPoints;
    const pa = a.vehicle.price ?? a.vehicle.msrp ?? Number.MAX_SAFE_INTEGER;
    const pb = b.vehicle.price ?? b.vehicle.msrp ?? Number.MAX_SAFE_INTEGER;
    return pa - pb;
  });

  let ceiling = 99;
  for (const item of scored) {
    const minFloor =
      item.makeModelTier === 4
        ? 86
        : item.makeModelTier === 3
          ? 70
          : item.makeModelTier === 2
            ? 58
            : item.makeModelTier === 1
              ? 46
              : 35;
    const adjusted = Math.min(item.similarityScore, ceiling);
    item.similarityScore = Math.max(minFloor, adjusted);
    ceiling = item.similarityScore;
  }

  return scored;
}

export async function findClosestEquivalentsFromDocument({
  fileName = 'uploaded-document',
  mimeType = '',
  base64Data = '',
  extraNotes = '',
}) {
  const cleanB64 = String(base64Data || '')
    .replace(/^data:[^;]+;base64,/, '')
    .replace(/\s+/g, '');

  if (!cleanB64 && !String(extraNotes || '').trim()) {
    const err = new Error('Please choose a document file to upload.');
    err.statusCode = 400;
    throw err;
  }

  const resolvedMime = inferMimeType(fileName, mimeType);
  const buffer = cleanB64 ? Buffer.from(cleanB64, 'base64') : Buffer.alloc(0);
  const readableText = extractReadableTextFromBuffer(buffer, fileName, resolvedMime);
  const detectedVin = extractFirstValidVinFromText(`${readableText} ${extraNotes}`);

  const apiKey = getSetting('gemini_api_key');
  const model = getSetting('gemini_model') || 'gemini-2.5-flash';

  const [vinDecoded, entireCatalog] = await Promise.all([
    decodeVinHint(detectedVin),
    fetchEntirePrestonInventory(),
  ]);

  const extracted = await extractDocumentProfileWithGemini({
    apiKey,
    model,
    fileName,
    mimeType: resolvedMime,
    base64Data: cleanB64,
    readableText,
    vinDecoded,
    extraNotes,
  });

  const referenceVehicle = extracted.referenceVehicle;
  const deterministicRanked = scoreInventoryEquivalence(referenceVehicle, entireCatalog);
  const topShortlist = deterministicRanked.slice(0, 32);

  let finalEquivalents = deterministicRanked.slice(0, 15);
  let overallSummary = extracted.documentSummary;
  let agentMode = apiKey ? `gemini (${model})` : 'smart-equivalence-engine';

  if (apiKey && topShortlist.length > 0) {
    const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(
      model
    )}:generateContent?key=${encodeURIComponent(apiKey)}`;

    const shortlistCompact = topShortlist.map((item) => ({
      vin: item.vehicle.vin,
      title: item.vehicle.title,
      year: item.vehicle.year,
      make: item.vehicle.make,
      model: item.vehicle.model,
      trim: item.vehicle.trim,
      condition: item.vehicle.condition,
      price: item.vehicle.price,
      msrp: item.vehicle.msrp,
      location: item.vehicle.location,
      mileage: item.vehicle.mileage,
      drivetrain: item.vehicle.drivetrain,
      engine: item.vehicle.engine,
      fuelType: item.vehicle.fuelType,
      exteriorColor: item.vehicle.exteriorColor,
      baselineScore: item.similarityScore,
    }));

    const rankPrompt = `You are the Preston Automotive Group Gemini Equivalent-Vehicle Matchmaker.
Select and annotate the 10 to 15 CLOSEST EQUIVALENT vehicles on prestonmotor.com to the guest's uploaded document ("${fileName}").
STRICT RANKING PRIORITY:
1. Make & Model FIRST (every in-stock vehicle matching the document's Make & Model MUST be included and ranked at the top).
2. Closest Model Year SECOND.
3. Closest Price THIRD, followed by trim, drivetrain, and features.`;

    try {
      const rankRes = await fetch(endpoint, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: rankPrompt }] },
          contents: [
            {
              role: 'user',
              parts: [
                {
                  text: JSON.stringify({
                    documentSummary: extracted.documentSummary,
                    targetReferenceVehicle: referenceVehicle,
                    totalPrestonInventoryScanned: entireCatalog.length,
                    shortlistedCandidatesInPriorityOrder: shortlistCompact,
                  }),
                },
              ],
            },
          ],
          generationConfig: {
            temperature: 0.1,
            responseMimeType: 'application/json',
            responseSchema: {
              type: 'OBJECT',
              properties: {
                overallSummary: { type: 'STRING' },
                equivalents: {
                  type: 'ARRAY',
                  items: {
                    type: 'OBJECT',
                    properties: {
                      vin: { type: 'STRING' },
                      similarityScore: { type: 'INTEGER' },
                      matchTier: { type: 'STRING' },
                      whyEquivalent: { type: 'STRING' },
                      matchingHighlights: { type: 'ARRAY', items: { type: 'STRING' } },
                      keyDifferences: { type: 'ARRAY', items: { type: 'STRING' } },
                    },
                    required: [
                      'vin',
                      'similarityScore',
                      'matchTier',
                      'whyEquivalent',
                      'matchingHighlights',
                      'keyDifferences',
                    ],
                  },
                },
              },
              required: ['overallSummary', 'equivalents'],
            },
          },
        }),
        signal: AbortSignal.timeout(30000),
      });

      if (rankRes.ok) {
        const d = await rankRes.json();
        const raw = d?.candidates?.[0]?.content?.parts?.[0]?.text || '{}';
        const parsed = JSON.parse(raw);
        const annByVin = new Map();
        for (const eq of parsed.equivalents || []) {
          if (eq?.vin) annByVin.set(String(eq.vin).trim(), eq);
        }

        if (annByVin.size > 0) {
          finalEquivalents = deterministicRanked.slice(0, 15).map((base) => {
            const ann = annByVin.get(base.vehicle.vin);
            if (!ann) return base;
            return {
              ...base,
              matchTier: pickNonEmpty(ann.matchTier, base.matchTier),
              whyEquivalent: pickNonEmpty(ann.whyEquivalent, base.whyEquivalent),
              matchingHighlights: Array.from(
                new Set([
                  ...(Array.isArray(ann.matchingHighlights) ? ann.matchingHighlights : []),
                  ...base.matchingHighlights,
                ])
              ).slice(0, 6),
              keyDifferences: Array.from(
                new Set([
                  ...(Array.isArray(ann.keyDifferences) ? ann.keyDifferences : []),
                  ...base.keyDifferences,
                ])
              ).slice(0, 3),
            };
          });
          if (parsed.overallSummary) {
            overallSummary = String(parsed.overallSummary).trim();
          }
        }
      }
    } catch {
      agentMode = `gemini-fallback (${model})`;
    }
  } else {
    const locCount = new Set(finalEquivalents.map((m) => m.vehicle.location)).size;
    overallSummary = `${extracted.documentSummary} Scanned all ${entireCatalog.length.toLocaleString()} live prestonmotor.com vehicles and ranked the ${
      finalEquivalents.length
    } closest equivalent vehicle(s) across ${locCount} Preston dealership location(s) (prioritizing Make & Model, Year, and Price).`;
  }

  return {
    fileName,
    mimeType: resolvedMime,
    analyzedAt: new Date().toISOString(),
    agentMode,
    totalInventoryScanned: entireCatalog.length,
    documentSummary: extracted.documentSummary,
    overallSummary,
    extractedGuestName: extracted.extractedGuestName || '',
    referenceVehicle,
    equivalents: finalEquivalents.map((item) => ({
      vin: item.vehicle.vin,
      stockNumber: item.vehicle.stockNumber || '',
      title: item.vehicle.title || '',
      year: item.vehicle.year || null,
      make: item.vehicle.make || '',
      model: item.vehicle.model || '',
      trim: item.vehicle.trim || '',
      condition: item.vehicle.condition || '',
      price: item.vehicle.price ?? null,
      msrp: item.vehicle.msrp ?? null,
      location: item.vehicle.location || 'Preston Automotive Group',
      mileage: typeof item.vehicle.mileage === 'number' ? item.vehicle.mileage : 0,
      drivetrain: item.vehicle.drivetrain || '',
      engine: item.vehicle.engine || '',
      fuelType: item.vehicle.fuelType || '',
      exteriorColor: item.vehicle.exteriorColor || '',
      interiorColor: item.vehicle.interiorColor || '',
      photoUrl: item.vehicle.photoUrl || '',
      listingUrl: item.vehicle.listingUrl || 'https://www.prestonmotor.com',
      similarityScore: item.similarityScore,
      matchTier: item.matchTier,
      whyEquivalent: item.whyEquivalent,
      matchingHighlights: item.matchingHighlights,
      keyDifferences: item.keyDifferences,
    })),
  };
}
