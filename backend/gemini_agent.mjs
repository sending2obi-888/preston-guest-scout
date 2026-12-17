import { getSetting } from './db.mjs';
import {
  classifyVehicleTransmission,
  classifyVehicleType,
  doesVehicleMatchCabStyle,
  doesVehicleMatchColor,
  doesVehicleMatchDoors,
  doesVehicleMatchEngine,
  doesVehicleMatchModel,
  doesVehicleMatchStrictPackages,
  doesVehicleMatchTransmission,
  doesVehicleMatchTrim,
  doesVehicleMatchVehicleType,
  extractBedLengthFromVehicle,
  formatBedLengthLabel,
  formatDoorsLabel,
} from './natural_language_parser.mjs';
import { normalizeGuestSpecs } from './preston_scraper.mjs';

function doesVehicleMatchDrivetrain(targetDrivetrain, v) {
  if (!targetDrivetrain || targetDrivetrain === 'Any') return true;
  const targetDt = targetDrivetrain.toUpperCase();
  const vDt = String(v.drivetrain || '').toUpperCase();
  const hay = `${vDt} ${(v.highlights || []).join(' ')} ${v.commentsSummary || ''}`.toUpperCase();

  if (targetDt === '4WD') {
    return (
      vDt === '4WD' ||
      vDt === 'AWD / 4WD' ||
      hay.includes('4WD') ||
      hay.includes('4X4') ||
      hay.includes('FOUR WHEEL DRIVE') ||
      hay.includes('4-WHEEL DRIVE')
    );
  }
  if (targetDt === 'AWD') {
    return (
      vDt === 'AWD' ||
      vDt === 'AWD / 4WD' ||
      hay.includes('AWD') ||
      hay.includes('ALL WHEEL DRIVE') ||
      hay.includes('ALL-WHEEL DRIVE')
    );
  }
  if (targetDt === 'RWD') {
    return vDt === 'RWD' || hay.includes('RWD') || hay.includes('REAR WHEEL DRIVE') || hay.includes('2WD');
  }
  if (targetDt === 'FWD') {
    return vDt === 'FWD' || hay.includes('FWD') || hay.includes('FRONT WHEEL DRIVE');
  }
  return vDt === targetDt || hay.includes(targetDt);
}

export function preFilterCandidates(rawGuest, candidates) {
  const guest = normalizeGuestSpecs(rawGuest);
  const specificRaw = String(rawGuest?.specificVinOrStock || '').trim();
  const specificAlnum = specificRaw.toUpperCase().replace(/[^A-Z0-9]/g, '');

  return candidates.filter((v) => {
    // -1. Specific VIN or Stock # target filter
    if (specificAlnum) {
      const vVin = String(v.vin || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
      const vStock = String(v.stockNumber || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
      const matchesVinOrStock =
        (vVin && vVin === specificAlnum) ||
        (vStock && vStock === specificAlnum) ||
        (specificAlnum.length >= 6 &&
          specificAlnum.length < 17 &&
          vVin.length === 17 &&
          vVin.endsWith(specificAlnum));
      if (!matchesVinOrStock) {
        return false;
      }
    }

    // 0. Vehicle Type (Car, SUV, Truck, Van)
    if (
      guest.vehicleType &&
      guest.vehicleType !== 'Any' &&
      !doesVehicleMatchVehicleType(guest.vehicleType, v)
    ) {
      return false;
    }

    // 1. Make
    if (guest.make) {
      const targetMake = guest.make.trim().toLowerCase();
      const makeHay = `${v.make || ''} ${v.title || ''}`.toLowerCase();
      if (!makeHay.includes(targetMake)) {
        return false;
      }
    }

    // 2. Model (exact model disambiguation: e.g. F150 -> F-150, Bronco != Bronco Sport, CX-5 != CX-50)
    if (guest.model && !doesVehicleMatchModel(guest.model, v)) {
      return false;
    }

    // 3. Trim (strict word-boundary trim check: e.g. XLT != XL, XL != XLT, ST != STX/ST-Line)
    if (guest.trim && !doesVehicleMatchTrim(guest.trim, v)) {
      return false;
    }

    // 4. Truck Bed Length (strict check: e.g. "6.5ft bed" -> ONLY verified 6.5' bed trucks)
    if (guest.bedLength) {
      const vBed =
        v.bedLength ||
        extractBedLengthFromVehicle(
          v,
          v.fullCommentsSearchText || v.commentsSummary || ''
        );
      if (!vBed || vBed.replace(/'$/, '') !== String(guest.bedLength).replace(/'$/, '')) {
        return false;
      }
    }

    // 5. Cab Style (Regular Cab / SuperCab / Crew Cab) & Number of Doors (2 / 3 / 4 / 5)
    if (guest.cabStyle && !doesVehicleMatchCabStyle(guest.cabStyle, v)) {
      return false;
    }
    if (guest.doors && !doesVehicleMatchDoors(guest.doors, v)) {
      return false;
    }

    // 6. Engine / Powertrain (strict only when not in a "preferred" clause)
    if (guest.engineSpec && !doesVehicleMatchEngine(guest.engineSpec, v)) {
      return false;
    }

    // 7. Drivetrain & Transmission
    if (guest.drivetrain && guest.drivetrain !== 'Any') {
      if (!doesVehicleMatchDrivetrain(guest.drivetrain, v)) {
        return false;
      }
    }
    if (guest.transmission && guest.transmission !== 'Any') {
      if (!doesVehicleMatchTransmission(guest.transmission, v)) {
        return false;
      }
    }

    // 8. Exterior Color
    if (guest.exteriorColor && !doesVehicleMatchColor(guest.exteriorColor, v)) {
      return false;
    }

    // 9. Explicit Strict Equipment / Package Codes (e.g. FX4, 302A, Black Appearance, Tow/Haul)
    if (
      Array.isArray(guest.strictPackages) &&
      guest.strictPackages.length > 0 &&
      !doesVehicleMatchStrictPackages(guest.strictPackages, v)
    ) {
      return false;
    }

    // 10. Year range
    if (guest.minYear && v.year && v.year < Number(guest.minYear)) {
      return false;
    }
    if (guest.maxYear && v.year && v.year > Number(guest.maxYear)) {
      return false;
    }

    // 11. Strict minPrice floor & maxPrice cap
    if (guest.minPrice != null && Number(guest.minPrice) > 0) {
      const floor = Number(guest.minPrice);
      const effectivePrice =
        typeof v.price === 'number' && v.price > 0
          ? v.price
          : typeof v.msrp === 'number' && v.msrp > 0
            ? v.msrp
            : null;
      if (effectivePrice == null || effectivePrice < floor) {
        return false;
      }
    }

    if (guest.maxPrice != null && Number(guest.maxPrice) > 0) {
      const cap = Number(guest.maxPrice);
      const effectivePrice =
        typeof v.price === 'number' && v.price > 0
          ? v.price
          : typeof v.msrp === 'number' && v.msrp > 0
            ? v.msrp
            : null;
      if (effectivePrice == null || effectivePrice > cap) {
        return false;
      }
    }

    // 12. Max Mileage cap
    if (guest.maxMileage && typeof v.mileage === 'number' && v.mileage > Number(guest.maxMileage)) {
      return false;
    }

    // 13. Condition
    if (guest.condition && guest.condition !== 'Any') {
      const c = guest.condition.toLowerCase();
      const vc = (v.condition || '').toLowerCase();
      if (c === 'new' && !vc.includes('new')) return false;
      if (c === 'cpo' && !vc.includes('certified')) return false;
      if (c === 'pre-owned' && vc.includes('new') && !vc.includes('pre')) return false;
    }

    // 14. Dealership / Town location hints
    if (Array.isArray(guest.locationHints) && guest.locationHints.length > 0) {
      const locHay = `${v.location || ''} ${v.dealerCity || ''} ${v.dealerState || ''}`.toLowerCase();
      const matchesLocation = guest.locationHints.some((hint) => locHay.includes(hint));
      if (!matchesLocation) return false;
    }

    return true;
  });
}

function storedMatchToCandidate(m = {}) {
  const matchedFeatures = Array.isArray(m.matchedFeatures) ? m.matchedFeatures : [];
  const allHighlights = Array.isArray(m.allHighlights)
    ? m.allHighlights
    : Array.isArray(m.highlights)
      ? m.highlights
      : [];
  const combinedHighlights = [...new Set([...allHighlights, ...matchedFeatures].map(String))];
  const featText = matchedFeatures.join(' ');
  const combinedComments = [
    m.commentsSummary || '',
    m.agentSummary || '',
    featText,
  ]
    .filter(Boolean)
    .join(' ');

  let inferredYear = m.year != null ? Number(m.year) : null;
  if (!inferredYear && m.title) {
    const ym = String(m.title).match(/\b(20\d{2}|19\d{2})\b/);
    if (ym) inferredYear = Number(ym[1]);
  }

  let inferredDoors = String(m.doors || '').trim();
  if (!inferredDoors && featText) {
    const dm = featText.match(/\b([2345])\s*Doors?\b/i);
    if (dm) inferredDoors = dm[1];
  }

  let inferredBed = String(m.bedLength || '').trim();
  if (!inferredBed) {
    inferredBed = extractBedLengthFromVehicle(
      { title: m.title || '', bodyStyle: m.bodyStyle || '' },
      combinedComments
    );
  }

  return {
    vin: m.vin || '',
    stockNumber: m.stockNumber || '',
    title: m.title || '',
    year: inferredYear,
    make: m.make || '',
    model: m.model || '',
    trim: m.trim || '',
    condition: m.condition || '',
    price: typeof m.price === 'number' ? m.price : m.price != null ? Number(m.price) : null,
    msrp: typeof m.msrp === 'number' ? m.msrp : m.msrp != null ? Number(m.msrp) : null,
    location: m.location || '',
    mileage: typeof m.mileage === 'number' ? m.mileage : m.mileage != null ? Number(m.mileage) : null,
    drivetrain: m.drivetrain || '',
    transmission: m.transmission || '',
    engine: m.engine || '',
    doors: inferredDoors,
    bedLength: inferredBed,
    bodyStyle: m.bodyStyle || '',
    exteriorColor: m.exteriorColor || '',
    interiorColor: m.interiorColor || '',
    highlights: combinedHighlights,
    commentsSummary: combinedComments,
    fullCommentsSearchText: combinedComments,
  };
}

export function doesStoredMatchSatisfyTarget(matchObj, rawTarget) {
  if (!matchObj || !rawTarget) return false;
  const specificRaw = String(rawTarget.specificVinOrStock || '').trim();
  if (specificRaw) {
    const cleanAlnum = specificRaw.toUpperCase().replace(/[^A-Z0-9]/g, '');
    const mVin = String(matchObj.vin || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    const mStock = String(matchObj.stockNumber || matchObj.stock_number || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    const matchesVinOrStock =
      (mVin && mVin === cleanAlnum) ||
      (mStock && mStock === cleanAlnum) ||
      (cleanAlnum.length >= 6 && cleanAlnum.length < 17 && mVin.length === 17 && mVin.endsWith(cleanAlnum));
    if (!matchesVinOrStock) return false;
  }
  const spec = normalizeGuestSpecs(rawTarget);
  const v = storedMatchToCandidate(matchObj);

  if (spec.vehicleType && spec.vehicleType !== 'Any') {
    const vType = classifyVehicleType(v);
    if (vType && vType !== spec.vehicleType) return false;
  }

  if (spec.make) {
    const targetMake = spec.make.trim().toLowerCase();
    const makeHay = `${v.make} ${v.title}`.trim().toLowerCase();
    if (makeHay && !makeHay.includes(targetMake)) return false;
  }

  if (spec.model && !doesVehicleMatchModel(spec.model, v)) {
    return false;
  }

  if (spec.trim && (v.trim || v.title) && !doesVehicleMatchTrim(spec.trim, v)) {
    return false;
  }

  if (spec.bedLength) {
    const targetBed = String(spec.bedLength).replace(/'$/, '');
    const vBed = String(v.bedLength || '').replace(/'$/, '');
    if (vBed) {
      if (vBed !== targetBed) return false;
    } else if (
      Object.prototype.hasOwnProperty.call(matchObj, 'bedLength') &&
      matchObj.bedLength !== undefined
    ) {
      return false;
    }
  }

  if (spec.cabStyle) {
    const hasCabSignal =
      Boolean(v.bodyStyle) ||
      /\b(?:regular\s+cab|reg\s+cab|single\s+cab|super\s*cab|extended\s+cab|super\s*crew|crew\s+cab|quad\s+cab|mega\s+cab|double\s+cab)\b/i.test(
        `${v.title} ${v.commentsSummary}`
      );
    if (hasCabSignal && !doesVehicleMatchCabStyle(spec.cabStyle, v)) {
      return false;
    }
  }

  if (spec.doors) {
    const hasDoorSignal =
      Boolean(v.doors) ||
      Boolean(v.bodyStyle) ||
      /\b(?:[2345][-\s]*door|regular\s+cab|super\s*cab|super\s*crew|crew\s+cab|bronco|wrangler|mustang)\b/i.test(
        `${v.title} ${v.commentsSummary}`
      );
    if (hasDoorSignal && !doesVehicleMatchDoors(spec.doors, v)) {
      return false;
    }
  }

  if (spec.engineSpec && v.engine && !doesVehicleMatchEngine(spec.engineSpec, v)) {
    return false;
  }

  if (spec.drivetrain && spec.drivetrain !== 'Any') {
    const hasDtSignal =
      Boolean(v.drivetrain) ||
      /\b(?:4wd|4x4|awd|fwd|rwd|2wd)\b/i.test(`${v.title} ${v.highlights.join(' ')}`);
    if (hasDtSignal && !doesVehicleMatchDrivetrain(spec.drivetrain, v)) {
      return false;
    }
  }

  if (spec.transmission && spec.transmission !== 'Any') {
    const hasTransSignal =
      Boolean(String(v.transmission || '').trim()) ||
      Boolean(classifyVehicleTransmission(v));
    if (hasTransSignal && !doesVehicleMatchTransmission(spec.transmission, v)) {
      return false;
    }
  }

  if (spec.exteriorColor && v.exteriorColor && !doesVehicleMatchColor(spec.exteriorColor, v)) {
    return false;
  }

  if (
    Array.isArray(spec.strictPackages) &&
    spec.strictPackages.length > 0 &&
    Boolean(matchObj.commentsSummary) &&
    !doesVehicleMatchStrictPackages(spec.strictPackages, v)
  ) {
    return false;
  }

  if (spec.minYear && v.year && v.year < Number(spec.minYear)) {
    return false;
  }
  if (spec.maxYear && v.year && v.year > Number(spec.maxYear)) {
    return false;
  }

  if (spec.minPrice != null && Number(spec.minPrice) > 0) {
    const floor = Number(spec.minPrice);
    const effectivePrice =
      typeof v.price === 'number' && v.price > 0
        ? v.price
        : typeof v.msrp === 'number' && v.msrp > 0
          ? v.msrp
          : null;
    if (effectivePrice != null && effectivePrice < floor) {
      return false;
    }
  }

  if (spec.maxPrice != null && Number(spec.maxPrice) > 0) {
    const cap = Number(spec.maxPrice);
    const effectivePrice =
      typeof v.price === 'number' && v.price > 0
        ? v.price
        : typeof v.msrp === 'number' && v.msrp > 0
          ? v.msrp
          : null;
    if (effectivePrice != null && effectivePrice > cap) {
      return false;
    }
  }

  if (spec.maxMileage && typeof v.mileage === 'number' && v.mileage > Number(spec.maxMileage)) {
    return false;
  }

  if (spec.condition && spec.condition !== 'Any' && v.condition) {
    const c = spec.condition.toLowerCase();
    const vc = v.condition.toLowerCase();
    if (c === 'new' && !vc.includes('new')) return false;
    if (c === 'cpo' && !vc.includes('certified')) return false;
    if (c === 'pre-owned' && vc.includes('new') && !vc.includes('pre')) return false;
  }

  if (Array.isArray(spec.locationHints) && spec.locationHints.length > 0 && v.location) {
    const locHay = v.location.toLowerCase();
    if (!spec.locationHints.some((hint) => locHay.includes(hint))) {
      return false;
    }
  }

  return true;
}

export function resolveMatchingTargetForStoredMatch(matchObj, guest) {
  if (!matchObj || !guest) return null;
  const targets =
    Array.isArray(guest.vehicleTargets) && guest.vehicleTargets.length > 0
      ? guest.vehicleTargets
      : [guest];
  const isManuallyLinkedSelected =
    Boolean(matchObj.isManuallyLinked) && Boolean(matchObj.isSelectedCandidate);
  if (targets.length === 1) {
    if (doesStoredMatchSatisfyTarget(matchObj, targets[0])) return targets[0];
    return isManuallyLinkedSelected ? targets[0] : null;
  }
  const mTid = String(matchObj.targetId || '').trim();
  if (mTid) {
    const assigned = targets.find((t) => String(t.id || '') === mTid);
    if (assigned && doesStoredMatchSatisfyTarget(matchObj, assigned)) {
      return assigned;
    }
  }
  for (const t of targets) {
    if (doesStoredMatchSatisfyTarget(matchObj, t)) {
      return t;
    }
  }
  if (isManuallyLinkedSelected && targets.length > 0) {
    if (mTid) {
      const assigned = targets.find((t) => String(t.id || '') === mTid);
      if (assigned) return assigned;
    }
    return targets[0];
  }
  return null;
}

export function deterministicEvaluate(rawGuest, candidates) {
  const guest = normalizeGuestSpecs(rawGuest);
  const strictFiltered = preFilterCandidates(guest, candidates);
  const results = [];

  const desiredFeatures = [...(Array.isArray(guest.features) ? guest.features : [])];
  const preferenceClauses = Array.isArray(guest.preferenceClauses) ? guest.preferenceClauses : [];

  for (const v of strictFiltered) {
    const matchedFeatures = [];
    let score = 84;

    const vBed =
      v.bedLength ||
      extractBedLengthFromVehicle(v, v.fullCommentsSearchText || v.commentsSummary || '');

    // 1. Bed Length badge (prominently surfaced when requested or known on trucks)
    if (guest.bedLength) {
      matchedFeatures.push(`${formatBedLengthLabel(guest.bedLength)} (Verified)`);
      score += 6;
    } else if (vBed) {
      matchedFeatures.push(formatBedLengthLabel(vBed));
    }

    // 2. Trim badge
    if (guest.trim) {
      matchedFeatures.push(`${v.trim || guest.trim} Trim Package`);
      score += 5;
    } else if (v.trim) {
      matchedFeatures.push(`${v.trim} Trim`);
    }

    // 3. Cab Style, Doors & Engine badges
    if (guest.doors) {
      matchedFeatures.push(`${formatDoorsLabel(guest.doors)} Configuration`);
      score += 4;
    }
    if (guest.cabStyle) {
      matchedFeatures.push(v.bodyStyle || guest.cabStyle);
      score += 3;
    }
    if (guest.engineSpec) {
      matchedFeatures.push(`${guest.engineSpec} Powertrain`);
      score += 3;
    }

    // 4. Drivetrain & Transmission badges
    if (guest.drivetrain && guest.drivetrain !== 'Any') {
      matchedFeatures.push(`${v.drivetrain || guest.drivetrain} Drivetrain`);
      score += 4;
    } else if (v.drivetrain) {
      matchedFeatures.push(`${v.drivetrain} Drivetrain`);
    }

    const vTransClass = classifyVehicleTransmission(v);
    if (guest.transmission && guest.transmission !== 'Any') {
      matchedFeatures.push(`${vTransClass || guest.transmission} Transmission`);
      score += 5;
    } else if (vTransClass === 'Manual') {
      matchedFeatures.push('Manual Transmission');
    }

    const vTypeClass = classifyVehicleType(v);
    if (guest.vehicleType && guest.vehicleType !== 'Any') {
      matchedFeatures.push(`${vTypeClass || guest.vehicleType} Vehicle Type`);
      score += 4;
    }

    // 5. Make / Model / Condition badge
    if (guest.make && v.make) {
      matchedFeatures.push(`${v.year || ''} ${v.make} ${v.model} (${v.condition})`.trim());
    }

    // 6. Price check
    if (guest.minPrice && guest.maxPrice && v.price) {
      matchedFeatures.push(
        `$${v.price.toLocaleString()} Preston Price (Within $${Number(guest.minPrice).toLocaleString()}–$${Number(guest.maxPrice).toLocaleString()} range)`
      );
      score += 4;
    } else if (guest.maxPrice && v.price) {
      const savings = Math.round(Number(guest.maxPrice) - v.price);
      matchedFeatures.push(
        savings > 0
          ? `$${v.price.toLocaleString()} Preston Price ($${savings.toLocaleString()} under $${Number(guest.maxPrice).toLocaleString()} cap)`
          : `Meets $${Number(guest.maxPrice).toLocaleString()} Max Budget`
      );
      score += 4;
    } else if (guest.minPrice && v.price) {
      matchedFeatures.push(
        `$${v.price.toLocaleString()} Preston Price (Meets $${Number(guest.minPrice).toLocaleString()}+ min price)`
      );
      score += 4;
    }

    // 7. Year, Mileage, Color & Strict Packages
    if ((guest.minYear || guest.maxYear) && v.year) {
      matchedFeatures.push(`${v.year} ${v.condition} Model Year`);
    }
    if (guest.maxMileage && typeof v.mileage === 'number') {
      matchedFeatures.push(
        `${v.mileage.toLocaleString()} mi (Under ${Number(guest.maxMileage).toLocaleString()} mi limit)`
      );
    }
    if (guest.exteriorColor && v.exteriorColor) {
      matchedFeatures.push(`${v.exteriorColor} Exterior`);
      score += 3;
    }
    if (Array.isArray(guest.strictPackages)) {
      for (const pkg of guest.strictPackages) {
        matchedFeatures.push(pkg);
        score += 3;
      }
    }

    // 8. Soft / Preferred features against vehicle highlights + build sheet
    const vHighlights = Array.isArray(v.highlights) ? v.highlights : [];
    const fullText =
      `${vHighlights.join(' | ')} | ${v.engine || ''} | ${v.transmission || ''} | ${v.exteriorColor || ''} | ${v.interiorColor || ''} | ${v.location || ''} | ${v.fullCommentsSearchText || v.commentsSummary || ''}`.toLowerCase();

    for (const reqFeat of desiredFeatures) {
      const cleanReq = reqFeat.trim();
      if (!cleanReq) continue;
      const keywords = cleanReq
        .toLowerCase()
        .replace(/[^a-z0-9\s]/g, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 3);

      const exactHighlight = vHighlights.find(
        (h) =>
          h.toLowerCase().includes(cleanReq.toLowerCase()) ||
          keywords.some((kw) => h.toLowerCase().includes(kw))
      );

      if (exactHighlight) {
        matchedFeatures.push(exactHighlight);
        score += 2;
      } else if (keywords.length > 0 && keywords.some((kw) => fullText.includes(kw))) {
        matchedFeatures.push(cleanReq);
        score += 1;
      }
    }

    for (const pref of preferenceClauses) {
      const kws = pref
        .toLowerCase()
        .replace(/\b(?:prefer(?:s|red)?|ideally|nice\s+to\s+have|optional|if\s+possible)\b/gi, ' ')
        .split(/\s+/)
        .filter((w) => w.length >= 3);
      if (kws.length > 0 && kws.some((kw) => fullText.includes(kw))) {
        score += 2;
      }
    }

    if (matchedFeatures.length < 5) {
      for (const h of vHighlights.slice(0, 6)) {
        const hLower = h.toLowerCase();
        const alreadyCovered = matchedFeatures.some(
          (mf) =>
            mf.toLowerCase() === hLower ||
            mf.toLowerCase().includes(hLower) ||
            (hLower === '4wd/awd' && mf.toLowerCase().includes('drivetrain'))
        );
        if (!alreadyCovered) {
          matchedFeatures.push(h);
        }
        if (matchedFeatures.length >= 6) break;
      }
    }

    const dedupedFeatures = Array.from(new Set(matchedFeatures)).slice(0, 8);
    const clampedScore = Math.min(99, score);

    const priceSpecLabel =
      guest.minPrice && guest.maxPrice
        ? `$${Number(guest.minPrice).toLocaleString()}–$${Number(guest.maxPrice).toLocaleString()} price range`
        : guest.minPrice
          ? `$${Number(guest.minPrice).toLocaleString()}+ min price`
          : guest.maxPrice
            ? `under $${Number(guest.maxPrice).toLocaleString()} budget`
            : null;

    const specSummaryParts = [
      guest.vehicleType && guest.vehicleType !== 'Any' ? guest.vehicleType : null,
      guest.make || null,
      guest.model || null,
      guest.trim ? `${guest.trim} trim` : null,
      guest.doors ? formatDoorsLabel(guest.doors) : null,
      guest.bedLength ? formatBedLengthLabel(guest.bedLength) : null,
      guest.cabStyle || null,
      guest.transmission && guest.transmission !== 'Any' ? `${guest.transmission} transmission` : null,
      guest.drivetrain && guest.drivetrain !== 'Any' ? guest.drivetrain : null,
      priceSpecLabel,
    ].filter(Boolean);

    results.push({
      vehicle: v,
      matchScore: clampedScore,
      matchedFeatures: dedupedFeatures,
      agentSummary: `Verified match at ${v.location}: ${v.title} (${v.condition}) priced at ${
        v.price ? `$${v.price.toLocaleString()}` : 'Call for Price'
      } satisfies ${guest.name}'s ${
        specSummaryParts.length > 0 ? specSummaryParts.join(', ') : 'target vehicle'
      } criteria.`,
    });
  }

  results.sort((a, b) => {
    if (b.matchScore !== a.matchScore) return b.matchScore - a.matchScore;
    const pa = a.vehicle.price ?? Number.MAX_SAFE_INTEGER;
    const pb = b.vehicle.price ?? Number.MAX_SAFE_INTEGER;
    return pa - pb;
  });

  return results;
}

function sampleAcrossLocations(vehicles, limit = 30) {
  if (vehicles.length <= limit) return vehicles;
  const byLoc = new Map();
  for (const v of vehicles) {
    const loc = v.location || 'Preston Automotive Group';
    if (!byLoc.has(loc)) byLoc.set(loc, []);
    byLoc.get(loc).push(v);
  }
  const picked = [];
  let idx = 0;
  while (picked.length < limit) {
    let addedInRound = false;
    for (const list of byLoc.values()) {
      if (idx < list.length) {
        picked.push(list[idx]);
        addedInRound = true;
        if (picked.length >= limit) break;
      }
    }
    if (!addedInRound) break;
    idx++;
  }
  return picked;
}

export async function evaluateInventoryWithGeminiAgent(rawGuest, candidates) {
  const guest = normalizeGuestSpecs(rawGuest);
  const apiKey = getSetting('gemini_api_key');
  const model = getSetting('gemini_model') || 'gemini-2.5-flash';

  const preFiltered = preFilterCandidates(guest, candidates);
  if (preFiltered.length === 0) {
    return {
      mode: apiKey ? 'gemini' : 'smart-matcher',
      matches: [],
      summary: `Scanned ${candidates.length} live prestonmotor.com vehicles; 0 met ${guest.name}'s exact vehicle criteria.`,
    };
  }

  const fullDeterministicMatches = deterministicEvaluate(guest, preFiltered);
  const deterministicByVin = new Map(
    fullDeterministicMatches.map((dm) => [dm.vehicle.vin, dm])
  );

  if (!apiKey) {
    const locCount = new Set(fullDeterministicMatches.map((m) => m.vehicle.location)).size;
    return {
      mode: 'smart-matcher',
      matches: fullDeterministicMatches,
      summary: `Scanned ${candidates.length} live prestonmotor.com vehicles across all pages; found ${fullDeterministicMatches.length} matching vehicle(s) across ${locCount} Preston dealership location(s).`,
    };
  }

  const sampledVehicles = sampleAcrossLocations(preFiltered, 30);
  const compactCandidates = sampledVehicles.map((v) => ({
    vin: v.vin,
    title: v.title,
    year: v.year,
    make: v.make,
    model: v.model,
    trim: v.trim,
    bodyStyle: v.bodyStyle,
    doors: v.doors || '',
    bedLength: v.bedLength || '',
    condition: v.condition,
    price: v.price,
    location: v.location,
    mileage: v.mileage,
    drivetrain: v.drivetrain,
    engine: v.engine,
    exteriorColor: v.exteriorColor,
    interiorColor: v.interiorColor,
    highlights: v.highlights,
    packagesAndComments: v.commentsSummary,
  }));

  const guestCriteria = {
    guestName: guest.name,
    condition: guest.condition,
    vehicleType: guest.vehicleType || 'Any',
    minYear: guest.minYear,
    maxYear: guest.maxYear,
    make: guest.make,
    model: guest.model,
    trim: guest.trim,
    doors: guest.doors || '',
    bedLength: guest.bedLength || '',
    cabStyle: guest.cabStyle || '',
    engineSpec: guest.engineSpec || '',
    minPrice: guest.minPrice,
    maxPrice: guest.maxPrice,
    maxMileage: guest.maxMileage,
    drivetrain: guest.drivetrain,
    exteriorColor: guest.exteriorColor,
    exteriorColors: guest.exteriorColors || [],
    strictPackages: guest.strictPackages || [],
    mustHaveFeatures: guest.features,
    additionalNotesAndSpecs: guest.notes,
  };

  const systemPrompt = `You are the Preston Automotive Group Gemini Inventory Scout Agent.
Evaluate live vehicle listings from prestonmotor.com against the guest's exact target vehicle specifications and natural-language requirements.
Rules:
1. Only include vehicles that strictly satisfy EVERY specified requirement (make, exact model, exact trim, doors if specified, bedLength if specified, cabStyle if specified, drivetrain if specified, price cap if specified, exteriorColor/exteriorColors if specified — when multiple exteriorColors are listed, a vehicle matches if its exterior color matches ANY of the listed colors — and strict packages).
2. For each matching vehicle, populate "matchedFeatures" with 3 to 8 concrete, specific features of THAT vehicle that directly meet the guest's specs (e.g., "4 Doors Configuration", "6.5 ft Bed (Verified)", "XLT Trim Package", "4WD Drivetrain", "Oxford White Exterior").
3. Provide a concise, helpful 1-2 sentence "agentSummary" explaining why this specific unit at its Preston dealership location fits the guest.`;

  const body = {
    systemInstruction: {
      parts: [{ text: systemPrompt }],
    },
    contents: [
      {
        role: 'user',
        parts: [
          {
            text: JSON.stringify({
              guestRequirements: guestCriteria,
              totalQualifyingInventoryCount: preFiltered.length,
              prestonMotorCandidatesSample: compactCandidates,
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
          matches: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                vin: { type: 'STRING' },
                matchScore: { type: 'INTEGER' },
                matchedFeatures: {
                  type: 'ARRAY',
                  items: { type: 'STRING' },
                },
                agentSummary: { type: 'STRING' },
              },
              required: ['vin', 'matchScore', 'matchedFeatures', 'agentSummary'],
            },
          },
        },
        required: ['overallSummary', 'matches'],
      },
    },
  };

  try {
    const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(
      model
    )}:generateContent?key=${encodeURIComponent(apiKey)}`;

    const res = await fetch(endpoint, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(30000),
    });

    if (!res.ok) {
      const errText = await res.text();
      throw new Error(`Gemini API HTTP ${res.status}: ${errText.slice(0, 160)}`);
    }

    const data = await res.json();
    const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text || '{}';
    const parsed = JSON.parse(rawText);
    const byVin = new Map(preFiltered.map((v) => [v.vin, v]));
    const sampledVinSet = new Set(sampledVehicles.map((v) => v.vin));

    const geminiByVin = new Map();
    for (const m of parsed.matches || []) {
      // Only allow VINs that already passed strict deterministic pre-filtering!
      const vehicle = byVin.get(m.vin);
      if (!vehicle || !deterministicByVin.has(m.vin)) continue;
      const detFeatures = deterministicByVin.get(m.vin)?.matchedFeatures || [];
      const combinedFeatures = Array.from(
        new Set([
          ...(guest.doors ? [`${formatDoorsLabel(guest.doors)} Configuration`] : []),
          ...(guest.bedLength ? [`${formatBedLengthLabel(guest.bedLength)} (Verified)`] : []),
          ...(guest.trim ? [`${vehicle.trim || guest.trim} Trim Package`] : []),
          ...(Array.isArray(m.matchedFeatures) ? m.matchedFeatures : []),
          ...detFeatures,
        ])
      ).slice(0, 8);

      geminiByVin.set(m.vin, {
        vehicle,
        matchScore: Math.max(1, Math.min(100, Number(m.matchScore) || 90)),
        matchedFeatures: combinedFeatures,
        agentSummary: m.agentSummary || deterministicByVin.get(m.vin)?.agentSummary || '',
      });
    }

    const hasCustomNotes = String(guest.notes || '').trim().length > 0;
    let mergedMatches;
    if (geminiByVin.size === 0) {
      mergedMatches = fullDeterministicMatches;
    } else if (preFiltered.length <= 30 && hasCustomNotes) {
      mergedMatches = Array.from(geminiByVin.values());
    } else {
      // Every vehicle in fullDeterministicMatches already satisfied all strict structural criteria;
      // use Gemini's rich summary/score where available without dropping qualifying inventory!
      mergedMatches = fullDeterministicMatches.map((dm) => {
        const vin = dm.vehicle.vin;
        return geminiByVin.get(vin) || dm;
      });
    }

    mergedMatches.sort((a, b) => {
      if (b.matchScore !== a.matchScore) return b.matchScore - a.matchScore;
      const pa = a.vehicle.price ?? Number.MAX_SAFE_INTEGER;
      const pb = b.vehicle.price ?? Number.MAX_SAFE_INTEGER;
      return pa - pb;
    });

    const locCount = new Set(mergedMatches.map((m) => m.vehicle.location)).size;
    return {
      mode: 'gemini',
      matches: mergedMatches,
      summary: `Gemini Agent (${model}) scanned ${candidates.length} live prestonmotor.com vehicles and verified ${mergedMatches.length} match(es) across ${locCount} Preston dealership location(s).`,
    };
  } catch (err) {
    const locCount = new Set(fullDeterministicMatches.map((m) => m.vehicle.location)).size;
    return {
      mode: 'gemini-fallback',
      matches: fullDeterministicMatches,
      summary: `Scanned ${candidates.length} live prestonmotor.com vehicles (${fullDeterministicMatches.length} matches across ${locCount} locations). Note: Gemini fallback used (${err.message}).`,
    };
  }
}
