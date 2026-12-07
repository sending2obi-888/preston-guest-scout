import crypto from 'node:crypto';
import { formatVehicleTargetLabel, getSetting } from './db.mjs';
import { evaluateInventoryWithGeminiAgent } from './gemini_agent.mjs';
import {
  extractBedLengthFromVehicle,
  extractCabStyleFromText,
  extractDoorsFromVehicle,
  isLincolnContext,
  upgradeLincolnVehicleTrimAndTitle,
} from './natural_language_parser.mjs';
import { enrichLincolnVehiclesFromVdp } from './preston_scraper.mjs';

const USER_AGENT =
  'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

function isPrivateOrBlockedHost(hostname) {
  const h = String(hostname || '').trim().toLowerCase();
  if (!h || !h.includes('.')) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h === '0.0.0.0' ||
    h === '::1'
  ) {
    return true;
  }
  if (/^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)/.test(h)) {
    return true;
  }
  return false;
}

export function normalizeDealershipWebsiteUrl(rawInput) {
  let trimmed = String(rawInput || '').trim();
  if (!trimmed) {
    const err = new Error('Please enter a dealership website URL (for example: koonsford.com).');
    err.statusCode = 400;
    throw err;
  }
  if (!/^https?:\/\//i.test(trimmed)) {
    trimmed = `https://${trimmed}`;
  }
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    const err = new Error('Please enter a valid dealership website (for example: koonsford.com).');
    err.statusCode = 400;
    throw err;
  }
  if (isPrivateOrBlockedHost(parsed.hostname)) {
    const err = new Error('Please enter a public dealership website domain.');
    err.statusCode = 400;
    throw err;
  }

  const host = parsed.hostname.toLowerCase();
  const baseOrigin = `${parsed.protocol}//${parsed.host}`;
  const cleanDomain = host.startsWith('www.') ? host.slice(4) : host;
  const slug = cleanDomain.split('.')[0] || cleanDomain;
  const fallbackDealerName =
    slug
      .split(/[-_]+/)
      .filter(Boolean)
      .map((w) => w[0].toUpperCase() + w.slice(1))
      .join(' ') || cleanDomain;

  return {
    entryUrl: parsed.toString(),
    entryPathname: parsed.pathname || '/',
    baseOrigin,
    host,
    cleanDomain,
    fallbackDealerName,
  };
}

function resolveRelativeUrl(raw, baseOrigin) {
  const s = String(raw || '').trim();
  if (!s) return '';
  if (/^https?:\/\//i.test(s)) return s;
  if (s.startsWith('//')) return `https:${s}`;
  if (s.startsWith('/')) return `${baseOrigin}${s}`;
  return `${baseOrigin}/${s}`;
}

function cleanHtmlEntities(str) {
  return String(str || '')
    .replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&nbsp;/g, ' ');
}

function normalizeDrivetrain(rawUpper) {
  const s = String(rawUpper || '').toUpperCase();
  if (s.includes('4X4') || s.includes('FOUR WHEEL DRIVE')) return '4WD';
  if (s.includes('ALL WHEEL DRIVE') || s.includes('ALL-WHEEL')) return 'AWD';
  if (s.includes('4WD/AWD')) return 'AWD / 4WD';
  if (s.includes('4WD')) return '4WD';
  if (s.includes('AWD')) return 'AWD';
  if (s.includes('RWD') || s.includes('REAR WHEEL DRIVE')) return 'RWD';
  if (s.includes('FWD') || s.includes('FRONT WHEEL DRIVE')) return 'FWD';
  return '';
}

async function fetchTextSafe(url, timeoutMs = 11000) {
  try {
    const res = await fetch(url, {
      headers: {
        'User-Agent': USER_AGENT,
        Accept: 'application/json, text/html, application/xhtml+xml, */*;q=0.8',
      },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) return null;
    const text = await res.text();
    return text && text.trim() ? text : null;
  } catch {
    return null;
  }
}

function extractDealerNameFromHtml(html) {
  const og = html.match(/<meta[^>]+property=["']og:site_name["'][^>]+content=["']([^"']+)["']/i);
  if (og?.[1]) {
    const v = cleanHtmlEntities(og[1]).trim();
    if (v && v.length <= 70) return v;
  }
  const titleMatch = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
  if (titleMatch?.[1]) {
    const raw = cleanHtmlEntities(titleMatch[1]).replace(/\s+/g, ' ').trim();
    const parts = raw
      .split(/\s*[|\-–—•]\s*/)
      .map((p) => p.trim())
      .filter(Boolean);
    if (parts.length >= 2) {
      const last = parts[parts.length - 1];
      if (!/inventory/i.test(last) && last.length <= 65) return last;
      return parts[0];
    }
    if (raw.length <= 65) return raw;
  }
  return '';
}

function parsePriceLibrary(b64String) {
  const prices = { finalPrice: null, msrp: null, dealerFee: null };
  if (!b64String) return prices;
  try {
    const decoded = Buffer.from(b64String, 'base64').toString('utf8');
    const kv = {};
    for (const entry of decoded.split(';')) {
      const idx = entry.indexOf(':');
      if (idx === -1) continue;
      const k = entry.slice(0, idx).trim();
      const v = parseFloat(entry.slice(idx + 1).trim());
      if (!Number.isNaN(v) && v > 0) kv[k] = v;
    }
    prices.msrp = kv['MSRP'] || kv['calc_MSRP'] || null;
    prices.finalPrice =
      kv['calc_FINAL PRICE'] ||
      kv['Internet Price'] ||
      kv['Selling Price'] ||
      kv['calc_INTERNET PRICE'] ||
      prices.msrp ||
      null;
    prices.dealerFee = kv['Dealer Processing Fee'] || kv['calc_Dealer Doc Fee'] || null;
  } catch {}
  return prices;
}

function parseDealerOnCard(vc, baseOrigin, fallbackDealerName) {
  const vin = String(vc?.VehicleVin || '').trim().toUpperCase();
  if (!vin) return null;
  const prices = parsePriceLibrary(vc.VehiclePriceLibrary);
  const price =
    prices.finalPrice ||
    (vc.VehicleInternetPrice > 0 ? vc.VehicleInternetPrice : null) ||
    (vc.VehicleMsrp > 0 ? vc.VehicleMsrp : null);

  const rawHighlights = Array.isArray(vc.VehicleHighlightsModel?.Highlights)
    ? vc.VehicleHighlightsModel.Highlights.filter(Boolean)
    : [];
  const comments = cleanHtmlEntities(String(vc.VehicleComments || '').replace(/<[^>]+>/g, ' '))
    .replace(/\s+/g, ' ')
    .trim();
  const bodyStyle = String(vc.VehicleBodyStyle || vc.VehicleBodyType || '');
  const bedLength = extractBedLengthFromVehicle(vc, comments, '');
  const cabStyle = extractCabStyleFromText(`${bodyStyle} ${vc.VehicleName || ''} ${comments}`);
  const doors = extractDoorsFromVehicle(vc, comments);
  const drivetrain = normalizeDrivetrain(
    `${vc.VehicleDriveTrain || ''} ${rawHighlights.join(' ')} ${comments}`
  );

  const rawPhoto =
    vc.VehicleImageModel?.VehicleImageCarouselModel?.PhotoList?.[0] ||
    vc.VehicleImageModel?.VehiclePhotoSrc ||
    '';
  const photoUrl = resolveRelativeUrl(rawPhoto, baseOrigin);
  const detailUrl = resolveRelativeUrl(
    vc.VehicleImageModel?.VehicleDetailUrl ||
      vc.VehicleImageModel?.VehicleImageCarouselModel?.RedirectLocation ||
      baseOrigin,
    baseOrigin
  );

  const branch = String(
    vc.VehicleLocationLabel || vc.VehicleLocation || vc.DealerName || fallbackDealerName
  ).trim();
  const city = String(vc.DealerLocatedAtCity || '').trim();
  const state = String(vc.DealerLocatedAtState || '').trim();
  const cityState = [city, state].filter(Boolean).join(', ');
  const location =
    cityState && !branch.toLowerCase().includes(city.toLowerCase())
      ? `${branch} (${cityState})`
      : branch || fallbackDealerName;

  const isCpo = vc.VehicleCpo === true || String(vc.VehicleCpo).toLowerCase() === 'true';
  const condition = isCpo
    ? 'Certified Pre-Owned'
    : vc.VehicleCondition || (vc.VehicleType === 'new' ? 'New' : 'Pre-Owned');

  return {
    vin,
    stockNumber: String(vc.VehicleStockNumber || '').trim(),
    title:
      String(vc.VehicleName || '').trim() ||
      [vc.VehicleYear, vc.VehicleMake, vc.VehicleModel, vc.VehicleTrim].filter(Boolean).join(' '),
    year: vc.VehicleYear ? Number(vc.VehicleYear) : null,
    make: String(vc.VehicleMake || '').trim(),
    model: String(vc.VehicleModel || '').trim(),
    trim: String(vc.VehicleTrim || vc.VehicleRuleAdjustedTrim || '').trim(),
    bodyStyle,
    doors,
    bedLength,
    cabStyle,
    condition,
    price,
    msrp: prices.msrp || (vc.VehicleMsrp > 0 ? vc.VehicleMsrp : null),
    dealerFee: prices.dealerFee,
    location,
    mileage: Number(vc.VehicleMileage || 0),
    drivetrain,
    transmission: String(vc.VehicleTransmission || vc.VehicleTrans || '').trim(),
    engine: String(vc.VehicleEngine || '').trim(),
    exteriorColor: String(vc.ExteriorColorLabel || '').trim(),
    interiorColor: String(vc.InteriorColorLabel || '').trim(),
    photoUrl,
    listingUrl: detailUrl || baseOrigin,
    highlights: rawHighlights,
    commentsSummary: comments.slice(0, 900),
    fullCommentsSearchText: comments.slice(0, 3500),
  };
}

function parseDealerDotComItem(item, baseOrigin, fallbackDealerName) {
  const vin = String(item?.vin || '').trim().toUpperCase();
  if (!vin) return null;
  const year = item.year ? Number(item.year) : null;
  const make = String(item.make || '').trim();
  const model = String(item.model || '').trim();
  const trim = String(item.trim || '').trim();
  const rawTitle = Array.isArray(item.title) ? item.title.join(' ') : String(item.title || '');
  const title = rawTitle.trim() || [year, make, model, trim].filter(Boolean).join(' ');

  let price = null;
  let msrp = null;
  const pricing = item.pricing || {};
  msrp = Number(pricing.msrp || pricing.retailPrice || 0) || null;
  if (Array.isArray(pricing.dprice)) {
    for (const dp of pricing.dprice) {
      const val = Number(dp?.value || 0);
      if (val > 0 && (dp?.isFinalPrice || price === null || val < price)) {
        price = val;
      }
    }
  }
  price = price || Number(pricing.internetPrice || pricing.salePrice || 0) || msrp;

  const firstImg = Array.isArray(item.images) ? item.images[0] : null;
  const photoUrl = resolveRelativeUrl(
    typeof firstImg === 'object' ? firstImg?.uri : firstImg,
    baseOrigin
  );
  const listingUrl = resolveRelativeUrl(item.link || baseOrigin, baseOrigin);
  const typeLower = String(item.type || item.inventoryType || '').toLowerCase();
  const condition = typeLower.includes('cert')
    ? 'Certified Pre-Owned'
    : typeLower.includes('new')
      ? 'New'
      : 'Pre-Owned';
  const bodyStyle = String(item.bodyStyle || '').trim();
  const extraPkgText = [
    Array.isArray(item.packages) ? item.packages.join(' | ') : item.packages || '',
    Array.isArray(item.highlightedAttributes)
      ? item.highlightedAttributes
          .map((a) => (typeof a === 'object' ? `${a?.name || ''} ${a?.value || ''}` : String(a)))
          .join(' | ')
      : '',
    item.description || '',
    item.callout || '',
  ]
    .filter(Boolean)
    .join(' | ');
  const desc = `${title} ${bodyStyle} ${item.driveLine || ''} ${item.transmission || ''} ${item.engine || ''} ${extraPkgText}`.trim();

  return upgradeLincolnVehicleTrimAndTitle(
    {
      vin,
      stockNumber: String(item.stockNumber || '').trim(),
      title,
      year,
      make,
      model,
      trim,
      bodyStyle,
      doors: extractDoorsFromVehicle({ VehicleBodyStyle: bodyStyle, VehicleName: title }, desc),
      bedLength: extractBedLengthFromVehicle({ VehicleBodyStyle: bodyStyle, VehicleName: title }, desc),
      cabStyle: extractCabStyleFromText(desc),
      condition,
      price,
      msrp,
      location: String(item.accountName || fallbackDealerName).trim(),
      mileage: Number(String(item.odometer || '0').replace(/[^0-9]/g, '')) || 0,
      drivetrain: normalizeDrivetrain(`${item.driveLine || ''} ${title}`),
      transmission: String(item.transmission || '').trim(),
      engine: String(item.engine || '').trim(),
      exteriorColor: String(item.exteriorColor || '').trim(),
      interiorColor: String(item.interiorColor || '').trim(),
      photoUrl,
      listingUrl: listingUrl || baseOrigin,
      highlights: [item.driveLine, item.exteriorColor].filter(Boolean).map(String),
      commentsSummary: desc.slice(0, 900),
      fullCommentsSearchText: desc.slice(0, 3500),
    },
    { fullCommentsClean: desc }
  );
}

function walkJsonForVehicles(node, baseOrigin, dealerName, seenVins, out) {
  if (!node) return;
  if (Array.isArray(node)) {
    for (const item of node) walkJsonForVehicles(item, baseOrigin, dealerName, seenVins, out);
    return;
  }
  if (typeof node !== 'object') return;

  const rawVin = String(
    node.vehicleIdentificationNumber || node.vin || node.VIN || node.VehicleVin || ''
  )
    .trim()
    .toUpperCase();
  if (/^[A-HJ-NPR-Z0-9]{17}$/.test(rawVin) && !seenVins.has(rawVin)) {
    const rawName = String(node.name || node.title || node.VehicleName || '').trim();
    const yearRaw =
      node.vehicleModelDate || node.year || node.modelDate || node.VehicleYear || null;
    const yearMatch = rawName.match(/\b(20[0-3][0-9]|199[0-9])\b/);
    const year = yearRaw ? Number(yearRaw) : yearMatch ? Number(yearMatch[1]) : null;
    const brandObj = node.brand || node.manufacturer;
    const make = String(
      typeof brandObj === 'object'
        ? brandObj?.name || ''
        : brandObj || node.make || node.VehicleMake || ''
    ).trim();
    const model = String(node.model || node.VehicleModel || '').trim();
    const trim = String(
      node.vehicleConfiguration || node.trim || node.VehicleTrim || ''
    ).trim();
    const title = rawName || [year, make, model, trim].filter(Boolean).join(' ');

    if (title) {
      const offers = Array.isArray(node.offers) ? node.offers[0] : node.offers;
      const priceVal = Number(
        offers?.price ||
          offers?.lowPrice ||
          node.price ||
          node.our_price ||
          node.internetPrice ||
          0
      );
      const price = priceVal > 0 ? priceVal : null;
      const odo = node.mileageFromOdometer || node.mileage || node.miles;
      const mileage =
        Number(
          String(typeof odo === 'object' ? odo?.value || 0 : odo || 0).replace(/[^0-9]/g, '')
        ) || 0;
      const img = Array.isArray(node.image) ? node.image[0] : node.image || node.photoUrl;
      const photoUrl = resolveRelativeUrl(
        typeof img === 'object' ? img?.url || img?.contentUrl : img,
        baseOrigin
      );
      const listingUrl = resolveRelativeUrl(
        node.url || node.link || offers?.url || baseOrigin,
        baseOrigin
      );
      const itemCond = String(node.itemCondition || node.condition || '').toLowerCase();
      const condition =
        itemCond.includes('used') || itemCond.includes('pre-owned') || mileage > 1000
          ? 'Pre-Owned'
          : 'New';
      const loc = String(
        node.seller?.name || node.dealer_name || node.location || dealerName
      ).trim();
      const extColor = String(node.color || node.exteriorColor || '').trim();
      const desc = `${title} ${node.description || ''} ${node.bodyType || ''}`;

      seenVins.add(rawVin);
      out.push({
        vin: rawVin,
        stockNumber: String(node.sku || node.stockNumber || '').trim(),
        title,
        year,
        make,
        model,
        trim,
        bodyStyle: String(node.bodyType || ''),
        doors: extractDoorsFromVehicle({ VehicleName: title }, desc),
        bedLength: extractBedLengthFromVehicle({ VehicleName: title }, desc),
        cabStyle: extractCabStyleFromText(desc),
        condition,
        price,
        location: loc || dealerName,
        mileage,
        drivetrain: normalizeDrivetrain(
          `${node.driveWheelConfiguration || node.drivetrain || ''} ${title}`
        ),
        transmission: String(
          node.vehicleTransmission || node.transmission || node.VehicleTransmission || ''
        ).trim(),
        engine: String(
          typeof node.vehicleEngine === 'object'
            ? node.vehicleEngine?.name || ''
            : node.engine || ''
        ),
        exteriorColor: extColor,
        interiorColor: String(node.vehicleInteriorColor || node.interiorColor || ''),
        photoUrl,
        listingUrl: listingUrl || baseOrigin,
        highlights: extColor ? [extColor] : [],
        commentsSummary: desc.slice(0, 600),
        fullCommentsSearchText: desc,
      });
    }
  }

  for (const val of Object.values(node)) {
    if (val && typeof val === 'object') {
      walkJsonForVehicles(val, baseOrigin, dealerName, seenVins, out);
    }
  }
}

function extractStructuredVehiclesFromHtml(html, baseOrigin, dealerName) {
  const results = [];
  const seenVins = new Set();

  const ldRegex = /<script[^>]+type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = ldRegex.exec(html)) !== null) {
    try {
      walkJsonForVehicles(JSON.parse(m[1].trim()), baseOrigin, dealerName, seenVins, results);
    } catch {}
  }

  const nextMatch = html.match(/<script[^>]+id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)<\/script>/i);
  if (nextMatch?.[1]) {
    try {
      walkJsonForVehicles(
        JSON.parse(nextMatch[1].trim()),
        baseOrigin,
        dealerName,
        seenVins,
        results
      );
    } catch {}
  }

  return results;
}

async function searchViaGeminiGrounding({
  cleanDomain,
  baseOrigin,
  fallbackDealerName,
  targets,
  apiKey,
  model,
}) {
  const targetLines = targets.map((t) => `- ${formatVehicleTargetLabel(t)}`).join('\n');
  const prompt = `Search live in-stock vehicle inventory strictly on the dealership website ${cleanDomain} (${baseOrigin}) for vehicles matching any of these guest search criteria:
${targetLines}

Return ONLY valid JSON (no markdown fences) with this exact structure:
{
  "dealershipName": "Official Dealership Name",
  "vehicles": [
    {
      "vin": "17-character VIN",
      "stockNumber": "Stock # if listed",
      "title": "Year Make Model Trim",
      "year": 2025,
      "make": "Make",
      "model": "Model",
      "trim": "Trim",
      "condition": "New or Pre-Owned",
      "price": 45995,
      "mileage": 12,
      "drivetrain": "4WD / AWD / FWD / RWD",
      "transmission": "Automatic or Manual",
      "exteriorColor": "Exterior Color",
      "doors": "2-Door or 4-Door if known",
      "bedLength": "5.5 / 6.5 / 8.0 if pickup",
      "location": "Dealership Name & City, State",
      "listingUrl": "Direct VDP URL on ${cleanDomain}",
      "photoUrl": "Direct vehicle photo URL if available",
      "highlights": ["Feature 1", "Feature 2"]
    }
  ]
}
Only include real vehicles currently listed on ${cleanDomain}.`;

  try {
    const res = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(apiKey)}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          tools: [{ google_search: {} }],
          contents: [{ role: 'user', parts: [{ text: prompt }] }],
          generationConfig: { temperature: 0.1 },
        }),
        signal: AbortSignal.timeout(25000),
      }
    );
    if (!res.ok) return { dealershipName: fallbackDealerName, vehicles: [] };
    const data = await res.json();
    const parts = data?.candidates?.[0]?.content?.parts || [];
    const text = parts.map((p) => p?.text || '').join('').trim();
    const s = text.indexOf('{');
    const e = text.lastIndexOf('}');
    if (s === -1 || e <= s) return { dealershipName: fallbackDealerName, vehicles: [] };
    const parsed = JSON.parse(text.slice(s, e + 1));
    const dName = String(parsed?.dealershipName || fallbackDealerName).trim();
    const vehicles = (Array.isArray(parsed?.vehicles) ? parsed.vehicles : [])
      .filter((v) => v && (v.vin || v.title))
      .map((v) => ({
        vin: String(v.vin || `EXT-${crypto.randomUUID().slice(0, 8)}`).trim().toUpperCase(),
        stockNumber: String(v.stockNumber || '').trim(),
        title: String(v.title || '').trim(),
        year: v.year ? Number(v.year) : null,
        make: String(v.make || '').trim(),
        model: String(v.model || '').trim(),
        trim: String(v.trim || '').trim(),
        condition: String(v.condition || 'New').trim(),
        price: v.price ? Number(v.price) : null,
        mileage: Number(v.mileage || 0),
        drivetrain: normalizeDrivetrain(String(v.drivetrain || v.title || '')),
        exteriorColor: String(v.exteriorColor || '').trim(),
        doors: String(v.doors || '').trim(),
        bedLength: String(v.bedLength || '').trim(),
        location: String(v.location || dName).trim(),
        listingUrl: resolveRelativeUrl(v.listingUrl || baseOrigin, baseOrigin),
        photoUrl: resolveRelativeUrl(v.photoUrl || '', baseOrigin),
        highlights: Array.isArray(v.highlights) ? v.highlights.map(String) : [],
        commentsSummary: String(v.title || ''),
        fullCommentsSearchText: `${v.title || ''} ${(v.highlights || []).join(' ')}`,
      }));
    return { dealershipName: dName, vehicles };
  } catch {
    return { dealershipName: fallbackDealerName, vehicles: [] };
  }
}

export async function fetchThirdPartyDealershipInventory({
  rawWebsiteUrl,
  targets = [],
}) {
  const norm = normalizeDealershipWebsiteUrl(rawWebsiteUrl);
  const effectiveTargets = targets.length > 0 ? targets : [{ condition: 'Any' }];
  const primaryMake = effectiveTargets.map((t) => String(t.make || '').trim()).find(Boolean) || '';
  const primaryModel = effectiveTargets.map((t) => String(t.model || '').trim()).find(Boolean) || '';
  const wantsNew = effectiveTargets.some(
    (t) => !t.condition || t.condition === 'Any' || t.condition.toLowerCase() === 'new'
  );
  const wantsUsed = effectiveTargets.some(
    (t) => !t.condition || t.condition === 'Any' || t.condition.toLowerCase() !== 'new'
  );

  const byVin = new Map();
  let detectedDealerName = '';

  const mergeVehicles = (items) => {
    for (const item of items) {
      if (!item) continue;
      const key = String(item.vin || item.listingUrl || item.title || '').trim().toUpperCase();
      if (!key) continue;
      const prev = byVin.get(key);
      if (!prev || (prev.price == null && item.price != null)) {
        byVin.set(key, item);
      }
      if (!detectedDealerName && item.location && item.location !== norm.fallbackDealerName) {
        detectedDealerName = item.location;
      }
    }
  };

  const hasCustomPath = norm.entryPathname && norm.entryPathname !== '/';
  const probeUrls = [
    ...(hasCustomPath ? [norm.entryUrl] : []),
    ...(wantsNew ? [`${norm.baseOrigin}/searchnew.aspx`] : []),
    ...(wantsUsed ? [`${norm.baseOrigin}/searchused.aspx`] : []),
    ...(!hasCustomPath ? [norm.baseOrigin] : []),
  ].slice(0, 3);

  const htmls = await Promise.all(probeUrls.map((u) => fetchTextSafe(u)));
  const dealerOnConfigs = [];
  for (const html of htmls) {
    if (!html) continue;
    if (!detectedDealerName) {
      detectedDealerName = extractDealerNameFromHtml(html);
    }
    const dlronMatch = html.match(/id=["']dlron-srp-model["'][^>]*>([\s\S]*?)<\/script>/i);
    if (dlronMatch?.[1]) {
      try {
        const cfg = JSON.parse(dlronMatch[1].trim());
        if (cfg?.DealerId && cfg?.PageId) {
          if (
            !dealerOnConfigs.some(
              (c) => c.dealerId === cfg.DealerId && c.pageId === cfg.PageId
            )
          ) {
            dealerOnConfigs.push({ dealerId: cfg.DealerId, pageId: cfg.PageId });
          }
          if (!detectedDealerName && cfg.DealerName) {
            detectedDealerName = String(cfg.DealerName).trim();
          }
        }
      } catch {}
    }
    mergeVehicles(
      extractStructuredVehiclesFromHtml(
        html,
        norm.baseOrigin,
        detectedDealerName || norm.fallbackDealerName
      )
    );
  }

  // DealerOn Cosmos SRP API
  for (const cfg of dealerOnConfigs) {
    for (let pn = 1; pn <= 3; pn++) {
      const qs = new URLSearchParams({
        host: norm.host,
        displayCardsShown: '100',
        pn: String(pn),
        ...(primaryMake ? { Make: primaryMake } : {}),
      });
      const cosmosText = await fetchTextSafe(
        `${norm.baseOrigin}/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/${cfg.dealerId}/${cfg.pageId}?${qs}`
      );
      if (!cosmosText) break;
      try {
        const data = JSON.parse(cosmosText);
        const cards = data?.DisplayCards || [];
        if (!Array.isArray(cards) || cards.length === 0) break;
        for (const c of cards) {
          if (c?.VehicleCard) {
            const parsed = parseDealerOnCard(
              c.VehicleCard,
              norm.baseOrigin,
              detectedDealerName || norm.fallbackDealerName
            );
            if (parsed) mergeVehicles([parsed]);
          }
        }
        const total = Number(data?.Paging?.PaginationDataModel?.TotalCount || 0);
        if (pn * 100 >= total) break;
      } catch {
        break;
      }
    }
  }

  // Dealer.com Inventory API
  if (byVin.size === 0) {
    const cat = wantsNew && !wantsUsed ? 'AUTO_NEW' : !wantsNew && wantsUsed ? 'AUTO_USED' : 'AUTO_ALL';
    const qs = new URLSearchParams({
      pageSize: '100',
      ...(primaryMake ? { make: primaryMake } : {}),
      ...(primaryModel ? { model: primaryModel } : {}),
    });
    const ddcText = await fetchTextSafe(
      `${norm.baseOrigin}/apis/widget/INVENTORY_LISTING_DEFAULT_${cat}:inventory-data-bus1/getInventory?${qs}`
    );
    if (ddcText && ddcText.trim().startsWith('{')) {
      try {
        const data = JSON.parse(ddcText);
        if (Array.isArray(data?.inventory)) {
          mergeVehicles(
            data.inventory.map((it) =>
              parseDealerDotComItem(
                it,
                norm.baseOrigin,
                detectedDealerName || norm.fallbackDealerName
              )
            )
          );
        }
      } catch {}
    }
  }

  // Gemini Live Web Search Grounding fallback
  const geminiKey = getSetting('gemini_api_key');
  if (byVin.size === 0 && geminiKey) {
    const geminiModel = getSetting('gemini_model') || 'gemini-2.5-flash';
    const grounded = await searchViaGeminiGrounding({
      cleanDomain: norm.cleanDomain,
      baseOrigin: norm.baseOrigin,
      fallbackDealerName: detectedDealerName || norm.fallbackDealerName,
      targets: effectiveTargets,
      apiKey: geminiKey,
      model: geminiModel,
    });
    if (!detectedDealerName && grounded.dealershipName) {
      detectedDealerName = grounded.dealershipName;
    }
    mergeVehicles(grounded.vehicles);
  }

  const dealershipName = detectedDealerName || norm.fallbackDealerName;
  let candidates = Array.from(byVin.values()).map((v) => upgradeLincolnVehicleTrimAndTitle(v));
  if (
    effectiveTargets.some((t) =>
      isLincolnContext({ make: t.make, model: t.model, title: t.notes, trim: t.trim })
    )
  ) {
    const lincolnsToEnrich = candidates.filter((c) => isLincolnContext(c)).slice(0, 20);
    await enrichLincolnVehiclesFromVdp(lincolnsToEnrich, { concurrency: 6 });
    const enrichedByVin = new Map(lincolnsToEnrich.map((c) => [c.vin, c]));
    candidates = candidates.map((c) => enrichedByVin.get(c.vin) || c);
  }

  return {
    norm,
    websiteUrl: norm.entryUrl,
    dealershipName,
    vehicles: candidates,
  };
}

export async function searchThirdPartyDealershipForGuest({
  guest,
  rawWebsiteUrl,
  existingSelectedVins = new Set(),
}) {
  const targets = guest.vehicleTargets || [];
  const fetched = await fetchThirdPartyDealershipInventory({
    rawWebsiteUrl,
    targets,
  });
  const { norm, dealershipName, vehicles: candidates } = fetched;
  const bestByVin = new Map();

  for (const target of targets) {
    const targetLabel = formatVehicleTargetLabel(target);
    const virtualGuestSpec = {
      id: guest.id,
      name: guest.name,
      condition: target.condition || 'Any',
      vehicleType: target.vehicleType || 'Any',
      minYear: target.minYear,
      maxYear: target.maxYear,
      make: target.make || '',
      model: target.model || '',
      trim: target.trim || '',
      bedLength: target.bedLength || '',
      cabStyle: target.cabStyle || '',
      doors: target.doors || '',
      engineSpec: target.engineSpec || '',
      minPrice: target.minPrice,
      maxPrice: target.maxPrice,
      maxMileage: target.maxMileage,
      drivetrain: target.drivetrain || 'Any',
      transmission: target.transmission || 'Any',
      exteriorColor: target.exteriorColor || '',
      features: Array.isArray(target.features) ? target.features : [],
      notes: target.notes || '',
    };

    const evaluation = await evaluateInventoryWithGeminiAgent(virtualGuestSpec, candidates);
    for (const m of evaluation.matches) {
      const vin = String(m?.vehicle?.vin || '').trim();
      if (!vin) continue;
      const prev = bestByVin.get(vin);
      if (!prev || (m.matchScore || 0) >= (prev.matchScore || 0)) {
        bestByVin.set(vin, {
          ...m,
          targetId: target.id,
          targetLabel,
        });
      }
    }
  }

  const nowIso = new Date().toISOString();
  const matches = Array.from(bestByVin.values())
    .map((m, idx) => {
      const v = m.vehicle;
      const vin = String(v.vin || '').trim();
      const alreadySelected = existingSelectedVins.has(vin.toUpperCase());
      return {
        id: `tp-${guest.id}-${vin || idx}`,
        guestId: guest.id,
        vin,
        stockNumber: v.stockNumber || '',
        title: v.title || '',
        year: v.year ?? null,
        make: v.make || '',
        model: v.model || '',
        trim: v.trim || '',
        condition: v.condition || '',
        price: v.price ?? null,
        msrp: v.msrp ?? null,
        dealerFee: v.dealerFee ?? null,
        location: v.location || dealershipName,
        mileage: v.mileage ?? 0,
        drivetrain: v.drivetrain || '',
        engine: v.engine || '',
        doors: String(v.doors || ''),
        bedLength: String(v.bedLength || ''),
        bodyStyle: String(v.bodyStyle || ''),
        commentsSummary: String(v.commentsSummary || ''),
        exteriorColor: v.exteriorColor || '',
        interiorColor: v.interiorColor || '',
        photoUrl: v.photoUrl || '',
        listingUrl: v.listingUrl || norm.entryUrl,
        matchedFeatures: m.matchedFeatures || [],
        allHighlights: v.highlights || [],
        agentSummary: m.agentSummary || `Matched on ${dealershipName}`,
        matchScore: m.matchScore || 85,
        foundAt: nowIso,
        searchSlot: `Third-Party Search • ${dealershipName}`,
        lastSeenAt: nowIso,
        targetId: m.targetId || '',
        targetLabel: m.targetLabel || '',
        isSelectedCandidate: alreadySelected,
        selectedAt: alreadySelected ? nowIso : null,
        selectedUpdatedAt: alreadySelected ? nowIso : null,
        isThirdPartyCandidate: true,
        sourceWebsite: norm.entryUrl,
      };
    })
    .sort((a, b) => (b.matchScore || 0) - (a.matchScore || 0));

  const summary =
    matches.length > 0
      ? `Found ${matches.length} matching vehicle${matches.length === 1 ? '' : 's'} out of ${candidates.length} scanned at ${dealershipName}. Select a candidate to save it.`
      : `Scanned ${candidates.length} vehicle${candidates.length === 1 ? '' : 's'} at ${dealershipName} — 0 matched ${guest.name}'s search criteria.`;

  return {
    websiteUrl: norm.entryUrl,
    dealershipName,
    totalInventoryScanned: candidates.length,
    matches,
    summary,
  };
}

export async function lookupThirdPartyVehicleByVinOrStock({
  rawQuery,
  rawWebsiteUrl,
}) {
  const {
    normalizeInventoryLookupQuery,
    matchTypeForVehicleLookup,
    formatLookupVehicleMatch,
  } = await import('./preston_scraper.mjs');

  const norm = normalizeDealershipWebsiteUrl(rawWebsiteUrl);
  const q = normalizeInventoryLookupQuery(rawQuery);
  const nowIso = new Date().toISOString();

  let resolvedType = q.queryType === 'vin' ? 'vin' : 'stock';
  const collected = new Map();
  let detectedDealerName = '';
  let scannedCount = 0;

  const mergeCandidate = (rawItem) => {
    if (!rawItem) return;
    const item = upgradeLincolnVehicleTrimAndTitle(rawItem);
    const vin = String(item.vin || '').trim().toUpperCase();
    const stock = String(item.stockNumber || '').trim().toUpperCase();
    const key = vin || (stock ? `STK:${stock}` : String(item.listingUrl || ''));
    if (!key) return;
    scannedCount += 1;
    const prev = collected.get(key);
    if (
      !prev ||
      (prev.price == null && item.price != null) ||
      (!prev.stockNumber && stock)
    ) {
      collected.set(key, item);
    }
    if (!detectedDealerName && item.location && item.location !== norm.fallbackDealerName) {
      detectedDealerName = item.location;
    }
  };

  const filterStrict = () => {
    const out = [];
    const seen = new Set();
    for (const item of collected.values()) {
      const mType = matchTypeForVehicleLookup({
        vin: item.vin,
        stockNumber: item.stockNumber,
        cleanAlnum: q.cleanAlnum,
      });
      if (!mType) continue;
      resolvedType = mType;
      const k = String(item.vin || item.stockNumber || item.title || '').toUpperCase();
      if (!seen.has(k)) {
        seen.add(k);
        out.push(item);
      }
    }
    return out;
  };

  const hasCustomPath = norm.entryPathname && norm.entryPathname !== '/';
  const probeUrls = [
    ...(hasCustomPath ? [norm.entryUrl] : []),
    `${norm.baseOrigin}/searchnew.aspx`,
    `${norm.baseOrigin}/searchused.aspx`,
    ...(!hasCustomPath ? [norm.baseOrigin] : []),
  ].slice(0, 3);

  const htmls = await Promise.all(probeUrls.map((u) => fetchTextSafe(u)));
  const dealerOnConfigs = [];
  for (const html of htmls) {
    if (!html) continue;
    if (!detectedDealerName) {
      detectedDealerName = extractDealerNameFromHtml(html);
    }
    const dlronMatch = html.match(/id=["']dlron-srp-model["'][^>]*>([\s\S]*?)<\/script>/i);
    if (dlronMatch?.[1]) {
      try {
        const cfg = JSON.parse(dlronMatch[1].trim());
        if (cfg?.DealerId && cfg?.PageId) {
          if (
            !dealerOnConfigs.some(
              (c) => c.dealerId === cfg.DealerId && c.pageId === cfg.PageId
            )
          ) {
            dealerOnConfigs.push({ dealerId: cfg.DealerId, pageId: cfg.PageId });
          }
          if (!detectedDealerName && cfg.DealerName) {
            detectedDealerName = String(cfg.DealerName).trim();
          }
        }
      } catch {}
    }
    for (const v of extractStructuredVehiclesFromHtml(
      html,
      norm.baseOrigin,
      detectedDealerName || norm.fallbackDealerName
    )) {
      mergeCandidate(v);
    }
  }

  if (dealerOnConfigs.length > 0) {
    const paramSets = [
      ...(q.queryType === 'vin' ? [{ Vin: q.cleanAlnum }] : []),
      { Stock: q.cleanQuery },
      { q: q.cleanQuery },
    ];
    const reqs = [];
    for (const cfg of dealerOnConfigs) {
      for (const extra of paramSets) {
        const qs = new URLSearchParams({
          host: norm.host,
          displayCardsShown: '48',
          pn: '1',
          ...extra,
        });
        reqs.push(
          fetchTextSafe(
            `${norm.baseOrigin}/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/${cfg.dealerId}/${cfg.pageId}?${qs}`
          )
        );
      }
    }
    const responses = await Promise.all(reqs);
    for (const body of responses) {
      if (!body) continue;
      try {
        const data = JSON.parse(body);
        const cards = data?.DisplayCards || [];
        for (const c of cards) {
          if (c?.VehicleCard) {
            const parsed = parseDealerOnCard(
              c.VehicleCard,
              norm.baseOrigin,
              detectedDealerName || norm.fallbackDealerName
            );
            if (parsed) mergeCandidate(parsed);
          }
        }
      } catch {}
    }
  }

  let matchedRaw = filterStrict();

  // Dealer.com widget search
  if (matchedRaw.length === 0 && dealerOnConfigs.length === 0) {
    const qs = new URLSearchParams({
      search: q.cleanQuery,
      pageSize: '100',
    });
    const ddcText = await fetchTextSafe(
      `${norm.baseOrigin}/apis/widget/INVENTORY_LISTING_DEFAULT_AUTO_ALL:inventory-data-bus1/getInventory?${qs}`
    );
    if (ddcText && ddcText.trim().startsWith('{')) {
      try {
        const data = JSON.parse(ddcText);
        if (Array.isArray(data?.inventory)) {
          for (const it of data.inventory) {
            mergeCandidate(
              parseDealerDotComItem(
                it,
                norm.baseOrigin,
                detectedDealerName || norm.fallbackDealerName
              )
            );
          }
        }
      } catch {}
    }
    matchedRaw = filterStrict();
  }

  // HTML search URLs
  if (matchedRaw.length === 0 && dealerOnConfigs.length === 0) {
    const enc = encodeURIComponent(q.cleanQuery);
    const searchHtmls = await Promise.all([
      fetchTextSafe(`${norm.baseOrigin}/new-inventory/index.htm?search=${enc}`),
      fetchTextSafe(`${norm.baseOrigin}/used-inventory/index.htm?search=${enc}`),
      fetchTextSafe(`${norm.baseOrigin}/?s=${enc}`),
    ]);
    for (const html of searchHtmls) {
      if (!html) continue;
      if (!detectedDealerName) {
        detectedDealerName = extractDealerNameFromHtml(html);
      }
      for (const v of extractStructuredVehiclesFromHtml(
        html,
        norm.baseOrigin,
        detectedDealerName || norm.fallbackDealerName
      )) {
        mergeCandidate(v);
      }
    }
    matchedRaw = filterStrict();
  }

  // Fallback to broad dealer inventory scan
  if (matchedRaw.length === 0) {
    const broad = await fetchThirdPartyDealershipInventory({
      rawWebsiteUrl,
      targets: [{ condition: 'Any', notes: q.cleanQuery }],
    });
    if (!detectedDealerName && broad.dealershipName) {
      detectedDealerName = broad.dealershipName;
    }
    for (const v of broad.vehicles || []) {
      mergeCandidate(v);
    }
    matchedRaw = filterStrict();
  }

  const lincolns = matchedRaw.filter((c) => isLincolnContext(c));
  if (lincolns.length > 0) {
    await enrichLincolnVehiclesFromVdp(lincolns, { concurrency: 4 });
  }

  const dealershipName = detectedDealerName || norm.fallbackDealerName;
  const vehicles = matchedRaw.map((v, idx) =>
    formatLookupVehicleMatch(v, {
      dealershipName,
      websiteUrl: norm.entryUrl,
      isExternalDealer: true,
      nowIso,
      seq: idx + 1,
    })
  );

  const labelType = resolvedType === 'vin' ? 'VIN' : 'Stock Number';
  const summary =
    vehicles.length > 0
      ? `Found ${vehicles.length} matching vehicle${vehicles.length === 1 ? '' : 's'} for ${labelType} ${q.cleanQuery} at ${dealershipName}.`
      : `No in-stock vehicle matching ${q.cleanQuery} was found at ${dealershipName}.`;

  return {
    query: q.cleanQuery,
    queryType: resolvedType,
    isExternalDealer: true,
    dealershipName,
    websiteUrl: norm.entryUrl,
    searchedAt: nowIso,
    totalInventoryScanned: Math.max(collected.size, scannedCount),
    vehicles,
    summary,
  };
}

