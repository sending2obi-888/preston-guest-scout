import {
  bedLengthToCosmosFacetValues,
  classifyTransmissionString,
  expandPrestonModelVariants,
  extractBedLengthFromVehicle,
  extractCabStyleFromText,
  extractDoorsFromVehicle,
  extractLincolnVdpPackageLabelsFromHtml,
  formatBedLengthLabel,
  isLincolnContext,
  parseLincolnTrimDescriptor,
  parseNaturalLanguageCriteria,
  upgradeLincolnVehicleTrimAndTitle,
} from './natural_language_parser.mjs';

const PRESTON_HOST = 'www.prestonmotor.com';
const BASE_URL = `https://${PRESTON_HOST}`;

let cachedConfig = {
  dealerId: 19398,
  newPageId: 1446609,
  usedPageId: 1446611,
  fetchedAt: 0,
};

/**
 * Normalizes structured guest fields AND extracts structured vehicle criteria
 * (Make, Model like "F150" -> "F-150", Trim like "XLT", Bed Length like "6.5ft bed",
 * Cab Style, Engine, Year Range, Max Price, Max Mileage, Condition, Drivetrain,
 * Color, and Dealership Location hints) from natural-language input.
 */
export function normalizeGuestSpecs(guest) {
  return parseNaturalLanguageCriteria(guest);
}

async function refreshDealerOnConfig(force = false) {
  const now = Date.now();
  if (!force && now - cachedConfig.fetchedAt < 6 * 3600 * 1000 && cachedConfig.fetchedAt > 0) {
    return cachedConfig;
  }
  try {
    const [newHtml, usedHtml] = await Promise.all([
      fetch(`${BASE_URL}/searchnew.aspx`, {
        headers: { 'User-Agent': 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36' },
        signal: AbortSignal.timeout(10000),
      }).then((r) => r.text()),
      fetch(`${BASE_URL}/searchused.aspx`, {
        headers: { 'User-Agent': 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36' },
        signal: AbortSignal.timeout(10000),
      }).then((r) => r.text()),
    ]);

    const extractModel = (html) => {
      const m = html.match(/id=["']dlron-srp-model["'][^>]*>([\s\S]*?)<\/script>/i);
      if (!m) return null;
      return JSON.parse(m[1].trim());
    };

    const newModel = extractModel(newHtml);
    const usedModel = extractModel(usedHtml);

    cachedConfig = {
      dealerId: newModel?.DealerId || usedModel?.DealerId || 19398,
      newPageId: newModel?.PageId || 1446609,
      usedPageId: usedModel?.PageId || 1446611,
      fetchedAt: now,
    };
  } catch {
    // Retain safe known Preston Motor IDs on transient timeout
    cachedConfig.fetchedAt = now;
  }
  return cachedConfig;
}

function parsePriceLibrary(b64String) {
  const prices = {
    finalPrice: null,
    internetPrice: null,
    sellingPrice: null,
    msrp: null,
    dealerFee: null,
  };
  if (!b64String) return prices;

  try {
    const decoded = Buffer.from(b64String, 'base64').toString('utf8');
    const entries = decoded.split(';');
    const kv = {};
    for (const entry of entries) {
      const idx = entry.indexOf(':');
      if (idx === -1) continue;
      const k = entry.slice(0, idx).trim();
      const v = parseFloat(entry.slice(idx + 1).trim());
      if (!Number.isNaN(v) && v > 0) {
        kv[k] = v;
      }
    }

    prices.msrp = kv['MSRP'] || kv['calc_MSRP'] || null;
    prices.internetPrice =
      kv['Internet Price'] || kv['calc_INTERNET PRICE'] || kv['Selling Price'] || null;
    prices.sellingPrice = kv['Selling Price'] || null;
    prices.finalPrice =
      kv['calc_FINAL PRICE'] ||
      kv['Internet Price'] ||
      kv['Selling Price'] ||
      kv['calc_INTERNET PRICE'] ||
      kv['MSRP'] ||
      null;
    prices.dealerFee =
      kv['Dealer Processing Fee'] || kv['calc_Dealer Doc Fee'] || null;
  } catch {
    // Ignore malformed base64
  }
  return prices;
}

function stripHtml(html) {
  if (!html) return '';
  return html
    .replace(/<br\s*\/?>/gi, ' | ')
    .replace(/<\/h4>/gi, ': ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/\s+/g, ' ')
    .trim();
}

function normalizeDrivetrain(vc, highlights, commentsText) {
  const explicitDt = (vc.VehicleDriveTrain || '').toUpperCase();
  const raw = `${explicitDt} ${highlights.join(' ')} ${commentsText}`.toUpperCase();
  if (explicitDt.includes('4WD') || explicitDt.includes('4X4') || raw.includes('4X4') || raw.includes('FOUR WHEEL DRIVE')) {
    return '4WD';
  }
  if (explicitDt.includes('AWD') || raw.includes('ALL WHEEL DRIVE') || raw.includes('ALL-WHEEL')) {
    return 'AWD';
  }
  if (raw.includes('4WD/AWD')) {
    return 'AWD / 4WD';
  }
  if (raw.includes('4WD')) {
    return '4WD';
  }
  if (raw.includes('RWD') || raw.includes('REAR WHEEL DRIVE')) {
    return 'RWD';
  }
  if (raw.includes('FWD') || raw.includes('FRONT WHEEL DRIVE')) {
    return 'FWD';
  }
  return vc.VehicleDriveTrain || '';
}

function formatDealershipLocation(vc) {
  const city = (vc.DealerLocatedAtCity || '').trim();
  const state = (vc.DealerLocatedAtState || '').trim();
  const cityState = [city, state].filter(Boolean).join(', ');
  const dealerBranch = (
    vc.VehicleLocationLabel ||
    vc.VehicleLocation ||
    vc.DealerName ||
    'Preston Automotive Group'
  ).trim();

  if (!cityState) return dealerBranch;
  if (city && dealerBranch.toLowerCase().includes(city.toLowerCase())) {
    if (state && !dealerBranch.toLowerCase().includes(`, ${state.toLowerCase()}`)) {
      return `${dealerBranch}, ${state}`;
    }
    return dealerBranch;
  }
  return `${dealerBranch} (${cityState})`;
}

function parseVehicleCard(vc, { facetBedLength = '' } = {}) {
  if (!vc || !vc.VehicleVin) return null;

  const prices = parsePriceLibrary(vc.VehiclePriceLibrary);
  const price =
    prices.finalPrice ||
    (vc.VehicleInternetPrice > 0 ? vc.VehicleInternetPrice : null) ||
    (vc.VehicleMsrp > 0 ? vc.VehicleMsrp : null);

  const rawHighlights = Array.isArray(vc.VehicleHighlightsModel?.Highlights)
    ? vc.VehicleHighlightsModel.Highlights.filter(Boolean)
    : [];

  const commentsClean = stripHtml(vc.VehicleComments || '');
  const drivetrain = normalizeDrivetrain(vc, rawHighlights, commentsClean);
  const location = formatDealershipLocation(vc);
  const bodyStyle = vc.VehicleBodyStyle || vc.VehicleBodyType || '';
  const bodyType = vc.VehicleBodyType || '';
  const bedLength = extractBedLengthFromVehicle(vc, commentsClean, facetBedLength);
  const cabStyle = extractCabStyleFromText(
    `${bodyStyle} ${vc.VehicleName || ''} ${commentsClean}`
  );
  const doors = extractDoorsFromVehicle(vc, commentsClean);
  const transmission = String(vc.VehicleTransmission || vc.VehicleTrans || '').trim();

  const highlights = [...rawHighlights];
  if (
    classifyTransmissionString(transmission) === 'Manual' &&
    !highlights.some((h) => String(h).toLowerCase().includes('manual'))
  ) {
    highlights.unshift('Manual Transmission');
  }
  if (bedLength) {
    const bedLabel = formatBedLengthLabel(bedLength);
    if (bedLabel && !highlights.some((h) => h.toLowerCase().includes(bedLabel.toLowerCase()))) {
      highlights.unshift(bedLabel);
    }
  }

  const rawPhoto =
    vc.VehicleImageModel?.VehicleImageCarouselModel?.PhotoList?.[0] ||
    vc.VehicleImageModel?.VehiclePhotoSrc ||
    '';
  const photoUrl = rawPhoto
    ? rawPhoto.startsWith('http')
      ? rawPhoto
      : `${BASE_URL}${rawPhoto}`
    : '';

  const detailUrl =
    vc.VehicleImageModel?.VehicleDetailUrl ||
    vc.VehicleImageModel?.VehicleImageCarouselModel?.RedirectLocation ||
    BASE_URL;

  const conditionRaw = vc.VehicleCondition || (vc.VehicleType === 'new' ? 'New' : 'Pre-Owned');
  const condition = vc.VehicleCpo ? 'Certified Pre-Owned' : conditionRaw;

  const baseVehicle = {
    vin: vc.VehicleVin,
    stockNumber: vc.VehicleStockNumber || '',
    modelCode: (vc.VehicleModelCode || '').trim(),
    title: vc.VehicleName || `${vc.VehicleYear} ${vc.VehicleMake} ${vc.VehicleModel}`.trim(),
    year: Number(vc.VehicleYear) || null,
    make: (vc.VehicleMake || '').trim(),
    model: (vc.VehicleModel || '').trim(),
    trim: (vc.VehicleTrim || vc.VehicleRuleAdjustedTrim || '').trim(),
    condition,
    bodyStyle,
    bodyType,
    bedLength,
    cabStyle,
    doors,
    vehicleLength: Number(vc.Length) || null,
    price,
    msrp: prices.msrp || (vc.VehicleMsrp > 0 ? vc.VehicleMsrp : null),
    dealerFee: prices.dealerFee,
    location,
    dealerCity: (vc.DealerLocatedAtCity || '').trim(),
    dealerState: (vc.DealerLocatedAtState || '').trim(),
    mileage: typeof vc.VehicleMileage === 'number' ? vc.VehicleMileage : 0,
    drivetrain,
    engine: vc.VehicleEngine || '',
    fuelType: vc.VehicleFuelType || '',
    transmission: vc.VehicleTransmission || '',
    exteriorColor: vc.ExteriorColorLabel || vc.VehicleGenericColor || '',
    interiorColor: vc.InteriorColorLabel || '',
    photoUrl,
    listingUrl: detailUrl.startsWith('http') ? detailUrl : `${BASE_URL}${detailUrl}`,
    highlights,
    commentsSummary: commentsClean.slice(0, 900),
    fullCommentsSearchText: commentsClean.slice(0, 3500),
  };

  const cachedVdp = lincolnVdpCache.get(String(vc.VehicleVin || '').trim().toUpperCase());
  return upgradeLincolnVehicleTrimAndTitle(baseVehicle, {
    vdpLabels: cachedVdp?.labels || [],
    fullCommentsClean: commentsClean,
  });
}

const lincolnVdpCache = new Map();
const LINCOLN_VDP_TTL_MS = 12 * 3600 * 1000;

export async function enrichLincolnVehiclesFromVdp(vehicles, { concurrency = 6 } = {}) {
  if (!Array.isArray(vehicles) || vehicles.length === 0) return vehicles;
  const now = Date.now();

  const needsFetch = [];
  for (let i = 0; i < vehicles.length; i++) {
    const v = vehicles[i];
    if (!v || !isLincolnContext(v)) continue;
    const vin = String(v.vin || '').trim().toUpperCase();
    const desc = parseLincolnTrimDescriptor(v.trim, { isLincoln: true });
    if (desc && (desc.level != null || desc.family === 'Black Label')) {
      continue;
    }
    const cached = vin ? lincolnVdpCache.get(vin) : null;
    if (cached && now - cached.fetchedAt < LINCOLN_VDP_TTL_MS) {
      if (cached.labels.length > 0) {
        vehicles[i] = upgradeLincolnVehicleTrimAndTitle(v, { vdpLabels: cached.labels });
      }
      continue;
    }
    if (v.listingUrl && /^https?:\/\//i.test(v.listingUrl)) {
      needsFetch.push({ index: i, vin, url: v.listingUrl });
    }
  }

  for (let start = 0; start < needsFetch.length; start += concurrency) {
    const batch = needsFetch.slice(start, start + concurrency);
    await Promise.all(
      batch.map(async (item) => {
        try {
          const res = await fetch(item.url, {
            headers: {
              'User-Agent': 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
              Accept: 'text/html,application/xhtml+xml',
            },
            signal: AbortSignal.timeout(7000),
          });
          if (!res.ok) return;
          const html = await res.text();
          const labels = extractLincolnVdpPackageLabelsFromHtml(html);
          if (item.vin) {
            lincolnVdpCache.set(item.vin, { labels, fetchedAt: Date.now() });
          }
          if (labels.length > 0) {
            vehicles[item.index] = upgradeLincolnVehicleTrimAndTitle(vehicles[item.index], {
              vdpLabels: labels,
            });
          }
        } catch {
          // Non-fatal if an individual VDP times out
        }
      })
    );
  }

  return vehicles;
}

async function fetchSingleCosmosPage(
  dealerId,
  pageId,
  paramsObj,
  pageNumber = 1,
  retries = 1,
  { facetBedLength = '' } = {}
) {
  const queryObj = {
    ...paramsObj,
    pn: '96',
    host: PRESTON_HOST,
  };
  if (pageNumber > 1) {
    queryObj.pt = String(pageNumber);
  }
  const qs = new URLSearchParams(queryObj);
  const qsStr = qs
    .toString()
    .replace(/Vin=([^&]*)/g, (_, val) => `Vin=${val.replace(/%2C/gi, ',')}`);
  const url = `${BASE_URL}/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/${dealerId}/${pageId}?${qsStr}`;

  for (let attempt = 0; attempt <= retries; attempt++) {
    try {
      const res = await fetch(url, {
        headers: {
          'User-Agent': 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
          Accept: 'application/json',
        },
        signal: AbortSignal.timeout(20000),
      });
      if (!res.ok) {
        throw new Error(`PrestonMotor API HTTP ${res.status}`);
      }
      const json = await res.json();
      const cards = Array.isArray(json.DisplayCards) ? json.DisplayCards : [];
      const vehicles = [];
      for (const item of cards) {
        if (item?.IsAdCard || !item?.VehicleCard) continue;
        const parsed = parseVehicleCard(item.VehicleCard, { facetBedLength });
        if (parsed) vehicles.push(parsed);
      }

      const paging = json?.Paging?.PaginationDataModel || {};
      const totalCount = Number(paging.TotalCount) || vehicles.length;
      const pageSize = Number(paging.PageSize) || 96;
      const computedPages =
        pageSize > 0 ? Math.ceil(totalCount / pageSize) : Number(paging.TotalPages) || 1;
      const totalPages = Math.min(45, Math.max(1, Number(paging.TotalPages) || computedPages));

      return { vehicles, totalPages, totalCount };
    } catch (err) {
      if (attempt === retries) throw err;
      await new Promise((r) => setTimeout(r, 350));
    }
  }
  return { vehicles: [], totalPages: 1, totalCount: 0 };
}

/**
 * Fetches ALL result pages (pt = 1 .. totalPages, 96 vehicles/page) from prestonmotor.com
 * in gentle concurrent batches of 3 so broad searches (such as "Ford under $60K") capture
 * every matching vehicle across every Preston Automotive Group store (including Boulevard Ford
 * in Millsboro, DE).
 */
async function fetchAllCosmosPages(
  dealerId,
  pageId,
  paramsObj,
  { maxPrice = null, facetBedLength = '', concurrency = 3 } = {}
) {
  const firstPage = await fetchSingleCosmosPage(dealerId, pageId, paramsObj, 1, 1, {
    facetBedLength,
  });
  const allVehicles = [...firstPage.vehicles];

  if (firstPage.totalPages <= 1) {
    return allVehicles;
  }

  for (let startPt = 2; startPt <= firstPage.totalPages; startPt += concurrency) {
    const pageNums = [];
    for (let pt = startPt; pt < startPt + concurrency && pt <= firstPage.totalPages; pt++) {
      pageNums.push(pt);
    }

    const batchResults = await Promise.all(
      pageNums.map((pt) =>
        fetchSingleCosmosPage(dealerId, pageId, paramsObj, pt, 1, { facetBedLength }).catch(() => ({
          vehicles: [],
        }))
      )
    );

    let batchAllOverCap = false;
    for (const pageRes of batchResults) {
      allVehicles.push(...pageRes.vehicles);

      // DealerOn sorts SRP results by price ascending; if an entire full page has every
      // priced vehicle well above maxPrice * 1.25 (allowing generous margin for rebates),
      // remaining higher-priced pages cannot match.
      if (maxPrice != null && maxPrice > 0 && pageRes.vehicles.length >= 40) {
        const priced = pageRes.vehicles.filter((v) => typeof v.price === 'number' && v.price > 0);
        if (
          priced.length >= 40 &&
          priced.every((v) => v.price > maxPrice * 1.25 && (!v.msrp || v.msrp > maxPrice * 1.25))
        ) {
          batchAllOverCap = true;
        }
      }
    }

    if (batchAllOverCap) break;
  }

  return allVehicles;
}

function cleanKeywordFromNotes(notes) {
  if (!notes) return '';
  return notes
    .split(/[.,;\n]/)[0]
    .replace(
      /\b(?:under|below|max|up\s+to|less\s+than|around|budget(?:\s+of)?)\s*\$?\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b/gi,
      ' '
    )
    .replace(/\$\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b/gi, ' ')
    .replace(/\b(?:looking\s+for|wants?|needs?|targeting|a|an|the|at|in|with)\b/gi, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 50);
}

export async function searchPrestonInventoryWithMeta(rawGuest) {
  const guest = normalizeGuestSpecs(rawGuest);
  const cfg = await refreshDealerOnConfig();
  const cond = (guest.condition || 'Any').toLowerCase();

  const pageIds = [];
  if (cond === 'new') {
    pageIds.push(cfg.newPageId);
  } else if (
    cond === 'pre-owned' ||
    cond === 'used' ||
    cond === 'cpo' ||
    cond === 'certified pre-owned'
  ) {
    pageIds.push(cfg.usedPageId);
  } else {
    pageIds.push(cfg.newPageId, cfg.usedPageId);
  }

  const byVin = new Map();
  let fetchSucceeded = false;
  const make = guest.make;
  const model = guest.model;
  const trim = guest.trim;
  const bedLength = guest.bedLength || '';
  const maxPrice = guest.maxPrice;
  const modelVariants = expandPrestonModelVariants(make, model);
  const bedFacetValues = bedLengthToCosmosFacetValues(bedLength);

  for (const pageId of pageIds) {
    const mergedBatch = [];

    // Strategy 0: Exact DMS BedLength facet query when user specified a truck bed length (e.g. "6.5ft bed")!
    // DealerOn stores factory bed length as a server-side facet ("6-1/2' Box", "5-1/2' Box", "8' Box", etc.)
    // even when VehicleCard comments omit bed dimensions on New factory-invoice trucks.
    if (bedFacetValues.length > 0) {
      const targetModels = modelVariants.length > 0 ? modelVariants : [''];
      for (const mv of targetModels) {
        for (const bedFacet of bedFacetValues) {
          const facetParams = { BedLength: bedFacet };
          if (make) facetParams.Make = make;
          if (mv) facetParams.Model = mv;
          try {
            const facetRes = await fetchAllCosmosPages(cfg.dealerId, pageId, facetParams, {
              maxPrice,
              facetBedLength: bedLength,
            });
            fetchSucceeded = true;
            mergedBatch.push(...facetRes);
          } catch {
            // Ignore individual facet query error
          }
        }
      }
    }

    // Strategy 1: Exact Make + Model facet query across all pages (also captures Pre-Owned units
    // whose dealer build sheet comments specify "6.5' bed" even when DMS BedLength facet is blank)
    if (make && modelVariants.length > 0) {
      for (const mv of modelVariants) {
        try {
          const res = await fetchAllCosmosPages(
            cfg.dealerId,
            pageId,
            { Make: make, Model: mv },
            { maxPrice }
          );
          fetchSucceeded = true;
          mergedBatch.push(...res);
        } catch {
          // Ignore individual variant error
        }
      }
    }

    const isLincolnSearch = isLincolnContext({ make, model, trim });
    const srpTrimForQuery = isLincolnSearch
      ? parseLincolnTrimDescriptor(trim, { isLincoln: true })?.family || ''
      : trim;

    // Strategy 2: Make-only (or Make + Trim) full multi-page scan — e.g. "Ford under $60K" or "Lincoln Premiere II"
    if (make && modelVariants.length === 0) {
      try {
        const params = { Make: make };
        if (srpTrimForQuery && !isLincolnSearch) {
          params.q = `${make} ${srpTrimForQuery}`;
        }
        const makeBatch = await fetchAllCosmosPages(cfg.dealerId, pageId, params, { maxPrice });
        fetchSucceeded = true;
        mergedBatch.push(...makeBatch);
      } catch {
        // Ignore
      }

      if (mergedBatch.length === 0 && srpTrimForQuery && !isLincolnSearch) {
        try {
          const fallbackMakeBatch = await fetchAllCosmosPages(
            cfg.dealerId,
            pageId,
            { Make: make },
            { maxPrice }
          );
          fetchSucceeded = true;
          mergedBatch.push(...fallbackMakeBatch);
        } catch {
          // Ignore
        }
      }
    }

    // Strategy 3: Keyword fallback when Make+Model returned < 5 units or Make was not specified
    if (mergedBatch.length < 5 && (!make || model)) {
      const keywordParts = [make, model, srpTrimForQuery].filter(Boolean);
      const queryParams = {};
      if (make) queryParams.Make = make;
      else if (isLincolnSearch) queryParams.Make = 'Lincoln';
      if (keywordParts.length > 0) {
        queryParams.q = keywordParts.join(' ');
      } else {
        const cleanedNotes = cleanKeywordFromNotes(guest.notes);
        if (cleanedNotes) queryParams.q = cleanedNotes;
      }

      if (Object.keys(queryParams).length > 0) {
        try {
          const kwBatch = await fetchAllCosmosPages(cfg.dealerId, pageId, queryParams, {
            maxPrice,
          });
          fetchSucceeded = true;
          mergedBatch.push(...kwBatch);
        } catch {
          // Ignore keyword error
        }
      }
    }

    // Strategy 4: Broad full-catalog fallback if neither make nor keyword matched (e.g. "SUV under $25K")
    if (mergedBatch.length === 0) {
      try {
        const fallbackParams = make
          ? { Make: make }
          : isLincolnSearch
            ? { Make: 'Lincoln' }
            : {};
        const broadBatch = await fetchAllCosmosPages(cfg.dealerId, pageId, fallbackParams, {
          maxPrice,
        });
        fetchSucceeded = true;
        mergedBatch.push(...broadBatch);
      } catch {
        // Ignore
      }
    }

    for (const v of mergedBatch) {
      const existing = byVin.get(v.vin);
      if (!existing) {
        byVin.set(v.vin, v);
      } else if (!existing.bedLength && v.bedLength) {
        byVin.set(v.vin, {
          ...existing,
          bedLength: v.bedLength,
          highlights: v.highlights,
        });
      }
    }
  }

  const vehicles = await enrichLincolnVehiclesFromVdp(Array.from(byVin.values()));
  return {
    vehicles,
    fetchSucceeded,
  };
}

export async function searchPrestonInventory(rawGuest) {
  const res = await searchPrestonInventoryWithMeta(rawGuest);
  return res.vehicles;
}

/**
 * Verifies a list of VINs directly against live prestonmotor.com New + Pre-Owned/CPO Cosmos SRP
 * endpoints (?Vin=V1,V2,...) in fast batches of 50. Returns { verified: true, liveByVin } ONLY
 * when every batch succeeds on both New and Pre-Owned endpoints so transient network errors never
 * falsely mark a vehicle as removed from the website.
 */
export async function verifyVinsOnPrestonWebsite(rawVins) {
  const uniqueVins = [
    ...new Set(
      Array.from(rawVins || [])
        .map((v) => String(v || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, ''))
        .filter((v) => v.length >= 8)
    ),
  ];
  if (uniqueVins.length === 0) {
    return { verified: true, liveByVin: new Map() };
  }

  const cfg = await refreshDealerOnConfig();
  const liveByVin = new Map();
  const chunkSize = 50;

  try {
    for (let i = 0; i < uniqueVins.length; i += chunkSize) {
      const chunk = uniqueVins.slice(i, i + chunkSize);
      const vinParam = chunk.join(',');
      const [newRes, usedRes] = await Promise.all([
        fetchSingleCosmosPage(cfg.dealerId, cfg.newPageId, { Vin: vinParam }, 1, 1),
        fetchSingleCosmosPage(cfg.dealerId, cfg.usedPageId, { Vin: vinParam }, 1, 1),
      ]);
      const combined = await enrichLincolnVehiclesFromVdp([
        ...newRes.vehicles,
        ...usedRes.vehicles,
      ]);
      for (const v of combined) {
        const cleanVin = String(v?.vin || '').trim().toUpperCase();
        if (cleanVin) {
          liveByVin.set(cleanVin, v);
        }
      }
    }
    return { verified: true, liveByVin };
  } catch {
    return { verified: false, liveByVin: new Map() };
  }
}

let cachedFullCatalog = {
  vehicles: [],
  fetchedAt: 0,
};

/**
 * Fetches the ENTIRE live prestonmotor.com inventory across all New and Pre-Owned/CPO pages
 * (with a 5-minute TTL cache) so Gemini document-equivalence matching evaluates every vehicle
 * across all Preston Automotive Group dealerships.
 */
export async function fetchEntirePrestonInventory({ forceRefresh = false } = {}) {
  const now = Date.now();
  if (
    !forceRefresh &&
    cachedFullCatalog.vehicles.length > 0 &&
    now - cachedFullCatalog.fetchedAt < 5 * 60 * 1000
  ) {
    return cachedFullCatalog.vehicles;
  }

  const cfg = await refreshDealerOnConfig();
  const [newList, usedList] = await Promise.all([
    fetchAllCosmosPages(cfg.dealerId, cfg.newPageId, {}, { concurrency: 6 }).catch(() => []),
    fetchAllCosmosPages(cfg.dealerId, cfg.usedPageId, {}, { concurrency: 6 }).catch(() => []),
  ]);

  const byVin = new Map();
  for (const v of [...newList, ...usedList]) {
    if (!v?.vin) continue;
    if (!byVin.has(v.vin)) {
      byVin.set(v.vin, v);
    }
  }

  const merged = await enrichLincolnVehiclesFromVdp(Array.from(byVin.values()));
  if (merged.length > 0) {
    cachedFullCatalog = {
      vehicles: merged,
      fetchedAt: now,
    };
  }
  return merged;
}
