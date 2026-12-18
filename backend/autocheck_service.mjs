import { getSetting } from './db.mjs';
import { isLincolnContext, upgradeLincolnTitleWithGranularTrim } from './natural_language_parser.mjs';
import { lookupPrestonVehicleByVinOrStock } from './preston_scraper.mjs';
import { getStickerPullCredentials } from './window_sticker_service.mjs';

const DEFAULT_IPACKET_PORTAL_URL = 'https://dpapp.autoipacket.com';
const AUTH_LOGIN_URL = 'https://auth-api.autoipacket.com/api/authn/login';
const AUTH_REFRESH_URL = 'https://auth-api.autoipacket.com/api/authn/token/refresh';
const DJAPI_BASE_URL = 'https://djapi.autoipacket.com';
const AIP_CLIENT_ID = 5100206;
const AIP_APP_VERSION = '1.46.1';
const VPIC_DECODE_URL = 'https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVinValuesExtended';
const GEMINI_API_BASE = 'https://generativelanguage.googleapis.com/v1beta/models';
const PRESTON_AUTOCHECK_URL = 'https://www.prestonmotor.com/autocheck.aspx';
const PRESTON_AUTOCHECK_ACCOUNT = 'NQAyADAAOAA2ADYAOAA%3d';

let cachedAuthSession = {
  username: '',
  accessToken: '',
  refreshToken: '',
  obtainedAtMs: 0,
};

const recentAutoCheckPulls = []; // newest first, max 20
const reportHtmlCache = new Map(); // key -> { html, fileName, fetchedAtMs }

export function validateAndNormalizeAutoCheckInput(rawInput) {
  const trimmed = String(rawInput || '').trim();
  if (!trimmed) {
    return {
      valid: false,
      cleanQuery: '',
      cleanAlnum: '',
      queryType: '',
      error: 'Please enter a 17-character VIN or Dealership Stock Number.',
    };
  }

  const hasExplicitStock = /^\s*(?:stock|stk)\b/i.test(trimmed);
  const hasExplicitVin = /^\s*vin\b/i.test(trimmed);
  const upper = trimmed.toUpperCase();

  if (!hasExplicitStock) {
    const embedded = upper.match(/\b([A-HJ-NPR-Z0-9]{17})\b/);
    if (embedded && /[A-Z]/.test(embedded[1]) && /\d/.test(embedded[1])) {
      return {
        valid: true,
        cleanQuery: embedded[1],
        cleanAlnum: embedded[1],
        queryType: 'vin',
        error: '',
      };
    }
  }

  const stripped = trimmed
    .replace(/^\s*(?:vin\s*(?:number|#|no\.?)?|stock\s*(?:number|#|no\.?)?|stk\s*(?:number|#|no\.?)?)\s*[:#\-]?\s*/i, '')
    .replace(/^#+/, '')
    .trim();
  const collapsed = stripped.replace(/[\s\-]+/g, '').toUpperCase();
  const alnum = collapsed.replace(/[^A-Z0-9]/g, '');

  if (alnum.length < 2) {
    return {
      valid: false,
      cleanQuery: collapsed,
      cleanAlnum: alnum,
      queryType: '',
      error: 'Please enter a valid VIN or Stock Number (at least 2 alphanumeric characters).',
    };
  }

  if ((hasExplicitVin || collapsed.length === 17) && !hasExplicitStock && collapsed.length === 17) {
    if (/[IOQ]/.test(collapsed)) {
      return {
        valid: false,
        cleanQuery: collapsed,
        cleanAlnum: alnum,
        queryType: 'vin',
        error: 'Standard 17-character VINs never contain the letters I, O, or Q.',
      };
    }
    if (!/^[A-HJ-NPR-Z0-9]{17}$/.test(collapsed)) {
      return {
        valid: false,
        cleanQuery: collapsed,
        cleanAlnum: alnum,
        queryType: 'vin',
        error: 'VIN must contain only letters A–Z (excluding I, O, Q) and digits 0–9.',
      };
    }
    return {
      valid: true,
      cleanQuery: collapsed,
      cleanAlnum: collapsed,
      queryType: 'vin',
      error: '',
    };
  }

  if (collapsed.length > 17 && !hasExplicitStock) {
    return {
      valid: false,
      cleanQuery: collapsed.slice(0, 17),
      cleanAlnum: alnum.slice(0, 17),
      queryType: '',
      error: 'Input is longer than a 17-character VIN. Enter a 17-character VIN or Stock Number.',
    };
  }

  return {
    valid: true,
    cleanQuery: stripped.replace(/\s+/g, '').toUpperCase(),
    cleanAlnum: alnum,
    queryType: 'stock',
    error: '',
  };
}

function buildAipHeaders(accessToken) {
  return {
    Authorization: `bearer ${accessToken}`,
    'AIP-Application-Type': '3',
    'AIP-Application-Version': AIP_APP_VERSION,
    'AIP-Time-Zone': 'America/New_York',
    Accept: 'application/json',
  };
}

async function authenticateAutoIPacket({ forceFresh = false } = {}) {
  const { username, password } = getStickerPullCredentials();
  const now = Date.now();
  if (
    !forceFresh &&
    cachedAuthSession.accessToken &&
    cachedAuthSession.username === username &&
    now - cachedAuthSession.obtainedAtMs < 25 * 60 * 1000
  ) {
    return cachedAuthSession.accessToken;
  }

  if (!forceFresh && cachedAuthSession.refreshToken && cachedAuthSession.username === username) {
    try {
      const refRes = await fetch(AUTH_REFRESH_URL, {
        method: 'POST',
        headers: {
          Authorization: `bearer ${cachedAuthSession.refreshToken}`,
          Accept: 'application/json',
        },
        signal: AbortSignal.timeout(12000),
      });
      if (refRes.ok) {
        const refData = await refRes.json();
        if (refData?.access_token) {
          cachedAuthSession = {
            username,
            accessToken: refData.access_token,
            refreshToken: refData.refresh_token || cachedAuthSession.refreshToken,
            obtainedAtMs: Date.now(),
          };
          return cachedAuthSession.accessToken;
        }
      }
    } catch {
      // Fall through to full login
    }
  }

  const res = await fetch(AUTH_LOGIN_URL, {
    method: 'POST',
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      username,
      password,
      client_id: AIP_CLIENT_ID,
    }),
    signal: AbortSignal.timeout(15000),
  });

  let data = {};
  try {
    data = await res.json();
  } catch {
    data = {};
  }
  if (!res.ok || !data.access_token) {
    const err = new Error(
      `Unable to sign in to Auto iPacket (${DEFAULT_IPACKET_PORTAL_URL}): ${data.detail || `HTTP ${res.status}`}`
    );
    err.statusCode = res.status === 401 ? 401 : 502;
    throw err;
  }

  cachedAuthSession = {
    username,
    accessToken: data.access_token,
    refreshToken: data.refresh_token || '',
    obtainedAtMs: Date.now(),
  };
  return cachedAuthSession.accessToken;
}

async function fetchAipWithAutoRefresh(url) {
  let token = await authenticateAutoIPacket({ forceFresh: false });
  let res = await fetch(url, {
    headers: buildAipHeaders(token),
    signal: AbortSignal.timeout(18000),
  });
  if (res.status === 401 || res.status === 403) {
    token = await authenticateAutoIPacket({ forceFresh: true });
    res = await fetch(url, {
      headers: buildAipHeaders(token),
      signal: AbortSignal.timeout(18000),
    });
  }
  return res;
}

function pickBestMatchingVehicle(vehicles, cleanAlnum) {
  if (!Array.isArray(vehicles) || vehicles.length === 0) return null;
  for (const v of vehicles) {
    const vin = String(v?.vin || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (vin && vin === cleanAlnum) return v;
  }
  for (const v of vehicles) {
    const stock = String(v?.stock || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (stock && stock === cleanAlnum) return v;
  }
  if (cleanAlnum.length >= 6 && cleanAlnum.length < 17) {
    for (const v of vehicles) {
      const vin = String(v?.vin || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
      if (vin.length === 17 && vin.endsWith(cleanAlnum)) return v;
    }
  }
  if (vehicles.length === 1) return vehicles[0];
  return null;
}

export function prepareStandaloneAutoCheckHtml(rawHtml, { vehicleTitle = '', vin = '' } = {}) {
  if (!rawHtml || !rawHtml.trim()) return '';
  let cleaned = rawHtml
    .replace(/<script[^>]+src="\/[^"]+"[^>]*>\s*<\/script>/gi, '')
    .replace(/href="\/\//g, 'href="https://')
    .replace(/src="\/\//g, 'src="https://');
  const headInjection = `<base href="https://www.autocheck.com/"><style>body{background-color:#ffffff !important;}@media print{.no-print,.modal,.modal-backdrop{display:none !important;}body{-webkit-print-color-adjust:exact;print-color-adjust:exact;}}</style>`;
  if (!/<base\s/i.test(cleaned)) {
    cleaned = cleaned.replace(/<head[^>]*>/i, (m) => `${m}${headInjection}`);
  }
  if (vehicleTitle && !/<title[^>]*>/i.test(cleaned)) {
    const t = `<title>AutoCheck History Report - ${vehicleTitle}${vin ? ` (${vin})` : ''}</title>`;
    cleaned = cleaned.replace(/<head[^>]*>/i, (m) => `${m}${t}`);
  }
  return cleaned;
}

function stripHtmlTags(html) {
  return String(html || '')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/&times;/gi, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export function parseAutoCheckReportHtml(html) {
  const plain = stripHtmlTags(html);
  const pick = (re) => {
    const m = plain.match(re);
    return m && m[1] ? m[1].trim() : '';
  };

  const reportRunAt = pick(/Report\s+run:\s*([0-9]{1,2}\/[0-9]{1,2}\/[0-9]{4}(?:\s+[0-9:]{4,8}\s*[A-Z]{2,4})?)/i);
  const extractedVin = pick(/\bVIN:\s*([A-HJ-NPR-Z0-9]{17})\b/i).toUpperCase();
  const decodedHeaderTitle = pick(/((?:19|20)\d{2}\s+[A-Za-z0-9\-]+(?:\s+[A-Za-z0-9\-\/().]+){1,9})\s+VIN:\s*[A-HJ-NPR-Z0-9]{17}/);
  const vehicleClass = pick(/Class:\s*(.+?)(?=\s+(?:Country\s+of\s+Assembly|Vehicle\s+Age|Estimated\s+In\s+Service|Last\s+Reported\s+Odometer)\s*:)/i);
  const countryOfAssembly = pick(/Country\s+of\s+Assembly:\s*(.+?)(?=\s+(?:Vehicle\s+Age|Estimated\s+In\s+Service|Last\s+Reported\s+Odometer)\s*:)/i);
  const estimatedInService = pick(/Estimated\s+In\s+Service:\s*([0-9]{1,2}\/[0-9]{1,2}\/[0-9]{4}|[0-9]{1,2}\/[0-9]{4})/i);
  const lastReportedOdometer = pick(/Last\s+Reported\s+Odometer:\s*([0-9,]+(?:\s*\([0-9\/]+\))?)/i);
  const vehicleUsage =
    pick(/Vehicle\s+Usage\s+([A-Za-z][A-Za-z\s\/\-]{1,28}?)(?=\s+(?:AutoCheck\s+Score|Calculated\s+Owners|Multiple\s+Owners|Owner\s+History))/i) ||
    pick(/Usage:\s*([A-Za-z][A-Za-z\s\/\-]{1,24}?)(?=\s+Event\s+Date)/i);

  let autoCheckScore = null;
  let similarScoreMin = null;
  let similarScoreMax = null;
  const triplet = plain.match(/AutoCheck\s+Score\s+(\d{1,3})\s+(\d{1,3})\s+(\d{1,3})\s+AutoCheck\s+Score/i);
  if (triplet) {
    autoCheckScore = Number(triplet[1]);
    similarScoreMin = Number(triplet[2]);
    similarScoreMax = Number(triplet[3]);
  }
  const rangeM = plain.match(/Similar\s+vehicles\s+usually\s+range\s+between\s+(\d{1,3})\s+and\s+(\d{1,3})/i);
  if (rangeM) {
    if (similarScoreMin == null) similarScoreMin = Number(rangeM[1]);
    if (similarScoreMax == null) similarScoreMax = Number(rangeM[2]);
  }
  const outlookM = plain.match(/has\s+a\s+(\d{1,3})%\s+likelihood\s+that\s+it\s+will\s+be\s+on\s+the\s+road\s+in\s+5\s+years/i);
  const fiveYearOutlookPercent = outlookM ? Number(outlookM[1]) : null;
  const buybackProtectionEligible =
    /eligible\s+for\s+Buyback\s+Protection/i.test(plain) &&
    !/not\s+eligible\s+for\s+Buyback\s+Protection/i.test(plain);

  let ownerCount = null;
  for (const m of plain.matchAll(/\b(?:19|20)\d{2}\s+Owner\s+(\d{1,2})\b/g)) {
    const n = Number(m[1]);
    if (n > (ownerCount || 0)) ownerCount = n;
  }

  const glanceCategories = [
    'State Title Brand',
    'Auction Brand / Issues',
    'Accident / Damage',
    'Open Recall Check',
    'Insurance Loss / Transfer',
    'Odometer Check',
    'Certified Pre-Owned',
    'Service / Repair',
    'Additional History',
  ];
  const atAGlanceChecks = [];
  let titleBrandStatus = 'Clean';
  let accidentDamageStatus = 'No Accidents or Damage Reported';
  let openRecallStatus = 'No Open Recalls';
  let odometerStatus = 'No Issue';
  let serviceRecordsSummary = '';

  const glanceBlockM = plain.match(
    /Vehicle\s+History\s+at\s+a\s+Glance([\s\S]{0,1800}?)(?:This\s+vehicle\s+is\s+(?:not\s+)?eligible\s+for\s+Buyback|Accident\s+&\s+Damage\s+Back\s+To\s+Top)/i
  );
  const glanceText = glanceBlockM ? glanceBlockM[1] : plain;
  for (let i = 0; i < glanceCategories.length; i++) {
    const cat = glanceCategories[i];
    const nextEsc = glanceCategories
      .slice(i + 1)
      .map((c) => c.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
      .join('|');
    const boundary = nextEsc ? `(?=\\s+(?:${nextEsc})\\b)` : '(?=\\s*(?:-->|$|This\\s+vehicle))';
    const escCat = cat.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const m = glanceText.match(new RegExp(`${escCat}\\s+(.+?)${boundary}`, 'i'));
    if (!m) continue;
    const rawVal = m[1].replace(/VIEW SERVICE HISTORY/gi, '').replace(/-->/g, '').replace(/\s+/g, ' ').trim();
    if (!rawVal) continue;
    const lower = rawVal.toLowerCase();
    const hasProblem =
      (lower.includes('issue reported') ||
        lower.includes('brand reported') ||
        lower.includes('accident reported') ||
        lower.includes('damage reported') ||
        lower.includes('open recall') ||
        lower.includes('salvage') ||
        lower.includes('lemon') ||
        lower.includes('flood')) &&
      !lower.includes('no issue') &&
      !lower.includes('no open recall') &&
      !lower.includes('no accident');
    let shortStatus = rawVal;
    let detail = '';
    if (rawVal.endsWith('No Issue') && rawVal.length > 'No Issue'.length) {
      detail = rawVal.slice(0, -'No Issue'.length).trim();
      shortStatus = detail || 'No Issue';
    }
    atAGlanceChecks.push({ category: cat, status: shortStatus, detail, passed: !hasProblem });
    if (cat === 'State Title Brand') titleBrandStatus = shortStatus;
    if (cat === 'Accident / Damage') accidentDamageStatus = shortStatus;
    if (cat === 'Open Recall Check') openRecallStatus = shortStatus;
    if (cat === 'Odometer Check') odometerStatus = shortStatus;
    if (cat === 'Service / Repair') serviceRecordsSummary = shortStatus;
  }

  const historyEvents = [];
  for (const tr of String(html || '').matchAll(/<tr[^>]*>([\s\S]*?)<\/tr>/gi)) {
    const cells = [...tr[1].matchAll(/<td[^>]*>([\s\S]*?)<\/td>/gi)].map((td) => stripHtmlTags(td[1]));
    if (cells.length >= 4 && /^\d{2}\/\d{2}\/\d{4}$/.test(cells[0])) {
      historyEvents.push({
        eventDate: cells[0],
        location: cells.length >= 5 ? cells[1] : '',
        odometer: cells.length >= 5 ? cells[2] : cells[1],
        dataSource: cells.length >= 5 ? cells[3] : cells[2],
        details: cells.length >= 5 ? cells.slice(4).join(' • ') : cells.slice(3).join(' • '),
      });
    }
  }

  return {
    reportRunAt,
    decodedHeaderTitle,
    extractedVin,
    vehicleClass,
    countryOfAssembly,
    estimatedInService,
    lastReportedOdometer,
    vehicleUsage,
    autoCheckScore,
    similarScoreMin,
    similarScoreMax,
    fiveYearOutlookPercent,
    buybackProtectionEligible,
    ownerCount,
    titleBrandStatus,
    accidentDamageStatus,
    openRecallStatus,
    odometerStatus,
    serviceRecordsSummary,
    atAGlanceChecks,
    historyEvents,
  };
}

export function listRecentAutoCheckReports() {
  return recentAutoCheckPulls.slice(0, 15);
}

export function getCachedAutoCheckReportForKey(rawKey) {
  const key = String(rawKey || '').trim().toUpperCase();
  return reportHtmlCache.get(key) || null;
}

export async function pullAutoCheckByVinOrStock(rawQuery) {
  const check = validateAndNormalizeAutoCheckInput(rawQuery);
  if (!check.valid) {
    const err = new Error(check.error);
    err.statusCode = 400;
    throw err;
  }

  const searchIpacket = async (term, targetAlnum) => {
    const url = `${DJAPI_BASE_URL}/v3/filter/vehicle?search=${encodeURIComponent(term)}&page=1&page_size=25`;
    const res = await fetchAipWithAutoRefresh(url);
    if (!res.ok) {
      throw new Error(`Auto iPacket vehicle lookup failed (HTTP ${res.status}).`);
    }
    const body = await res.json();
    const vehicles = body?.results?.vehicles || (Array.isArray(body?.results) ? body.results : []);
    return pickBestMatchingVehicle(vehicles, targetAlnum);
  };

  let matchedVehicle = await searchIpacket(check.cleanQuery, check.cleanAlnum);
  let fallbackVin = check.queryType === 'vin' ? check.cleanAlnum : '';
  let fallbackStock = check.queryType === 'stock' ? check.cleanQuery : '';

  if (!matchedVehicle) {
    try {
      const prestonLookup = await lookupPrestonVehicleByVinOrStock(check.cleanQuery);
      if (prestonLookup?.vehicles?.length > 0) {
        const v0 = prestonLookup.vehicles[0];
        if (v0.vin && v0.vin.length === 17) {
          fallbackVin = v0.vin.toUpperCase();
          fallbackStock = v0.stockNumber || fallbackStock;
          matchedVehicle = await searchIpacket(fallbackVin, fallbackVin);
        }
      }
    } catch {
      // Ignore Preston catalog fallback errors
    }
  }

  let packetDetails = null;
  let reportUrl = '';
  let msrpPdfUrl = '';
  let rawHtml = '';

  if (matchedVehicle?.vehicle_id) {
    const vid = matchedVehicle.vehicle_id;
    const [vehRes, modRes] = await Promise.all([
      fetchAipWithAutoRefresh(`${DJAPI_BASE_URL}/v1/packets/vehicle/${vid}`).catch(() => null),
      fetchAipWithAutoRefresh(`${DJAPI_BASE_URL}/v1/packets/vehicle/module-v2/${vid}`),
    ]);
    if (vehRes && vehRes.ok) {
      try {
        packetDetails = await vehRes.json();
      } catch {
        packetDetails = null;
      }
    }
    if (modRes.ok) {
      const modJson = await modRes.json();
      for (const m of modJson?.modules || []) {
        const label = String(m?.label || '').toLowerCase();
        const name = String(m?.module_name || '').toLowerCase();
        const url = String(m?.url || '').trim();
        if (
          !reportUrl &&
          url &&
          (m?.module_id === 2047 ||
            label.includes('autocheck') ||
            name.includes('authisrep') ||
            url.toLowerCase().includes('fetch_autocheck'))
        ) {
          reportUrl = url;
        }
        if (
          !msrpPdfUrl &&
          url &&
          (m?.module_id === 7 || name === 'msrp' || label.includes('msrp'))
        ) {
          msrpPdfUrl = url;
        }
      }
    }
    if (reportUrl) {
      const htmlRes = await fetch(reportUrl, { signal: AbortSignal.timeout(25000) });
      if (htmlRes.ok) {
        rawHtml = await htmlRes.text();
      }
    }
  }

  const resolvedVin = String(packetDetails?.vin || matchedVehicle?.vin || fallbackVin || '')
    .trim()
    .toUpperCase();
  const resolvedStock = String(packetDetails?.stock || matchedVehicle?.stock || fallbackStock || '').trim();

  if (!rawHtml && resolvedVin.length === 17) {
    try {
      const b64 = Buffer.from(resolvedVin, 'utf16le').toString('base64');
      const fbUrl = `${PRESTON_AUTOCHECK_URL}?vin=${encodeURIComponent(b64)}&account=${PRESTON_AUTOCHECK_ACCOUNT}`;
      const fbRes = await fetch(fbUrl, { signal: AbortSignal.timeout(20000) });
      if (fbRes.ok) {
        const txt = await fbRes.text();
        if (/autocheck/i.test(txt)) {
          rawHtml = txt;
          if (!reportUrl) reportUrl = fbUrl;
        }
      }
    } catch {
      // Ignore fallback error
    }
  }

  if (!matchedVehicle && !rawHtml) {
    const err = new Error(
      check.queryType === 'stock'
        ? `No vehicle matching Stock Number "${check.cleanQuery}" was found in Auto iPacket or Preston Automotive Group inventory.`
        : `No AutoCheck History Report was found in Auto iPacket for "${check.cleanQuery}".`
    );
    err.statusCode = 404;
    throw err;
  }

  if (!rawHtml) {
    const err = new Error(
      `Vehicle ${resolvedVin || check.cleanQuery} was found in Auto iPacket, but an AutoCheck History Report module is not attached yet.`
    );
    err.statusCode = 404;
    throw err;
  }

  const parsed = parseAutoCheckReportHtml(rawHtml);
  const finalVin = resolvedVin || parsed.extractedVin || check.cleanAlnum;
  const pv = packetDetails || matchedVehicle || {};
  let vpic = null;
  if (finalVin.length === 17) {
    try {
      const vr = await fetch(`${VPIC_DECODE_URL}/${encodeURIComponent(finalVin)}?format=json`, {
        signal: AbortSignal.timeout(10000),
      });
      if (vr.ok) {
        const vd = await vr.json();
        vpic = vd?.Results?.[0] || null;
      }
    } catch {
      vpic = null;
    }
  }

  const year = Number(pv.year || vpic?.ModelYear) || null;
  const make = String(pv.make || vpic?.Make || '').trim();
  const model = String(pv.model || vpic?.Model || '').trim();
  const trim = String(pv.trim || vpic?.Trim || vpic?.Series || '').trim();
  const titleParts = [
    ...(year ? [String(year)] : []),
    ...(make ? [make] : []),
    ...(model ? [model] : []),
    ...(trim && !model.toLowerCase().includes(trim.toLowerCase()) ? [trim] : []),
  ];
  let vehicleTitle =
    titleParts.join(' ') || parsed.decodedHeaderTitle || (finalVin ? `VIN ${finalVin}` : check.cleanQuery);
  if (isLincolnContext({ make, model, trim })) {
    vehicleTitle = upgradeLincolnTitleWithGranularTrim(vehicleTitle, trim);
  }

  const standaloneHtml = prepareStandaloneAutoCheckHtml(rawHtml, {
    vehicleTitle,
    vin: finalVin,
  });
  const fileKey = finalVin || resolvedStock.toUpperCase() || check.cleanAlnum;
  const fileName = `AutoCheck-${fileKey}.html`;
  reportHtmlCache.set(fileKey, {
    html: standaloneHtml,
    fileName,
    fetchedAtMs: Date.now(),
  });

  const creds = getStickerPullCredentials();
  const storeName = String(pv.company_store_id?.store_full_name || '').trim();
  let price = null;
  if (Array.isArray(pv.vehicle_price)) {
    for (const item of pv.vehicle_price) {
      const p = Number(item?.price);
      if (p > 0) {
        price = p;
        if (item?.price_type_id?.price_type_id === 2) break;
      }
    }
  }

  const geminiKey = (getSetting('gemini_api_key') || process.env.GEMINI_API_KEY || '').trim();
  const geminiModel = (getSetting('gemini_model') || 'gemini-2.5-flash').trim();
  let geminiSummary = '';
  let geminiAnalyzed = false;
  if (geminiKey) {
    try {
      const gRes = await fetch(
        `${GEMINI_API_BASE}/${encodeURIComponent(geminiModel)}:generateContent?key=${encodeURIComponent(geminiKey)}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            contents: [
              {
                role: 'user',
                parts: [
                  {
                    text: `Write a concise 2-sentence salesperson AutoCheck History Report summary for ${vehicleTitle} (VIN ${finalVin}) based on: ${JSON.stringify({
                      autoCheckScore: parsed.autoCheckScore,
                      ownerCount: parsed.ownerCount,
                      titleBrandStatus: parsed.titleBrandStatus,
                      accidentDamageStatus: parsed.accidentDamageStatus,
                      serviceRecordsSummary: parsed.serviceRecordsSummary,
                      buybackProtectionEligible: parsed.buybackProtectionEligible,
                    })}`,
                  },
                ],
              },
            ],
            generationConfig: {
              temperature: 0.1,
              responseMimeType: 'application/json',
            },
          }),
          signal: AbortSignal.timeout(15000),
        }
      );
      if (gRes.ok) {
        const gJson = await gRes.json();
        const rawTxt = gJson?.candidates?.[0]?.content?.parts?.[0]?.text || '';
        if (rawTxt) {
          const obj = JSON.parse(rawTxt);
          if (obj?.salesSummary) {
            geminiSummary = String(obj.salesSummary).trim();
            geminiAnalyzed = true;
          }
        }
      }
    } catch {
      geminiAnalyzed = false;
    }
  }

  const pulledAt = new Date().toISOString();
  const defaultSummary = [
    `Official Experian AutoCheck History Report retrieved via Auto iPacket for ${vehicleTitle}${finalVin ? ` (VIN ${finalVin})` : ''}${resolvedStock ? ` • Stock #${resolvedStock}` : ''}.`,
    parsed.autoCheckScore != null ? `AutoCheck Score: ${parsed.autoCheckScore}/100.` : '',
    parsed.ownerCount != null ? `${parsed.ownerCount} reported owner${parsed.ownerCount === 1 ? '' : 's'}.` : '',
    `Title: ${parsed.titleBrandStatus} • Accidents/Damage: ${parsed.accidentDamageStatus}.`,
  ]
    .filter(Boolean)
    .join(' ');

  const result = {
    vin: finalVin,
    stockNumber: resolvedStock,
    queryUsed: check.cleanQuery,
    queryType: check.queryType,
    vehicleId: Number(pv.vehicle_id) || null,
    portalUrl: DEFAULT_IPACKET_PORTAL_URL,
    accountEmail: creds.username,
    pulledAt,
    reportRunAt: parsed.reportRunAt,
    year,
    make,
    model,
    trim,
    vehicleTitle,
    storeName,
    condition: String(pv.vehicle_condition_label || pv.stock_type || '').trim(),
    price,
    mileage: Number(String(pv.miles || '').replace(/[^0-9]/g, '')) || null,
    exteriorColor: String(pv.color || '').trim(),
    interiorColor: String(pv.interior_color || '').trim(),
    engine: String(pv.engine_description || '').trim(),
    transmission: String(pv.transmission_description || '').trim(),
    drivetrain: String(pv.drive_train || '').trim(),
    vehicleClass: parsed.vehicleClass,
    countryOfAssembly: parsed.countryOfAssembly,
    estimatedInService: parsed.estimatedInService,
    lastReportedOdometer: parsed.lastReportedOdometer,
    vehicleUsage: parsed.vehicleUsage,
    autoCheckScore: parsed.autoCheckScore,
    similarScoreMin: parsed.similarScoreMin,
    similarScoreMax: parsed.similarScoreMax,
    fiveYearOutlookPercent: parsed.fiveYearOutlookPercent,
    buybackProtectionEligible: parsed.buybackProtectionEligible,
    ownerCount: parsed.ownerCount,
    titleBrandStatus: parsed.titleBrandStatus,
    accidentDamageStatus: parsed.accidentDamageStatus,
    openRecallStatus: parsed.openRecallStatus,
    odometerStatus: parsed.odometerStatus,
    serviceRecordsSummary: parsed.serviceRecordsSummary,
    atAGlanceChecks: parsed.atAGlanceChecks,
    historyEvents: parsed.historyEvents,
    salesSummary: geminiSummary || defaultSummary,
    reportUrl,
    msrpPdfUrl,
    inlineServerReportUrl: `/api/autocheck/report/${encodeURIComponent(fileKey)}`,
    fileName,
    reportHtml: standaloneHtml,
    pdfBase64: '',
    reportSizeBytes: Buffer.byteLength(standaloneHtml, 'utf8'),
    geminiAnalyzed,
    geminiToolInvoked: false,
  };

  const entryKey = finalVin || resolvedStock.toUpperCase();
  const existingIdx = recentAutoCheckPulls.findIndex(
    (e) => (e.vin && e.vin === finalVin) || (e.stockNumber && e.stockNumber.toUpperCase() === entryKey)
  );
  if (existingIdx !== -1) recentAutoCheckPulls.splice(existingIdx, 1);
  recentAutoCheckPulls.unshift({
    vin: finalVin,
    stockNumber: resolvedStock,
    queryUsed: check.cleanQuery,
    year,
    make,
    model,
    trim,
    vehicleTitle,
    storeName,
    autoCheckScore: parsed.autoCheckScore,
    ownerCount: parsed.ownerCount,
    accidentStatus: parsed.accidentDamageStatus,
    pulledAt,
    reportUrl,
  });
  if (recentAutoCheckPulls.length > 20) recentAutoCheckPulls.length = 20;

  return result;
}
