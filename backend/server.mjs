import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import {
  db,
  getSetting,
  setSetting,
  mapGuestRow,
  mapMatchRow,
  mapNotificationRow,
  formatVehicleTargetLabel,
} from './db.mjs';
import {
  normalizeGuestSpecs,
  lookupPrestonVehicleByVinOrStock,
  searchPrestonInventory,
  fetchEntirePrestonInventory,
  formatLookupVehicleMatch,
  matchTypeForVehicleLookup,
  normalizeInventoryLookupQuery,
} from './preston_scraper.mjs';
import {
  queryAndSyncWithGoogleDrive,
  scheduleAutoSaveToGoogleDrive,
  getDriveSyncStatus,
  mergeRemoteSnapshotIntoLocal,
  exportLocalSnapshot,
  getEffectiveWebOAuthClientId,
  extractWebClientIdFromAny,
} from './drive_sync.mjs';
import {
  getScheduleStatus,
  runSearchForGuest,
  runSearchForAllActiveGuests,
  startTwiceDailyScheduler,
  pruneNonMatchingMatchesForGuest,
  reconcileWebsiteMatches,
} from './scheduler.mjs';
import { getCalendarStatus, scheduleRecallFixGuestCallEvent } from './calendar_sync.mjs';
import {
  ensureInitialServerBackup,
  listServerBackups,
  recordServerBackup,
  inspectServerBackupConflicts,
  restoreServerBackup,
} from './backups.mjs';
import {
  checkVinRecallsWithGemini,
  listRecentVinRecallChecks,
  scan2026NautilusHybridsRecallFree,
  scanDealerInventoryRecallFree,
  updateVinRecallCampaignStatus,
} from './nhtsa_recall_agent.mjs';
import { findClosestEquivalentsFromDocument } from './document_equivalents_agent.mjs';
import {
  pullWindowStickerByVin,
  listRecentWindowStickers,
  getWindowStickerPdfForVin,
  getStickerPullCredentials,
  updateStickerPullCredentials,
} from './window_sticker_service.mjs';
import {
  pullAutoCheckByVinOrStock,
  listRecentAutoCheckReports,
  getCachedAutoCheckReportForKey,
} from './autocheck_service.mjs';
import {
  searchThirdPartyDealershipForGuest,
  lookupThirdPartyVehicleByVinOrStock,
  fetchThirdPartyDealershipInventory,
} from './third_party_scraper.mjs';
import {
  preFilterCandidates,
  resolveMatchingTargetForStoredMatch,
} from './gemini_agent.mjs';
import {
  buildNaturalLanguageSearchPreviewChips,
  doesVehicleMatchResidualKeywords,
  extractUnmatchedQueryKeywords,
  parseNaturalLanguageCriteria,
} from './natural_language_parser.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WEB_BUILD_DIR = path.resolve(__dirname, '../flutter_app/build/web');
const PORT = Number(process.env.PORT || 8080);

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
};

function sendJson(res, status, payload) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization',
  });
  res.end(JSON.stringify(payload));
}

function readJsonBody(req, maxBytes = 2 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let raw = '';
    req.on('data', (chunk) => {
      raw += chunk;
      if (raw.length > maxBytes) {
        reject(new Error('Payload too large'));
      }
    });
    req.on('end', () => {
      if (!raw.trim()) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch (e) {
        reject(new Error('Invalid JSON payload'));
      }
    });
    req.on('error', reject);
  });
}

async function evaluateBackendMatchRecallWatch({
  guestRow,
  matchRow,
  isInitialPlacement = false,
  bearerToken = '',
} = {}) {
  const nowIso = new Date().toISOString();
  const guest = mapGuestRow(guestRow);
  const rawVin = String(matchRow?.vin || '')
    .toUpperCase()
    .replace(/[\s-]+/g, '')
    .trim();
  if (!/^[A-HJ-NPR-Z0-9]{17}$/.test(rawVin)) {
    throw new Error('Recall Watch requires a valid 17-character VIN on the vehicle listing.');
  }

  let checkRes = null;
  try {
    checkRes = await checkVinRecallsWithGemini(rawVin);
  } catch {}

  const addedAt = matchRow.recall_watch_added_at || nowIso;
  if (!checkRes) {
    db.prepare(
      `UPDATE matches
          SET is_on_recall_watch = 1,
              recall_watch_added_at = ?,
              recall_watch_updated_at = ?,
              recall_watch_status = 'pending_check',
              recall_watch_summary = 'On Recall Watch — Will check NHTSA recall status when online'
        WHERE id = ?`
    ).run(addedAt, nowIso, matchRow.id);
    const updated = db.prepare('SELECT * FROM matches WHERE id = ?').get(matchRow.id);
    return { match: mapMatchRow(updated), fixTriggered: false };
  }

  const recalls = Array.isArray(checkRes.recalls) ? checkRes.recalls : [];
  const isIncomplete = (r) =>
    r.completionStatus !== 'complete' &&
    r.completionStatus !== 'not_applicable' &&
    !/other\s+(?:engine|powertrain)/i.test(String(r.applicability || ''));
  const isNoRemedy = (r) =>
    r.completionStatus === 'incomplete_no_remedy' || r.remedyAvailable === false;

  const incompleteNow = recalls.filter(isIncomplete);
  const noRemedyNow = incompleteNow.filter(isNoRemedy);
  const prevStatus = String(matchRow.recall_watch_status || '').trim();
  let prevCampaigns = [];
  try {
    prevCampaigns = JSON.parse(matchRow.recall_watch_campaigns_json || '[]');
  } catch {}

  const fmtCampaigns = (list) =>
    list
      .slice(0, 3)
      .map((c) =>
        c.campaignNumber && c.oemRecallNumber
          ? `${c.campaignNumber} / OEM #${c.oemRecallNumber}`
          : c.campaignNumber || (c.oemRecallNumber ? `OEM #${c.oemRecallNumber}` : 'Open Recall')
      )
      .join(', ');

  let nextStatus = 'no_active_recall';
  let nextSummary =
    'No Active Recalls Currently Open — Checked Daily at 8:30 AM & 2:00 PM';
  let nextCampaigns = [];
  let triggerFix = false;
  let relevantCampaigns = [];
  let badge = '';

  if (noRemedyNow.length > 0) {
    badge = fmtCampaigns(noRemedyNow);
    nextStatus = 'watching_waiting_for_fix';
    nextSummary = `Active Recall (${badge}) — Waiting for Manufacturer Fix • Checked Daily at 8:30 AM & 2:00 PM`;
    nextCampaigns = incompleteNow.map((r) => r.campaignNumber).filter(Boolean);
  } else if (incompleteNow.length > 0) {
    badge = fmtCampaigns(incompleteNow);
    nextStatus = 'fix_available';
    nextSummary = `Recall Fix Available (${badge}) — Call Appointment Added to Calendar`;
    nextCampaigns = incompleteNow.map((r) => r.campaignNumber).filter(Boolean);
    relevantCampaigns = incompleteNow;
    triggerFix = !matchRow.recall_watch_fix_notified_at;
  } else if (!isInitialPlacement && prevStatus === 'watching_waiting_for_fix') {
    const matchedComp = recalls.filter((r) => prevCampaigns.includes(r.campaignNumber));
    badge = matchedComp.length > 0 ? fmtCampaigns(matchedComp) : prevCampaigns.join(', ') || 'Recall';
    nextStatus = 'fix_available';
    nextSummary = `Recall Fix Completed (${badge}) — Call Appointment Added to Calendar`;
    nextCampaigns = prevCampaigns;
    relevantCampaigns = matchedComp;
    triggerFix = !matchRow.recall_watch_fix_notified_at;
  }

  const notifiedAt = triggerFix
    ? nowIso
    : matchRow.recall_watch_fix_notified_at || null;

  db.prepare(
    `UPDATE matches
        SET is_on_recall_watch = 1,
            recall_watch_added_at = ?,
            recall_watch_updated_at = ?,
            recall_watch_status = ?,
            recall_watch_summary = ?,
            recall_watch_campaigns_json = ?,
            recall_watch_last_checked_at = ?,
            recall_watch_fix_notified_at = ?
      WHERE id = ?`
  ).run(
    addedAt,
    nowIso,
    nextStatus,
    nextSummary,
    JSON.stringify(nextCampaigns),
    nowIso,
    notifiedAt,
    matchRow.id
  );

  const updatedRow = db.prepare('SELECT * FROM matches WHERE id = ?').get(matchRow.id);
  const mappedMatch = mapMatchRow(updatedRow);

  if (triggerFix) {
    const modelLabel =
      [mappedMatch.make, mappedMatch.model].filter(Boolean).join(' ').trim() ||
      mappedMatch.title ||
      'Vehicle';
    const message = `${guest.name || 'Client'} - Recall Fix Available - ${modelLabel}`;
    const subtitle = `Recall fix available for ${mappedMatch.title || modelLabel}${badge ? ` (${badge})` : ''} • Call ${guest.name || 'Client'}`;

    db.prepare(
      `INSERT OR REPLACE INTO match_notifications (
         id, guest_id, guest_name, vin, vehicle_model, message, alert_type, subtitle, location, price, created_at, read
       ) VALUES (?, ?, ?, ?, ?, ?, 'recall_fix_available', ?, ?, ?, ?, 0)`
    ).run(
      `notif-recall-fix-${guest.id}-${rawVin}`,
      guest.id,
      guest.name,
      rawVin,
      modelLabel,
      message,
      subtitle,
      mappedMatch.location || 'Preston Automotive Group',
      mappedMatch.price ?? null,
      nowIso
    );

    await scheduleRecallFixGuestCallEvent({
      guest,
      vehicle: mappedMatch,
      recallSummary: nextSummary,
      recallCampaigns: relevantCampaigns,
      accessToken: bearerToken,
    });
  }

  return { match: mappedMatch, fixTriggered: triggerFix };
}

async function evaluateAllActiveBackendRecallWatches({
  scopedGuestId = '',
  force = false,
  bearerToken = '',
} = {}) {
  const rows = scopedGuestId
    ? db
        .prepare(
          `SELECT * FROM matches
            WHERE guest_id = ? AND COALESCE(is_on_recall_watch, 0) = 1
              AND COALESCE(recall_watch_fix_notified_at, '') = ''`
        )
        .all(scopedGuestId)
    : db
        .prepare(
          `SELECT * FROM matches
            WHERE COALESCE(is_on_recall_watch, 0) = 1
              AND COALESCE(recall_watch_fix_notified_at, '') = ''`
        )
        .all();

  let fixesTriggered = 0;
  const nowMs = Date.now();
  for (const row of rows) {
    if (!force && row.recall_watch_last_checked_at) {
      const lastMs = Date.parse(row.recall_watch_last_checked_at);
      if (Number.isFinite(lastMs) && nowMs - lastMs < 10 * 60_000) continue;
    }
    const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(row.guest_id);
    if (!guestRow) continue;
    const evalRes = await evaluateBackendMatchRecallWatch({
      guestRow,
      matchRow: row,
      isInitialPlacement:
        !row.recall_watch_status || row.recall_watch_status === 'pending_check',
      bearerToken,
    });
    if (evalRes.fixTriggered) fixesTriggered++;
  }
  if (fixesTriggered > 0) {
    scheduleAutoSaveToGoogleDrive(bearerToken);
  }
  return fixesTriggered;
}

function buildNormalizedVehicleTarget(rawSpec, fallbackId, createdAtIso) {
  const features = Array.isArray(rawSpec.features)
    ? rawSpec.features.map((f) => String(f).trim()).filter(Boolean)
    : [];
  const normalized = normalizeGuestSpecs({
    make: (rawSpec.make || '').trim(),
    model: (rawSpec.model || '').trim(),
    trim: (rawSpec.trim || '').trim(),
    doors: (rawSpec.doors || '').trim(),
    bedLength: (rawSpec.bedLength || '').trim(),
    cabStyle: (rawSpec.cabStyle || '').trim(),
    engineSpec: (rawSpec.engineSpec || '').trim(),
    condition: rawSpec.condition || 'Any',
    vehicleType: rawSpec.vehicleType || 'Any',
    drivetrain: rawSpec.drivetrain || 'Any',
    transmission: rawSpec.transmission || 'Any',
    minYear: rawSpec.minYear ? Number(rawSpec.minYear) : null,
    maxYear: rawSpec.maxYear ? Number(rawSpec.maxYear) : null,
    minPrice: rawSpec.minPrice ? Number(rawSpec.minPrice) : null,
    maxPrice: rawSpec.maxPrice ? Number(rawSpec.maxPrice) : null,
    maxMileage: rawSpec.maxMileage ? Number(rawSpec.maxMileage) : null,
    exteriorColor: (rawSpec.exteriorColor || '').trim(),
    notes: (rawSpec.notes || '').trim(),
    features,
  });

  const cleanSpecific = String(rawSpec.specificVinOrStock || '')
    .replace(/^\s*(?:vin|stock(?:\s*(?:no\.?|number|#))?)\s*[:#-]?\s*/i, '')
    .trim()
    .toUpperCase()
    .replace(/^#+/, '')
    .trim();

  return {
    id: String(rawSpec.id || fallbackId),
    condition: normalized.condition || 'Any',
    vehicleType: normalized.vehicleType || 'Any',
    minYear: normalized.minYear ?? null,
    maxYear: normalized.maxYear ?? null,
    make: normalized.make || '',
    model: normalized.model || '',
    trim: normalized.trim || '',
    doors: normalized.doors || '',
    bedLength: normalized.bedLength || '',
    cabStyle: normalized.cabStyle || '',
    engineSpec: normalized.engineSpec || '',
    minPrice: normalized.minPrice ?? null,
    maxPrice: normalized.maxPrice ?? null,
    maxMileage: normalized.maxMileage ?? null,
    drivetrain: normalized.drivetrain || 'Any',
    transmission: normalized.transmission || 'Any',
    exteriorColor: normalized.exteriorColor || '',
    features,
    notes: (rawSpec.notes || '').trim(),
    ...(cleanSpecific ? { specificVinOrStock: cleanSpecific } : {}),
    createdAt: String(rawSpec.createdAt || createdAtIso),
    criteriaUpdatedAt: rawSpec.criteriaUpdatedAt ? String(rawSpec.criteriaUpdatedAt) : null,
  };
}

async function seedInitialGuestsIfEmpty() {
  const existingCount = db.prepare('SELECT COUNT(*) AS c FROM guests').get()?.c || 0;
  if (existingCount > 0) return;

  console.log('[Seed] Initializing sample Preston Automotive Group guests and fetching live matches...');
  const insertStmt = db.prepare(`
    INSERT INTO guests (
      id, name, phone, email, condition, min_year, max_year, make, model, trim,
      max_price, max_mileage, drivetrain, exterior_color, features_json, notes,
      active, created_at
    ) VALUES (
      @id, @name, @phone, @email, @condition, @min_year, @max_year, @make, @model, @trim,
      @max_price, @max_mileage, @drivetrain, @exterior_color, @features_json, @notes,
      1, @created_at
    )
  `);

  const now = Date.now();
  const sampleGuests = [
    {
      id: 'guest-rhonda-vanvorst',
      name: 'Rhonda Vanvorst',
      phone: '(302) 555-0148',
      email: 'rhonda.v@example.com',
      condition: 'Pre-Owned',
      min_year: 2020,
      max_year: 2024,
      make: 'Lincoln',
      model: 'Nautilus',
      trim: 'Reserve',
      max_price: 30000,
      max_mileage: 95000,
      drivetrain: 'AWD',
      exterior_color: '',
      features_json: JSON.stringify([
        'Leather Seats',
        'Navigation System',
        'Apple CarPlay',
        'Blind Spot Monitor',
        'Sunroof/Moonroof',
      ]),
      notes: 'Looking for a clean Pre-Owned or CPO Lincoln Nautilus Reserve with AWD, panoramic Vista Roof, and Co-Pilot360 safety features under $30,000.',
      created_at: new Date(now - 7200 * 1000).toISOString(),
    },
    {
      id: 'guest-devon-brooks',
      name: 'Devon Brooks',
      phone: '(410) 555-0192',
      email: 'dbrooks@example.com',
      condition: 'New',
      min_year: 2025,
      max_year: 2027,
      make: 'Ford',
      model: 'Bronco Sport',
      trim: 'Big Bend',
      max_price: 33000,
      max_mileage: null,
      drivetrain: '4WD',
      exterior_color: '',
      features_json: JSON.stringify([
        '4WD/AWD',
        'Apple CarPlay',
        'Android Auto',
        'Blind Spot Monitor',
        'Lane Keep Assist',
      ]),
      notes: 'Targeting a New Ford Bronco Sport Big Bend 4x4 with SYNC 4, heated seats or convenience package under $33,000.',
      created_at: new Date(now - 3600 * 1000).toISOString(),
    },
    {
      id: 'guest-marcus-vance',
      name: 'Marcus Vance',
      phone: '(410) 555-0177',
      email: 'mvance.fleet@example.com',
      condition: 'New',
      min_year: 2026,
      max_year: 2027,
      make: 'Ford',
      model: 'F-250',
      trim: 'XL',
      max_price: 60000,
      max_mileage: null,
      drivetrain: '4WD',
      exterior_color: 'White',
      features_json: JSON.stringify([
        '4WD',
        'Bluetooth',
        'Tow Hitch',
        'Backup Camera',
      ]),
      notes: 'SuperCab (X2B) 4WD work truck, 7.3L V8 gas preferred, Oxford White exterior.',
      created_at: new Date(now - 1200 * 1000).toISOString(),
    },
  ];

  for (const g of sampleGuests) {
    insertStmt.run(g);
  }

  // Kick off live prestonmotor.com initial search in background so startup is instant
  runSearchForAllActiveGuests('Initial Seed Search', null, {
    isInitialSearch: true,
    isSeedSearch: true,
  }).catch((err) => console.error('[Seed] Initial live search error:', err.message));
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization',
    });
    return res.end();
  }

  const parsedUrl = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;
  const authHeader = req.headers.authorization || '';
  const bearerToken = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';

  try {
    // Health & Scheduler Status
    if (pathname === '/api/status' && req.method === 'GET') {
      const totalGuests = db.prepare('SELECT COUNT(*) AS c FROM guests').get()?.c || 0;
      const totalMatches = db.prepare('SELECT COUNT(*) AS c FROM matches').get()?.c || 0;
      const driveStatus = await getDriveSyncStatus();
      return sendJson(res, 200, {
        ok: true,
        totalGuests,
        totalMatches,
        driveSync: driveStatus,
        ...getScheduleStatus(),
      });
    }

    if (pathname === '/oauth_config.json' && req.method === 'GET') {
      return sendJson(res, 200, {
        webClientId: getEffectiveWebOAuthClientId(),
        authorizedJavaScriptOrigins: [
          'https://sending2obi-888.github.io',
          'http://localhost:8080',
        ],
        publicWebAppUrl: 'https://sending2obi-888.github.io/preston-guest-scout/',
      });
    }

    // Google Drive Cloud Sync endpoints (queried every time app is opened + manual sync)
    if (pathname === '/api/drive-sync/status' && req.method === 'GET') {
      const status = await getDriveSyncStatus();
      return sendJson(res, 200, { ok: true, ...status });
    }

    if (pathname === '/api/drive-sync/sync' && req.method === 'POST') {
      const body = await readJsonBody(req);
      if (body.clientSnapshot && typeof body.clientSnapshot === 'object') {
        mergeRemoteSnapshotIntoLocal(body.clientSnapshot);
      }
      const token = bearerToken || (body.accessToken || '').trim();
      if (token) {
        setSetting('calendar_oauth_access_token', token);
        setSetting('calendar_permission_granted', '1');
        setSetting('calendar_permission_permanent', '1');
        setSetting('calendar_prompt_dismissed', '1');
      }
      const syncRes = await queryAndSyncWithGoogleDrive({
        bearerToken: token,
        pushAfterMerge: body.pushAfterMerge !== false,
        deviceLabel: body.deviceLabel || 'Preston Guest Scout Web',
      });
      const rows = db.prepare('SELECT * FROM guests ORDER BY created_at DESC').all();
      return sendJson(res, 200, {
        ...syncRes,
        guests: rows.map(mapGuestRow),
        snapshot: body.includeSnapshot ? exportLocalSnapshot('Preston Guest Scout Server') : undefined,
      });
    }

    // Settings GET / PUT (Gemini API key, model, timezone, Google OAuth Client ID)
    if (pathname === '/api/settings' && req.method === 'GET') {
      const rawKey = getSetting('gemini_api_key');
      return sendJson(res, 200, {
        geminiConfigured: Boolean(rawKey),
        geminiKeyMasked: rawKey
          ? `${rawKey.slice(0, 4)}••••••••${rawKey.slice(-4)}`
          : '',
        geminiModel: getSetting('gemini_model') || 'gemini-2.5-flash',
        timezone: getSetting('timezone') || 'America/New_York',
        googleOAuthClientId: getEffectiveWebOAuthClientId(),
        morningSlot: '07:30',
        afternoonSlot: '14:00',
      });
    }

    if (pathname === '/api/settings' && (req.method === 'PUT' || req.method === 'POST')) {
      const body = await readJsonBody(req);
      if (typeof body.geminiApiKey === 'string') {
        setSetting('gemini_api_key', body.geminiApiKey.trim());
      }
      if (typeof body.geminiModel === 'string' && body.geminiModel.trim()) {
        setSetting('gemini_model', body.geminiModel.trim());
      }
      if (typeof body.timezone === 'string' && body.timezone.trim()) {
        setSetting('timezone', body.timezone.trim());
      }
      if (typeof body.googleOAuthClientId === 'string') {
        setSetting(
          'google_oauth_client_id',
          extractWebClientIdFromAny(body.googleOAuthClientId)
        );
      }
      scheduleAutoSaveToGoogleDrive(bearerToken);
      return sendJson(res, 200, {
        ok: true,
        geminiConfigured: Boolean(getSetting('gemini_api_key')),
        googleOAuthClientId: getEffectiveWebOAuthClientId(),
      });
    }

    // Backups endpoints (Last 5 rolling backups + conflict detection + Overwrite/Duplicate restore)
    if (pathname === '/api/backups' && req.method === 'GET') {
      const backups = listServerBackups();
      return sendJson(res, 200, { ok: true, backups });
    }

    if (pathname === '/api/backups' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const created = recordServerBackup({
        label: String(body.label || 'Manual Backup').trim() || 'Manual Backup',
        deviceLabel: String(body.deviceLabel || 'Preston Guest Scout Web'),
        force: true,
      });
      scheduleAutoSaveToGoogleDrive(bearerToken);
      return sendJson(res, 201, {
        ok: true,
        backup: created,
        backups: listServerBackups(),
      });
    }

    const backupRouteMatch = pathname.match(/^\/api\/backups\/([^/]+)\/([^/]+)$/);
    if (backupRouteMatch) {
      const backupId = decodeURIComponent(backupRouteMatch[1]);
      const action = backupRouteMatch[2];

      if (action === 'check-conflicts' && req.method === 'GET') {
        const preview = inspectServerBackupConflicts(backupId);
        return sendJson(res, 200, { ok: true, ...preview });
      }

      if (action === 'restore' && req.method === 'POST') {
        const body = await readJsonBody(req);
        try {
          const result = restoreServerBackup(backupId, {
            resolution: body.resolution || null,
          });
          scheduleAutoSaveToGoogleDrive(bearerToken);
          return sendJson(res, 200, {
            ok: true,
            result,
            backups: listServerBackups(),
          });
        } catch (err) {
          if (err.code === 'CONFLICT_RESOLUTION_REQUIRED') {
            const preview = inspectServerBackupConflicts(backupId);
            return sendJson(res, 409, {
              error: err.message,
              code: err.code,
              ...preview,
            });
          }
          throw err;
        }
      }
    }

    // Launcher Widget endpoint: strictly returns ONLY the last 10 guests input
    if (pathname === '/api/widget/recent-guests' && req.method === 'GET') {
      const rows = db
        .prepare('SELECT * FROM guests ORDER BY created_at DESC LIMIT 10')
        .all();
      const guests = rows.map(mapGuestRow);
      return sendJson(res, 200, {
        limit: 10,
        count: guests.length,
        guests: guests.map((g) => ({
          id: g.id,
          name: g.name,
          targetSummary: (g.vehicleTargets || [])
            .map(formatVehicleTargetLabel)
            .join(' + '),
          matchCount: g.matchCount,
          createdAt: g.createdAt,
        })),
      });
    }

    // List ALL guests (Unlimited guest inputs)
    if (pathname === '/api/guests' && req.method === 'GET') {
      reconcileWebsiteMatches().catch(() => {});
      const rows = db
        .prepare('SELECT * FROM guests ORDER BY created_at DESC')
        .all();
      return sendJson(res, 200, {
        guests: rows.map(mapGuestRow),
      });
    }

    // List ALL guests bundled with their current matches (for Read-Only Share Link generation)
    if (pathname === '/api/guests/with-matches' && req.method === 'GET') {
      const guestRows = db
        .prepare('SELECT * FROM guests ORDER BY created_at DESC')
        .all();
      const matchStmt = db.prepare(
        'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, price ASC'
      );
      const items = guestRows.map((gRow) => {
        const guest = mapGuestRow(gRow);
        const matches = matchStmt.all(guest.id).map(mapMatchRow);
        return { guest, matches };
      });
      return sendJson(res, 200, { ok: true, items });
    }

    // Create new guest + trigger initial Gemini Agent search on prestonmotor.com + auto-save to Drive
    if (pathname === '/api/guests' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const name = (body.name || '').trim();
      if (!name) {
        return sendJson(res, 400, { error: 'Guest name is required.' });
      }

      const id = crypto.randomUUID();
      const nowIso = new Date().toISOString();

      let vehicleTargets = [];
      const associatedVehicles = Array.isArray(body.associatedVehicles)
        ? body.associatedVehicles.filter((v) => v && typeof v === 'object')
        : [];
      const cleanTypedSpecific = String(body.specificVinOrStock || '')
        .replace(/^\s*(?:vin|stock(?:\s*(?:no\.?|number|#))?)\s*[:#-]?\s*/i, '')
        .trim()
        .toUpperCase()
        .replace(/^#+/, '')
        .trim();
      const cleanTypedAlnum = cleanTypedSpecific.replace(/[^A-Z0-9]/g, '');

      if (Array.isArray(body.vehicleTargets) && body.vehicleTargets.length > 0) {
        vehicleTargets = body.vehicleTargets.map((vt, idx) =>
          buildNormalizedVehicleTarget(vt, `${id}-vt-${idx + 1}`, nowIso)
        );
      } else {
        const baseTarget = buildNormalizedVehicleTarget(
          { ...body, specificVinOrStock: '' },
          `${id}-primary`,
          nowIso
        );
        const hasGeneralCriteria = Boolean(
          baseTarget.make ||
            baseTarget.model ||
            baseTarget.trim ||
            baseTarget.doors ||
            baseTarget.bedLength ||
            baseTarget.exteriorColor ||
            baseTarget.minPrice ||
            baseTarget.maxPrice ||
            baseTarget.minYear ||
            baseTarget.maxYear ||
            baseTarget.maxMileage ||
            baseTarget.notes ||
            (baseTarget.features && baseTarget.features.length > 0) ||
            baseTarget.condition !== 'Any' ||
            baseTarget.vehicleType !== 'Any' ||
            baseTarget.drivetrain !== 'Any' ||
            baseTarget.transmission !== 'Any'
        );

        const specificTargetTokens = [];
        const seenAlnums = new Set();
        let typedMatchesChosenVehicle = false;

        for (const v of associatedVehicles) {
          const cleanVin = String(v.vin || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
          const cleanStock = String(v.stockNumber || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
          const matchesTyped =
            cleanTypedAlnum &&
            ((cleanVin && cleanVin === cleanTypedAlnum) ||
              (cleanStock && cleanStock === cleanTypedAlnum) ||
              (cleanTypedAlnum.length >= 6 &&
                cleanTypedAlnum.length < 17 &&
                cleanVin.length === 17 &&
                cleanVin.endsWith(cleanTypedAlnum)));
          if (matchesTyped) {
            typedMatchesChosenVehicle = true;
            const exactOnTyped =
              cleanTypedAlnum === cleanVin || cleanTypedAlnum === cleanStock;
            const resolvedToken = exactOnTyped
              ? cleanTypedSpecific
              : String(v.stockNumber || v.vin || '').trim().toUpperCase().replace(/^#+/, '');
            const resolvedAlnum = resolvedToken.replace(/[^A-Z0-9]/g, '');
            if (resolvedAlnum && !seenAlnums.has(resolvedAlnum)) {
              seenAlnums.add(resolvedAlnum);
              specificTargetTokens.push(resolvedToken);
            }
            continue;
          }
          const preferred = String(v.stockNumber || v.vin || '')
            .trim()
            .toUpperCase()
            .replace(/^#+/, '');
          const alnum = preferred.replace(/[^A-Z0-9]/g, '');
          if (alnum && !seenAlnums.has(alnum)) {
            seenAlnums.add(alnum);
            specificTargetTokens.push(preferred);
          }
        }

        if (
          cleanTypedAlnum &&
          !typedMatchesChosenVehicle &&
          !seenAlnums.has(cleanTypedAlnum)
        ) {
          seenAlnums.add(cleanTypedAlnum);
          specificTargetTokens.push(cleanTypedSpecific);
        }

        if (hasGeneralCriteria || specificTargetTokens.length === 0) {
          vehicleTargets.push(baseTarget);
          specificTargetTokens.forEach((tok, idx) => {
            vehicleTargets.push(
              buildNormalizedVehicleTarget(
                { specificVinOrStock: tok },
                `${id}-specific-${idx + 1}`,
                nowIso
              )
            );
          });
        } else {
          specificTargetTokens.forEach((tok, idx) => {
            vehicleTargets.push(
              buildNormalizedVehicleTarget(
                { specificVinOrStock: tok },
                idx === 0 ? `${id}-primary` : `${id}-specific-${idx + 1}`,
                nowIso
              )
            );
          });
        }
      }
      const primary = vehicleTargets[0];

      db.prepare(`
        INSERT INTO guests (
          id, name, phone, email, condition, vehicle_type, min_year, max_year, make, model, trim,
          min_price, max_price, max_mileage, drivetrain, transmission, exterior_color, features_json, notes,
          vehicle_targets_json, active, created_at, updated_at
        ) VALUES (
          @id, @name, @phone, @email, @condition, @vehicle_type, @min_year, @max_year, @make, @model, @trim,
          @min_price, @max_price, @max_mileage, @drivetrain, @transmission, @exterior_color, @features_json, @notes,
          @vehicle_targets_json, 1, @created_at, @updated_at
        )
      `).run({
        id,
        name,
        phone: (body.phone || '').trim(),
        email: (body.email || '').trim(),
        condition: primary.condition || 'Any',
        vehicle_type: primary.vehicleType || 'Any',
        min_year: primary.minYear,
        max_year: primary.maxYear,
        make: primary.make || '',
        model: primary.model || '',
        trim: primary.trim || '',
        min_price: primary.minPrice,
        max_price: primary.maxPrice,
        max_mileage: primary.maxMileage,
        drivetrain: primary.drivetrain || 'Any',
        transmission: primary.transmission || 'Any',
        exterior_color: primary.exteriorColor || '',
        features_json: JSON.stringify(primary.features || []),
        notes: primary.notes || '',
        vehicle_targets_json: JSON.stringify(vehicleTargets),
        created_at: nowIso,
        updated_at: nowIso,
      });

      let searchResult = null;
      if (body.runImmediateSearch !== false) {
        try {
          searchResult = await runSearchForGuest(id, 'Initial Intake Search', {
            isInitialSearch: true,
            isSeedSearch: false,
            calendarAccessToken: bearerToken,
          });
        } catch (err) {
          searchResult = { error: err.message };
        }
      }

      // Attach any chosen specific vehicles + mark any specificVinOrStock target matches as Selected Candidates
      const specificTargetIdSet = new Set(
        vehicleTargets
          .filter((t) => String(t.specificVinOrStock || '').trim())
          .map((t) => t.id)
      );
      if (specificTargetIdSet.size > 0) {
        const markSpecificStmt = db.prepare(
          `UPDATE matches
           SET is_selected_candidate = 1,
               is_manually_linked = 1,
               selected_at = COALESCE(selected_at, ?),
               selected_updated_at = ?
           WHERE guest_id = ? AND target_id = ?`
        );
        for (const tid of specificTargetIdSet) {
          markSpecificStmt.run(nowIso, nowIso, id, tid);
        }
      }

      if (associatedVehicles.length > 0) {
        const upsertAssocStmt = db.prepare(
          `INSERT INTO matches (
             id, guest_id, vin, stock_number, title, year, make, model, trim, condition,
             price, msrp, dealer_fee, location, mileage, drivetrain, transmission, engine,
             doors, bed_length, body_style, comments_summary,
             exterior_color, interior_color, photo_url, listing_url,
             matched_features_json, all_highlights_json, agent_summary, match_score,
             found_at, search_slot, last_seen_at, target_id, target_label,
             is_selected_candidate, selected_at, selected_updated_at,
             is_third_party_candidate, is_manually_linked, source_website
           ) VALUES (
             ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?, ?,
             1, ?, ?,
             ?, 1, ?
           )
           ON CONFLICT(guest_id, vin) DO UPDATE SET
             price = COALESCE(excluded.price, matches.price),
             msrp = COALESCE(excluded.msrp, matches.msrp),
             location = CASE WHEN excluded.location != '' THEN excluded.location ELSE matches.location END,
             photo_url = CASE WHEN excluded.photo_url != '' THEN excluded.photo_url ELSE matches.photo_url END,
             listing_url = CASE WHEN excluded.listing_url != '' THEN excluded.listing_url ELSE matches.listing_url END,
             last_seen_at = excluded.last_seen_at,
             is_selected_candidate = 1,
             selected_at = COALESCE(matches.selected_at, excluded.selected_at),
             selected_updated_at = excluded.selected_updated_at,
             is_manually_linked = 1`
        );
        for (const v of associatedVehicles) {
          const rawVin = String(v.vin || '').trim();
          const stockNumber = String(v.stockNumber || '').trim();
          const effectiveVin = rawVin || (stockNumber ? `STOCK-${stockNumber.toUpperCase()}` : '');
          if (!effectiveVin) continue;
          const matchingSpecificTarget = vehicleTargets.find((t) => {
            const tok = String(t.specificVinOrStock || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
            if (!tok) return false;
            const cVin = rawVin.toUpperCase().replace(/[^A-Z0-9]/g, '');
            const cStock = stockNumber.toUpperCase().replace(/[^A-Z0-9]/g, '');
            return cVin === tok || cStock === tok || (tok.length >= 6 && cVin.length === 17 && cVin.endsWith(tok));
          });
          const resolvedTarget = matchingSpecificTarget || primary;
          upsertAssocStmt.run(
            crypto.randomUUID(),
            id,
            effectiveVin,
            stockNumber,
            String(v.title || effectiveVin),
            v.year != null ? Number(v.year) : null,
            String(v.make || ''),
            String(v.model || ''),
            String(v.trim || ''),
            String(v.condition || ''),
            v.price != null ? Number(v.price) : null,
            v.msrp != null ? Number(v.msrp) : null,
            v.dealerFee != null ? Number(v.dealerFee) : null,
            String(v.location || 'Preston Automotive Group'),
            Number(v.mileage || 0),
            String(v.drivetrain || ''),
            String(v.transmission || ''),
            String(v.engine || ''),
            String(v.doors || ''),
            String(v.bedLength || ''),
            String(v.bodyStyle || ''),
            String(v.commentsSummary || ''),
            String(v.exteriorColor || ''),
            String(v.interiorColor || ''),
            String(v.photoUrl || ''),
            String(v.listingUrl || 'https://www.prestonmotor.com'),
            JSON.stringify(Array.isArray(v.matchedFeatures) ? v.matchedFeatures : []),
            JSON.stringify(Array.isArray(v.allHighlights) ? v.allHighlights : []),
            String(v.agentSummary || `Specific vehicle associated with ${name} on Quick Guest Intake.`),
            Number(v.matchScore || 100),
            nowIso,
            'Associated on Guest Intake',
            nowIso,
            resolvedTarget.id,
            formatVehicleTargetLabel(resolvedTarget),
            nowIso,
            nowIso,
            v.isThirdPartyCandidate ? 1 : 0,
            String(v.sourceWebsite || '')
          );
        }
      }

      recordServerBackup({
        label: `Auto-Backup • Added ${name}`,
      });
      scheduleAutoSaveToGoogleDrive(bearerToken);

      const created = mapGuestRow(
        db.prepare('SELECT * FROM guests WHERE id = ?').get(id)
      );
      return sendJson(res, 201, { guest: created, searchResult });
    }

    // Match Notifications endpoints (for new matches found AFTER the initial search)
    if (pathname === '/api/notifications' && req.method === 'GET') {
      const rows = db
        .prepare(
          'SELECT * FROM match_notifications ORDER BY created_at DESC LIMIT 100'
        )
        .all();
      const notifications = rows.map(mapNotificationRow);
      const unreadCount = notifications.filter((n) => !n.read).length;
      return sendJson(res, 200, { ok: true, unreadCount, notifications });
    }

    if (pathname === '/api/notifications/mark-read' && req.method === 'POST') {
      db.prepare('UPDATE match_notifications SET read = 1 WHERE read = 0').run();
      return sendJson(res, 200, { ok: true });
    }

    if (pathname === '/api/notifications' && req.method === 'DELETE') {
      db.prepare('DELETE FROM match_notifications').run();
      return sendJson(res, 200, { ok: true });
    }

    // Calendar Permissions & Same-Day "Call Guest" Event endpoints
    if (pathname === '/api/calendar/status' && req.method === 'GET') {
      const status = await getCalendarStatus();
      return sendJson(res, 200, { ok: true, ...status });
    }

    if (pathname === '/api/calendar/permission' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const token = bearerToken || (body.accessToken || '').trim();
      const forceRevoke = body.forceRevoke === true;
      const alreadyPermanent = getSetting('calendar_permission_permanent') === '1';
      if (body.granted === true || body.keepActivePermanently === true || Boolean(token)) {
        setSetting('calendar_permission_granted', '1');
        setSetting('calendar_permission_permanent', '1');
        setSetting('calendar_prompt_dismissed', '1');
      } else if (body.granted === false && (forceRevoke || !alreadyPermanent)) {
        setSetting('calendar_permission_granted', '0');
        if (forceRevoke) {
          setSetting('calendar_permission_permanent', '0');
        }
      }
      if (body.dismissed === true) {
        setSetting('calendar_prompt_dismissed', '1');
      } else if (body.dismissed === false && forceRevoke && !alreadyPermanent) {
        setSetting('calendar_prompt_dismissed', '0');
      }
      if (token) {
        setSetting('calendar_oauth_access_token', token);
      }
      if (typeof body.providerMode === 'string') {
        setSetting('calendar_provider_mode', body.providerMode.trim());
      }
      const status = await getCalendarStatus();
      return sendJson(res, 200, { ok: true, ...status });
    }

    if (pathname === '/api/calendar/events' && req.method === 'DELETE') {
      db.prepare('DELETE FROM calendar_call_events').run();
      return sendJson(res, 200, { ok: true });
    }

    // Evaluate active Recall Watch vehicles and dispatch Recall Fix notifications + calendar call events
    if (pathname === '/api/recall-watch/evaluate' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const scopedGuestId = body?.guestId ? String(body.guestId).trim() : '';
      const force = body?.force === true;
      const rows = scopedGuestId
        ? db
            .prepare(
              `SELECT * FROM matches
                WHERE guest_id = ? AND COALESCE(is_on_recall_watch, 0) = 1
                  AND COALESCE(recall_watch_fix_notified_at, '') = ''`
            )
            .all(scopedGuestId)
        : db
            .prepare(
              `SELECT * FROM matches
                WHERE COALESCE(is_on_recall_watch, 0) = 1
                  AND COALESCE(recall_watch_fix_notified_at, '') = ''`
            )
            .all();

      let fixesTriggered = 0;
      const nowMs = Date.now();
      for (const row of rows) {
        if (!force && row.recall_watch_last_checked_at) {
          const lastMs = Date.parse(row.recall_watch_last_checked_at);
          if (Number.isFinite(lastMs) && nowMs - lastMs < 10 * 60_000) continue;
        }
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(row.guest_id);
        if (!guestRow) continue;
        const evalRes = await evaluateBackendMatchRecallWatch({
          guestRow,
          matchRow: row,
          isInitialPlacement:
            !row.recall_watch_status || row.recall_watch_status === 'pending_check',
          bearerToken,
        });
        if (evalRes.fixTriggered) fixesTriggered++;
      }
      if (fixesTriggered > 0) {
        scheduleAutoSaveToGoogleDrive(bearerToken);
      }
      return sendJson(res, 200, { ok: true, fixesTriggered });
    }

    // Trigger batch search across all active guests
    if (pathname === '/api/search-all' && req.method === 'POST') {
      const result = await runSearchForAllActiveGuests(
        'Manual All-Guests Search',
        null,
        { calendarAccessToken: bearerToken }
      );
      scheduleAutoSaveToGoogleDrive(bearerToken);
      return sendJson(res, 200, { ok: true, ...result });
    }

    // Verify all stored vehicle matches across all searches against live prestonmotor.com inventory
    if (pathname === '/api/guests/verify-website' && req.method === 'POST') {
      const body = await readJsonBody(req);
      const reconcileRes = await reconcileWebsiteMatches({
        force: Boolean(body.force),
      });
      const rows = db
        .prepare('SELECT * FROM guests ORDER BY created_at DESC')
        .all();
      return sendJson(res, 200, {
        ok: true,
        ...reconcileRes,
        guests: rows.map(mapGuestRow),
      });
    }

    // Single guest routes: /api/guests/:id, /api/guests/:id/matches, /api/guests/:id/search, /api/guests/:id/vehicles(/:targetId)
    const guestRouteMatch = pathname.match(
      /^\/api\/guests\/([^/]+)(?:\/([^/]+))?(?:\/([^/]+))?$/
    );
    if (guestRouteMatch) {
      const guestId = decodeURIComponent(guestRouteMatch[1]);
      const subResource = guestRouteMatch[2];
      const subId = guestRouteMatch[3] ? decodeURIComponent(guestRouteMatch[3]) : null;

      if (!subResource && req.method === 'GET') {
        const checkRow = db.prepare('SELECT id FROM guests WHERE id = ?').get(guestId);
        if (!checkRow) return sendJson(res, 404, { error: 'Guest not found' });
        pruneNonMatchingMatchesForGuest(guestId);
        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        return sendJson(res, 200, {
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      if (!subResource && req.method === 'DELETE') {
        const preRow = db.prepare('SELECT name FROM guests WHERE id = ?').get(guestId);
        if (preRow?.name) {
          recordServerBackup({
            label: `Auto-Backup • Before Deleting ${preRow.name}`,
          });
        }
        const deletedIso = new Date().toISOString();
        db.prepare(
          `INSERT INTO deleted_guests (id, deleted_at) VALUES (?, ?)
           ON CONFLICT(id) DO UPDATE SET deleted_at = excluded.deleted_at`
        ).run(guestId, deletedIso);
        db.prepare('DELETE FROM guests WHERE id = ?').run(guestId);
        scheduleAutoSaveToGoogleDrive(bearerToken);
        return sendJson(res, 200, { ok: true });
      }

      if (
        (!subResource && req.method === 'PATCH') ||
        (subResource === 'contact' &&
          !subId &&
          (req.method === 'PATCH' || req.method === 'PUT' || req.method === 'POST'))
      ) {
        const existing = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existing) return sendJson(res, 404, { error: 'Guest not found' });

        const body = await readJsonBody(req);
        const nowIso = new Date().toISOString();
        const hasContactEdit =
          typeof body.name === 'string' ||
          typeof body.phone === 'string' ||
          typeof body.email === 'string';

        const nextName =
          typeof body.name === 'string' ? body.name.trim() : existing.name;
        if (!nextName) {
          return sendJson(res, 400, { error: 'Client name cannot be empty.' });
        }
        const nextPhone =
          typeof body.phone === 'string' ? body.phone.trim() : existing.phone || '';
        const nextEmail =
          typeof body.email === 'string' ? body.email.trim() : existing.email || '';
        const nextActive =
          typeof body.active === 'boolean'
            ? body.active
              ? 1
              : 0
            : existing.active;

        db.exec('BEGIN IMMEDIATE');
        try {
          db.prepare(
            `UPDATE guests
                SET name = ?,
                    phone = ?,
                    email = ?,
                    active = ?,
                    updated_at = ?
              WHERE id = ?`
          ).run(nextName, nextPhone, nextEmail, nextActive, nowIso, guestId);

          if (hasContactEdit) {
            if (nextName !== existing.name) {
              const notifRows = db
                .prepare('SELECT id, vehicle_model FROM match_notifications WHERE guest_id = ?')
                .all(guestId);
              const updNotifStmt = db.prepare(
                'UPDATE match_notifications SET guest_name = ?, message = ? WHERE id = ?'
              );
              for (const nr of notifRows) {
                const modelLbl = String(nr.vehicle_model || 'Vehicle').trim() || 'Vehicle';
                updNotifStmt.run(
                  nextName,
                  `${nextName} - Match Found - ${modelLbl}`,
                  nr.id
                );
              }
            }

            const calRows = db
              .prepare('SELECT id, title, description FROM calendar_call_events WHERE guest_id = ?')
              .all(guestId);
            const updCalStmt = db.prepare(
              'UPDATE calendar_call_events SET guest_name = ?, guest_phone = ?, title = ?, description = ? WHERE id = ?'
            );
            for (const cr of calRows) {
              const oldPrefix = `Call ${existing.name}`;
              const nextTitle = String(cr.title || '').startsWith(oldPrefix)
                ? `Call ${nextName}${String(cr.title).slice(oldPrefix.length)}`
                : cr.title;
              let nextDesc = String(cr.description || '');
              if (existing.name && nextName !== existing.name) {
                nextDesc = nextDesc.replace(
                  `Client: ${existing.name}`,
                  `Client: ${nextName}`
                );
              }
              updCalStmt.run(nextName, nextPhone, nextTitle, nextDesc, cr.id);
            }
          }

          db.exec('COMMIT');
        } catch (txErr) {
          try {
            db.exec('ROLLBACK');
          } catch {}
          throw txErr;
        }

        if (hasContactEdit) {
          recordServerBackup({
            label: `Auto-Backup • Updated Contact (${nextName})`,
          });
        }
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const updated = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        return sendJson(res, 200, { ok: true, guest: mapGuestRow(updated) });
      }

      if (subResource === 'matches' && !subId && req.method === 'GET') {
        const checkRow = db.prepare('SELECT id FROM guests WHERE id = ?').get(guestId);
        if (!checkRow) return sendJson(res, 404, { error: 'Guest not found' });
        pruneNonMatchingMatchesForGuest(guestId);
        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        return sendJson(res, 200, {
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      if (
        subResource === 'matches' &&
        subId &&
        (req.method === 'PATCH' || req.method === 'POST')
      ) {
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!guestRow) return sendJson(res, 404, { error: 'Guest not found' });

        const targetMatch = db
          .prepare('SELECT * FROM matches WHERE guest_id = ? AND (vin = ? OR id = ?)')
          .get(guestId, subId, subId);
        if (!targetMatch) {
          return sendJson(res, 404, { error: 'Vehicle match not found' });
        }

        const body = await readJsonBody(req);
        if (
          typeof body.recallWatch === 'boolean' ||
          typeof body.isOnRecallWatch === 'boolean'
        ) {
          const nextWatch =
            typeof body.recallWatch === 'boolean'
              ? body.recallWatch
              : body.isOnRecallWatch;
          const nowIso = new Date().toISOString();
          let returnedMatch;
          let fixTriggered = false;

          if (!nextWatch) {
            db.prepare(
              `UPDATE matches
                  SET is_on_recall_watch = 0,
                      recall_watch_added_at = NULL,
                      recall_watch_updated_at = ?,
                      recall_watch_status = '',
                      recall_watch_summary = '',
                      recall_watch_campaigns_json = '[]',
                      recall_watch_last_checked_at = NULL,
                      recall_watch_fix_notified_at = NULL
                WHERE id = ?`
            ).run(nowIso, targetMatch.id);
            returnedMatch = mapMatchRow(
              db.prepare('SELECT * FROM matches WHERE id = ?').get(targetMatch.id)
            );
          } else {
            try {
              db.prepare(
                `UPDATE matches
                    SET is_on_recall_watch = 1,
                        recall_watch_added_at = ?,
                        recall_watch_updated_at = ?,
                        recall_watch_fix_notified_at = NULL
                  WHERE id = ?`
              ).run(nowIso, nowIso, targetMatch.id);
              const freshMatch = db
                .prepare('SELECT * FROM matches WHERE id = ?')
                .get(targetMatch.id);
              const evalRes = await evaluateBackendMatchRecallWatch({
                guestRow,
                matchRow: freshMatch,
                isInitialPlacement: true,
                bearerToken,
              });
              returnedMatch = evalRes.match;
              fixTriggered = evalRes.fixTriggered;
            } catch (err) {
              return sendJson(res, 400, {
                error: err?.message || 'Could not enable Recall Watch for vehicle.',
              });
            }
          }

          db.prepare('UPDATE guests SET updated_at = ? WHERE id = ?').run(nowIso, guestId);
          recordServerBackup({
            label: nextWatch
              ? `Auto-Backup • Recall Watch ${targetMatch.title || targetMatch.vin}`
              : `Auto-Backup • Removed Recall Watch ${targetMatch.title || targetMatch.vin}`,
          });
          scheduleAutoSaveToGoogleDrive(bearerToken);

          const updatedGuestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
          const matchRows = db
            .prepare(
              'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
            )
            .all(guestId);

          return sendJson(res, 200, {
            ok: true,
            guest: mapGuestRow(updatedGuestRow),
            matches: matchRows.map(mapMatchRow),
            match: returnedMatch,
            fixTriggered,
          });
        }

        const nextSelected =
          typeof body.selected === 'boolean'
            ? body.selected
            : typeof body.isSelectedCandidate === 'boolean'
              ? body.isSelectedCandidate
              : !Boolean(targetMatch.is_selected_candidate);
        const nowIso = new Date().toISOString();

        const rawSourceWeb = String(targetMatch.source_website || '').trim();
        const isThirdParty =
          Boolean(targetMatch.is_third_party_candidate) ||
          (Boolean(rawSourceWeb) && !rawSourceWeb.toLowerCase().includes('prestonmotor.com'));
        const isManuallyLinked = Boolean(targetMatch.is_manually_linked);
        const guestMapped = mapGuestRow(guestRow);
        const wouldSatisfyAutomatedCriteria = Boolean(
          resolveMatchingTargetForStoredMatch(
            {
              ...mapMatchRow(targetMatch),
              isSelectedCandidate: false,
            },
            guestMapped
          )
        );

        let returnedMatch;
        if (!nextSelected && (isThirdParty || (isManuallyLinked && !wouldSatisfyAutomatedCriteria))) {
          db.prepare('DELETE FROM matches WHERE id = ?').run(targetMatch.id);
          returnedMatch = {
            ...mapMatchRow(targetMatch),
            isSelectedCandidate: false,
            selectedAt: null,
            selectedUpdatedAt: nowIso,
          };
        } else {
          db.prepare(
            `UPDATE matches
                SET is_selected_candidate = ?,
                    selected_at = ?,
                    selected_updated_at = ?
              WHERE id = ?`
          ).run(
            nextSelected ? 1 : 0,
            nextSelected ? nowIso : null,
            nowIso,
            targetMatch.id
          );
          const updatedMatchRow = db
            .prepare('SELECT * FROM matches WHERE id = ?')
            .get(targetMatch.id);
          returnedMatch = mapMatchRow(updatedMatchRow);
        }

        db.prepare('UPDATE guests SET updated_at = ? WHERE id = ?').run(nowIso, guestId);

        recordServerBackup({
          label: nextSelected
            ? `Auto-Backup • Selected ${targetMatch.title || targetMatch.vin}`
            : `Auto-Backup • Unselected ${targetMatch.title || targetMatch.vin}`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const updatedGuestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);

        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(updatedGuestRow),
          matches: matchRows.map(mapMatchRow),
          match: returnedMatch,
        });
      }

      if (subResource === 'link-vehicle' && !subId && req.method === 'POST') {
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!guestRow) return sendJson(res, 404, { error: 'Guest not found' });
        const body = await readJsonBody(req);
        const v = body.vehicle && typeof body.vehicle === 'object' ? body.vehicle : body;
        const vin = String(v.vin || '').trim();
        const stockNumber = String(v.stockNumber || '').trim();
        const effectiveVin =
          vin ||
          (stockNumber ? `STOCK-${stockNumber.toUpperCase()}` : `LINK-${crypto.randomUUID().slice(0, 8).toUpperCase()}`);
        const nowIso = new Date().toISOString();
        const guest = mapGuestRow(guestRow);
        const existing = db
          .prepare('SELECT * FROM matches WHERE guest_id = ? AND UPPER(TRIM(vin)) = ?')
          .get(guestId, effectiveVin.toUpperCase());
        const matchId = existing?.id || String(v.id || `match-${crypto.randomUUID()}`);

        const rawSourceWeb = String(v.sourceWebsite || '').trim();
        const isExternal =
          Boolean(v.isThirdPartyCandidate) ||
          (Boolean(rawSourceWeb) && !rawSourceWeb.toLowerCase().includes('prestonmotor.com'));
        const cleanSourceWeb = isExternal ? rawSourceWeb || String(v.listingUrl || '') : '';

        const tempMapped = {
          ...v,
          vin: effectiveVin,
          stockNumber,
          isManuallyLinked: false,
          isSelectedCandidate: false,
        };
        const naturalTarget = resolveMatchingTargetForStoredMatch(tempMapped, guest);
        const primaryTarget = (guest.vehicleTargets || [])[0] || null;
        const resolvedTargetId = String(
          existing?.target_id || naturalTarget?.id || primaryTarget?.id || ''
        );
        const resolvedTargetLabel = String(
          existing?.target_label ||
            (naturalTarget
              ? formatVehicleTargetLabel(naturalTarget)
              : 'Linked from Inventory Search')
        );

        db.prepare(
          `INSERT INTO matches (
             id, guest_id, vin, stock_number, title, year, make, model, trim, condition,
             price, msrp, dealer_fee, location, mileage, drivetrain, transmission, engine,
             doors, bed_length, body_style, comments_summary,
             exterior_color, interior_color, photo_url, listing_url,
             matched_features_json, all_highlights_json, agent_summary, match_score,
             found_at, search_slot, last_seen_at, target_id, target_label,
             is_selected_candidate, selected_at, selected_updated_at,
             is_third_party_candidate, is_manually_linked, source_website
           ) VALUES (
             ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?, ?,
             1, ?, ?,
             ?, 1, ?
           )
           ON CONFLICT(guest_id, vin) DO UPDATE SET
             price = COALESCE(excluded.price, matches.price),
             msrp = COALESCE(excluded.msrp, matches.msrp),
             location = CASE WHEN excluded.location != '' THEN excluded.location ELSE matches.location END,
             transmission = CASE WHEN excluded.transmission != '' THEN excluded.transmission ELSE matches.transmission END,
             photo_url = CASE WHEN excluded.photo_url != '' THEN excluded.photo_url ELSE matches.photo_url END,
             listing_url = CASE WHEN excluded.listing_url != '' THEN excluded.listing_url ELSE matches.listing_url END,
             last_seen_at = excluded.last_seen_at,
             is_selected_candidate = 1,
             selected_at = COALESCE(matches.selected_at, excluded.selected_at),
             selected_updated_at = excluded.selected_updated_at,
             is_third_party_candidate = MAX(COALESCE(matches.is_third_party_candidate, 0), excluded.is_third_party_candidate),
             is_manually_linked = 1,
             source_website = CASE WHEN excluded.source_website != '' THEN excluded.source_website ELSE matches.source_website END`
        ).run(
          matchId,
          guestId,
          existing?.vin || effectiveVin,
          stockNumber || String(existing?.stock_number || ''),
          String(v.title || existing?.title || effectiveVin),
          v.year != null ? Number(v.year) : existing?.year ?? null,
          String(v.make || existing?.make || ''),
          String(v.model || existing?.model || ''),
          String(v.trim || existing?.trim || ''),
          String(v.condition || existing?.condition || ''),
          v.price != null ? Number(v.price) : null,
          v.msrp != null ? Number(v.msrp) : null,
          v.dealerFee != null ? Number(v.dealerFee) : null,
          String(v.location || existing?.location || 'Preston Automotive Group'),
          Number(v.mileage ?? existing?.mileage ?? 0),
          String(v.drivetrain || existing?.drivetrain || ''),
          String(v.transmission || existing?.transmission || ''),
          String(v.engine || existing?.engine || ''),
          String(v.doors || existing?.doors || ''),
          String(v.bedLength || existing?.bed_length || ''),
          String(v.bodyStyle || existing?.body_style || ''),
          String(v.commentsSummary || existing?.comments_summary || ''),
          String(v.exteriorColor || existing?.exterior_color || ''),
          String(v.interiorColor || existing?.interior_color || ''),
          String(v.photoUrl || existing?.photo_url || ''),
          String(v.listingUrl || existing?.listing_url || 'https://www.prestonmotor.com'),
          JSON.stringify(Array.isArray(v.matchedFeatures) ? v.matchedFeatures : []),
          JSON.stringify(Array.isArray(v.allHighlights) ? v.allHighlights : []),
          String(v.agentSummary || `Manually linked to ${guest.name} from Simple Inventory Search.`),
          Number(v.matchScore || existing?.match_score || 96),
          existing?.found_at || String(v.foundAt || nowIso),
          String(v.searchSlot || 'Linked from Inventory Search'),
          nowIso,
          resolvedTargetId,
          resolvedTargetLabel,
          nowIso,
          nowIso,
          isExternal ? 1 : 0,
          cleanSourceWeb
        );

        if (!isExternal) {
          db.prepare('DELETE FROM delisted_website_vins WHERE vin = ?').run(
            effectiveVin.toUpperCase()
          );
        }

        const nextSeen = [...new Set([...(guest.seenMatchVins || []), effectiveVin])];
        db.prepare(
          'UPDATE guests SET seen_match_vins_json = ?, updated_at = ? WHERE id = ?'
        ).run(JSON.stringify(nextSeen), nowIso, guestId);

        recordServerBackup({
          label: `Auto-Backup • Linked Vehicle (${v.title || effectiveVin} -> ${guest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const updatedGuestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        const savedRow = db
          .prepare('SELECT * FROM matches WHERE id = ?')
          .get(matchId);

        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(updatedGuestRow),
          matches: matchRows.map(mapMatchRow),
          match: mapMatchRow(savedRow),
        });
      }

      if (subResource === 'third-party-search' && !subId && req.method === 'POST') {
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!guestRow) return sendJson(res, 404, { error: 'Guest not found' });
        const body = await readJsonBody(req);
        const guest = mapGuestRow(guestRow);
        const selRows = db
          .prepare(
            'SELECT vin FROM matches WHERE guest_id = ? AND is_selected_candidate = 1'
          )
          .all(guestId);
        const existingSelectedVins = new Set(
          selRows.map((r) => String(r.vin || '').trim().toUpperCase()).filter(Boolean)
        );
        try {
          const result = await searchThirdPartyDealershipForGuest({
            guest,
            rawWebsiteUrl: body.websiteUrl || '',
            existingSelectedVins,
          });
          return sendJson(res, 200, { ok: true, result });
        } catch (err) {
          return sendJson(res, Number(err.statusCode) || 502, {
            error: err.message || 'Unable to search dealership website.',
          });
        }
      }

      if (subResource === 'third-party-candidates' && !subId && req.method === 'POST') {
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!guestRow) return sendJson(res, 404, { error: 'Guest not found' });
        const body = await readJsonBody(req);
        const c = body.candidate && typeof body.candidate === 'object' ? body.candidate : body;
        const vin = String(c.vin || '').trim();
        if (!vin) {
          return sendJson(res, 400, { error: 'Candidate VIN is required.' });
        }
        const nowIso = new Date().toISOString();
        const existing = db
          .prepare('SELECT id, found_at FROM matches WHERE guest_id = ? AND vin = ?')
          .get(guestId, vin);
        const matchId = existing?.id || String(c.id || crypto.randomUUID());

        db.prepare(
          `INSERT INTO matches (
             id, guest_id, vin, stock_number, title, year, make, model, trim, condition,
             price, msrp, dealer_fee, location, mileage, drivetrain, transmission, engine,
             doors, bed_length, body_style, comments_summary,
             exterior_color, interior_color, photo_url, listing_url,
             matched_features_json, all_highlights_json, agent_summary, match_score,
             found_at, search_slot, last_seen_at, target_id, target_label,
             is_selected_candidate, selected_at, selected_updated_at,
             is_third_party_candidate, source_website
           ) VALUES (
             ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?, ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?,
             ?, ?, ?, ?, ?,
             1, ?, ?,
             1, ?
           )
           ON CONFLICT(guest_id, vin) DO UPDATE SET
             price = excluded.price,
             location = excluded.location,
             transmission = CASE WHEN excluded.transmission != '' THEN excluded.transmission ELSE matches.transmission END,
             photo_url = CASE WHEN excluded.photo_url != '' THEN excluded.photo_url ELSE matches.photo_url END,
             listing_url = CASE WHEN excluded.listing_url != '' THEN excluded.listing_url ELSE matches.listing_url END,
             last_seen_at = excluded.last_seen_at,
             is_selected_candidate = 1,
             selected_at = excluded.selected_at,
             selected_updated_at = excluded.selected_updated_at,
             is_third_party_candidate = 1,
             source_website = excluded.source_website`
        ).run(
          matchId,
          guestId,
          vin,
          String(c.stockNumber || ''),
          String(c.title || vin),
          c.year != null ? Number(c.year) : null,
          String(c.make || ''),
          String(c.model || ''),
          String(c.trim || ''),
          String(c.condition || ''),
          c.price != null ? Number(c.price) : null,
          c.msrp != null ? Number(c.msrp) : null,
          c.dealerFee != null ? Number(c.dealerFee) : null,
          String(c.location || 'External Dealership'),
          Number(c.mileage || 0),
          String(c.drivetrain || ''),
          String(c.transmission || ''),
          String(c.engine || ''),
          String(c.doors || ''),
          String(c.bedLength || ''),
          String(c.bodyStyle || ''),
          String(c.commentsSummary || ''),
          String(c.exteriorColor || ''),
          String(c.interiorColor || ''),
          String(c.photoUrl || ''),
          String(c.listingUrl || c.sourceWebsite || ''),
          JSON.stringify(Array.isArray(c.matchedFeatures) ? c.matchedFeatures : []),
          JSON.stringify(Array.isArray(c.allHighlights) ? c.allHighlights : []),
          String(c.agentSummary || ''),
          Number(c.matchScore || 85),
          existing?.found_at || String(c.foundAt || nowIso),
          String(c.searchSlot || 'Third-Party Search'),
          nowIso,
          String(c.targetId || ''),
          String(c.targetLabel || ''),
          nowIso,
          nowIso,
          String(c.sourceWebsite || c.listingUrl || '')
        );

        db.prepare('UPDATE guests SET updated_at = ? WHERE id = ?').run(nowIso, guestId);
        recordServerBackup({
          label: `Auto-Backup • Selected Third-Party Candidate (${c.title || vin})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const updatedGuestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        const savedRow = db
          .prepare('SELECT * FROM matches WHERE guest_id = ? AND vin = ?')
          .get(guestId, vin);

        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(updatedGuestRow),
          matches: matchRows.map(mapMatchRow),
          match: mapMatchRow(savedRow),
        });
      }

      if (subResource === 'third-party-cancel' && !subId && req.method === 'POST') {
        const guestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!guestRow) return sendJson(res, 404, { error: 'Guest not found' });
        const body = await readJsonBody(req);
        const addedVins = Array.isArray(body.addedVins) ? body.addedVins : [];
        if (addedVins.length > 0) {
          const delStmt = db.prepare(
            'DELETE FROM matches WHERE guest_id = ? AND COALESCE(is_third_party_candidate, 0) = 1 AND (UPPER(TRIM(vin)) = ? OR UPPER(TRIM(id)) = ?)'
          );
          for (const rawV of addedVins) {
            const clean = String(rawV || '').trim().toUpperCase();
            if (clean) delStmt.run(guestId, clean, clean);
          }
          db.prepare('UPDATE guests SET updated_at = ? WHERE id = ?').run(
            new Date().toISOString(),
            guestId
          );
          scheduleAutoSaveToGoogleDrive(bearerToken);
        }
        const updatedGuestRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(updatedGuestRow),
          matches: matchRows.map(mapMatchRow),
        });
      }

      if (subResource === 'verify-website' && !subId && req.method === 'POST') {
        const checkRow = db.prepare('SELECT id FROM guests WHERE id = ?').get(guestId);
        if (!checkRow) return sendJson(res, 404, { error: 'Guest not found' });
        const reconcileRes = await reconcileWebsiteMatches({
          guestId,
          force: true,
        });
        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        return sendJson(res, 200, {
          ok: true,
          ...reconcileRes,
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      if (subResource === 'search' && !subId && req.method === 'POST') {
        const result = await runSearchForGuest(guestId, 'On-Demand Gemini Search', {
          calendarAccessToken: bearerToken,
        });
        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);
        return sendJson(res, 200, {
          ok: true,
          result,
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      // Add an additional vehicle criteria target to an existing guest & immediately search prestonmotor.com
      if (subResource === 'vehicles' && !subId && req.method === 'POST') {
        const existingRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existingRow) return sendJson(res, 404, { error: 'Guest not found' });

        const body = await readJsonBody(req);
        const nowIso = new Date().toISOString();
        const currentGuest = mapGuestRow(existingRow);
        const newTarget = buildNormalizedVehicleTarget(
          body,
          `vt-${crypto.randomUUID()}`,
          nowIso
        );

        const hasAnyCriteria = Boolean(
          newTarget.specificVinOrStock ||
            newTarget.make ||
            newTarget.model ||
            newTarget.trim ||
            newTarget.doors ||
            newTarget.bedLength ||
            newTarget.exteriorColor ||
            newTarget.minPrice ||
            newTarget.maxPrice ||
            newTarget.minYear ||
            newTarget.maxYear ||
            newTarget.notes ||
            (newTarget.features && newTarget.features.length > 0) ||
            newTarget.condition !== 'Any' ||
            newTarget.vehicleType !== 'Any' ||
            newTarget.drivetrain !== 'Any' ||
            newTarget.transmission !== 'Any'
        );
        if (!hasAnyCriteria) {
          return sendJson(res, 400, {
            error: 'Please enter at least a specific VIN/Stock #, make, model, vehicle type, budget, color, or requirement for the vehicle.',
          });
        }

        // Backfill target_id/target_label on legacy single-vehicle matches before adding 2nd vehicle
        if ((currentGuest.vehicleTargets || []).length === 1) {
          const primaryTarget = currentGuest.vehicleTargets[0];
          db.prepare(
            `UPDATE matches
             SET target_id = ?, target_label = ?
             WHERE guest_id = ? AND (target_id IS NULL OR target_id = '')`
          ).run(
            primaryTarget.id,
            formatVehicleTargetLabel(primaryTarget),
            guestId
          );
        }

        const updatedTargets = [...(currentGuest.vehicleTargets || []), newTarget];
        db.prepare(
          `UPDATE guests
           SET vehicle_targets_json = ?, updated_at = ?
           WHERE id = ?`
        ).run(JSON.stringify(updatedTargets), nowIso, guestId);

        let result = null;
        if (body.runImmediateSearch !== false) {
          result = await runSearchForGuest(
            guestId,
            `Added Vehicle Search (${formatVehicleTargetLabel(newTarget)})`,
            {
              onlyTargetId: newTarget.id,
              isInitialSearch: true,
              isSeedSearch: false,
              calendarAccessToken: bearerToken,
            }
          );
        }

        recordServerBackup({
          label: `Auto-Backup • Added Vehicle (${currentGuest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);

        return sendJson(res, 201, {
          ok: true,
          addedTarget: newTarget,
          result,
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      // Edit an existing vehicle search target on a guest after initial search & immediately re-search prestonmotor.com
      if (
        subResource === 'vehicles' &&
        subId &&
        (req.method === 'PUT' || req.method === 'PATCH')
      ) {
        const existingRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existingRow) return sendJson(res, 404, { error: 'Guest not found' });

        const currentGuest = mapGuestRow(existingRow);
        const currentTargets = [...(currentGuest.vehicleTargets || [])];
        let targetIdx = currentTargets.findIndex((t) => t.id === subId);
        if (targetIdx === -1 && currentTargets.length === 1) {
          targetIdx = 0;
        }
        if (targetIdx === -1) {
          return sendJson(res, 404, { error: 'Vehicle target not found on guest.' });
        }

        const existingTarget = currentTargets[targetIdx];
        const body = await readJsonBody(req);
        const nowIso = new Date().toISOString();

        const updatedTarget = buildNormalizedVehicleTarget(
          {
            ...body,
            id: existingTarget.id,
            createdAt: existingTarget.createdAt || currentGuest.createdAt,
            criteriaUpdatedAt: nowIso,
          },
          existingTarget.id,
          existingTarget.createdAt || nowIso
        );

        const hasAnyCriteria = Boolean(
          updatedTarget.specificVinOrStock ||
            updatedTarget.make ||
            updatedTarget.model ||
            updatedTarget.trim ||
            updatedTarget.doors ||
            updatedTarget.bedLength ||
            updatedTarget.exteriorColor ||
            updatedTarget.minPrice ||
            updatedTarget.maxPrice ||
            updatedTarget.minYear ||
            updatedTarget.maxYear ||
            updatedTarget.notes ||
            (updatedTarget.features && updatedTarget.features.length > 0) ||
            updatedTarget.condition !== 'Any' ||
            updatedTarget.vehicleType !== 'Any' ||
            updatedTarget.drivetrain !== 'Any' ||
            updatedTarget.transmission !== 'Any'
        );
        if (!hasAnyCriteria) {
          return sendJson(res, 400, {
            error: 'Please enter at least a specific VIN/Stock #, make, model, vehicle type, budget, color, or requirement for the vehicle.',
          });
        }

        currentTargets[targetIdx] = updatedTarget;
        const primary = currentTargets[0];
        const validIds = new Set(currentTargets.map((t) => t.id));

        // Snapshot prior matches by VIN so surviving vehicles retain original found_at & Selected Candidate status
        const prevRows = db
          .prepare('SELECT * FROM matches WHERE guest_id = ?')
          .all(guestId);
        const preservedMatchesByVin = new Map(
          prevRows.map((r) => [String(r.vin || ''), r]).filter(([k]) => Boolean(k))
        );

        db.prepare(
          `UPDATE guests SET
             condition = ?, vehicle_type = ?, min_year = ?, max_year = ?, make = ?, model = ?, trim = ?,
             doors = ?, min_price = ?, max_price = ?, max_mileage = ?, drivetrain = ?, transmission = ?, exterior_color = ?,
             features_json = ?, notes = ?, vehicle_targets_json = ?, updated_at = ?, criteria_updated_at = ?
           WHERE id = ?`
        ).run(
          primary.condition || 'Any',
          primary.vehicleType || 'Any',
          primary.minYear,
          primary.maxYear,
          primary.make || '',
          primary.model || '',
          primary.trim || '',
          primary.doors || '',
          primary.minPrice,
          primary.maxPrice,
          primary.maxMileage,
          primary.drivetrain || 'Any',
          primary.transmission || 'Any',
          primary.exteriorColor || '',
          JSON.stringify(primary.features || []),
          primary.notes || '',
          JSON.stringify(currentTargets),
          nowIso,
          nowIso,
          guestId
        );

        if (body.runImmediateSearch !== false) {
          // Clear Preston matches belonging to the edited target; keep selected third-party or manually linked candidates
          if (currentTargets.length <= 1) {
            db.prepare(
              'DELETE FROM matches WHERE guest_id = ? AND NOT ((COALESCE(is_third_party_candidate, 0) = 1 OR COALESCE(is_manually_linked, 0) = 1) AND is_selected_candidate = 1)'
            ).run(guestId);
          } else {
            const delStmt = db.prepare('DELETE FROM matches WHERE id = ?');
            for (const r of prevRows) {
              if ((r.is_third_party_candidate || r.is_manually_linked) && r.is_selected_candidate) continue;
              const rTid = String(r.target_id || '').trim();
              if (
                rTid === existingTarget.id ||
                rTid === subId ||
                (targetIdx === 0 && !rTid) ||
                (rTid && !validIds.has(rTid))
              ) {
                delStmt.run(r.id);
              }
            }
          }
        }

        let result = null;
        if (body.runImmediateSearch !== false) {
          try {
            result = await runSearchForGuest(
              guestId,
              `Edited Search (${formatVehicleTargetLabel(updatedTarget)})`,
              {
                onlyTargetId: existingTarget.id,
                isInitialSearch: true,
                isSeedSearch: false,
                calendarAccessToken: bearerToken,
                preservedMatchesByVin,
              }
            );
          } catch (searchErr) {
            result = { error: searchErr.message };
          }
        }

        // Always prune any remaining stored matches that no longer satisfy the guest's updated criteria
        pruneNonMatchingMatchesForGuest(guestId);

        recordServerBackup({
          label: `Auto-Backup • Edited Search (${currentGuest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);

        return sendJson(res, 200, {
          ok: true,
          updatedTarget,
          result,
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      // Remove a specific vehicle target from an existing guest (requires >= 1 target remaining)
      if (subResource === 'vehicles' && subId && req.method === 'DELETE') {
        const existingRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existingRow) return sendJson(res, 404, { error: 'Guest not found' });

        const currentGuest = mapGuestRow(existingRow);
        const currentTargets = currentGuest.vehicleTargets || [];
        if (currentTargets.length <= 1) {
          return sendJson(res, 400, {
            error: 'A guest must have at least one vehicle target. Delete the guest instead if no longer needed.',
          });
        }

        const remaining = currentTargets.filter((t) => t.id !== subId);
        if (remaining.length === currentTargets.length) {
          return sendJson(res, 404, { error: 'Vehicle target not found on guest.' });
        }

        const primary = remaining[0];
        const nowIso = new Date().toISOString();

        db.prepare('DELETE FROM matches WHERE guest_id = ? AND target_id = ?').run(
          guestId,
          subId
        );

        db.prepare(
          `UPDATE guests SET
             condition = ?, vehicle_type = ?, min_year = ?, max_year = ?, make = ?, model = ?, trim = ?,
             doors = ?, min_price = ?, max_price = ?, max_mileage = ?, drivetrain = ?, transmission = ?, exterior_color = ?,
             features_json = ?, notes = ?, vehicle_targets_json = ?, updated_at = ?, criteria_updated_at = ?
           WHERE id = ?`
        ).run(
          primary.condition || 'Any',
          primary.vehicleType || 'Any',
          primary.minYear,
          primary.maxYear,
          primary.make || '',
          primary.model || '',
          primary.trim || '',
          primary.doors || '',
          primary.minPrice,
          primary.maxPrice,
          primary.maxMileage,
          primary.drivetrain || 'Any',
          primary.transmission || 'Any',
          primary.exteriorColor || '',
          JSON.stringify(primary.features || []),
          primary.notes || '',
          JSON.stringify(remaining),
          nowIso,
          nowIso,
          guestId
        );

        pruneNonMatchingMatchesForGuest(guestId);

        recordServerBackup({
          label: `Auto-Backup • Removed Vehicle (${currentGuest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        const matchRows = db
          .prepare(
            'SELECT * FROM matches WHERE guest_id = ? ORDER BY match_score DESC, found_at DESC'
          )
          .all(guestId);

        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(row),
          matches: matchRows.map(mapMatchRow),
        });
      }

      // Add a dated client note to an existing guest + auto-save to Google Drive
      if (subResource === 'notes' && !subId && req.method === 'POST') {
        const existingRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existingRow) return sendJson(res, 404, { error: 'Guest not found' });

        const body = await readJsonBody(req);
        const text = String(body.text || '').trim();
        if (!text) {
          return sendJson(res, 400, { error: 'Note text cannot be empty.' });
        }

        const currentGuest = mapGuestRow(existingRow);
        const nowIso = new Date().toISOString();
        const newNote = {
          id: `note-${crypto.randomUUID()}`,
          text,
          createdAt: nowIso,
        };
        const updatedNotes = [newNote, ...(currentGuest.clientNotes || [])];

        db.prepare(
          'UPDATE guests SET client_notes_json = ?, updated_at = ? WHERE id = ?'
        ).run(JSON.stringify(updatedNotes), nowIso, guestId);

        recordServerBackup({
          label: `Auto-Backup • Added Note (${currentGuest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        return sendJson(res, 201, {
          ok: true,
          addedNote: newNote,
          guest: mapGuestRow(row),
        });
      }

      // Delete a specific client note from a guest + record tombstone for multi-device sync
      if (subResource === 'notes' && subId && req.method === 'DELETE') {
        const existingRow = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        if (!existingRow) return sendJson(res, 404, { error: 'Guest not found' });

        const currentGuest = mapGuestRow(existingRow);
        const nowIso = new Date().toISOString();
        const remainingNotes = (currentGuest.clientNotes || []).filter(
          (n) => n.id !== subId
        );
        const updatedDeletedIds = [
          ...new Set([...(currentGuest.deletedNoteIds || []), subId]),
        ];

        db.prepare(
          'UPDATE guests SET client_notes_json = ?, deleted_note_ids_json = ?, updated_at = ? WHERE id = ?'
        ).run(
          JSON.stringify(remainingNotes),
          JSON.stringify(updatedDeletedIds),
          nowIso,
          guestId
        );

        recordServerBackup({
          label: `Auto-Backup • Removed Note (${currentGuest.name})`,
        });
        scheduleAutoSaveToGoogleDrive(bearerToken);

        const row = db.prepare('SELECT * FROM guests WHERE id = ?').get(guestId);
        return sendJson(res, 200, {
          ok: true,
          guest: mapGuestRow(row),
        });
      }
    }

    // Single match detail route: /api/matches/:matchId
    const matchDetailRoute = pathname.match(/^\/api\/matches\/([^/]+)$/);
    if (matchDetailRoute && req.method === 'GET') {
      const matchId = decodeURIComponent(matchDetailRoute[1]);
      const row = db.prepare('SELECT * FROM matches WHERE id = ?').get(matchId);
      if (!row) return sendJson(res, 404, { error: 'Match not found' });
      const guestRow = db
        .prepare('SELECT * FROM guests WHERE id = ?')
        .get(row.guest_id);
      return sendJson(res, 200, {
        match: mapMatchRow(row),
        guest: mapGuestRow(guestRow),
      });
    }

    // NHTSA + Gemini VIN Recall Check endpoints (www.nhtsa.gov/recalls)
    if (pathname === '/api/recalls/recent' && req.method === 'GET') {
      return sendJson(res, 200, {
        ok: true,
        recent: listRecentVinRecallChecks(),
      });
    }

    if (pathname === '/api/recalls/check' && (req.method === 'POST' || req.method === 'GET')) {
      const body = req.method === 'POST' ? await readJsonBody(req) : {};
      const vin = String(body.vin || parsedUrl.searchParams.get('vin') || '').trim();
      try {
        const result = await checkVinRecallsWithGemini(vin);
        return sendJson(res, 200, {
          ok: true,
          result,
          recent: listRecentVinRecallChecks(),
        });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to complete NHTSA VIN recall check.',
        });
      }
    }

    if (pathname === '/api/recalls/status' && (req.method === 'POST' || req.method === 'PATCH')) {
      const body = await readJsonBody(req);
      try {
        const result = await updateVinRecallCampaignStatus({
          vin: body.vin,
          campaignNumber: body.campaignNumber,
          status: body.status,
        });
        return sendJson(res, 200, {
          ok: true,
          result,
          recent: listRecentVinRecallChecks(),
        });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to update recall completion status.',
        });
      }
    }

    if (
      pathname === '/api/recalls/nautilus-hybrids' &&
      (req.method === 'GET' || req.method === 'POST')
    ) {
      const body = req.method === 'POST' ? await readJsonBody(req) : {};
      const forceRefresh =
        body.forceRefresh === true ||
        parsedUrl.searchParams.get('refresh') === '1' ||
        parsedUrl.searchParams.get('forceRefresh') === 'true';
      try {
        const scan = await scan2026NautilusHybridsRecallFree({ forceRefresh });
        return sendJson(res, 200, { ok: true, ...scan });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error:
            err.message ||
            'Unable to scan 2026 Lincoln Nautilus Hybrid recall-free inventory.',
        });
      }
    }

    if (pathname === '/api/recalls/dealer-inventory' && req.method === 'POST') {
      const body = await readJsonBody(req);
      try {
        const scan = await scanDealerInventoryRecallFree({
          websiteUrl: String(body.websiteUrl || '').trim(),
          make: String(body.make || '').trim(),
          model: String(body.model || '').trim(),
          trim: String(body.trim || '').trim(),
        });
        return sendJson(res, 200, { ok: true, ...scan });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error:
            err.message ||
            'Unable to scan dealer inventory for recall-free vehicles.',
        });
      }
    }

    // Simple Inventory Search by Natural Language (e.g. "honda passport") or VIN / Stock Number
    if (
      pathname === '/api/inventory-lookup' &&
      (req.method === 'POST' || req.method === 'GET')
    ) {
      const body = req.method === 'POST' ? await readJsonBody(req) : {};
      const query = String(
        body.query ||
          body.q ||
          parsedUrl.searchParams.get('query') ||
          parsedUrl.searchParams.get('q') ||
          ''
      ).trim();
      const naturalLanguageQuery = String(
        body.naturalLanguageQuery ||
          body.naturalLanguage ||
          body.nl ||
          parsedUrl.searchParams.get('naturalLanguageQuery') ||
          parsedUrl.searchParams.get('naturalLanguage') ||
          parsedUrl.searchParams.get('nl') ||
          ''
      ).trim();
      const websiteUrl = String(
        body.websiteUrl ||
          body.dealerWebsiteUrl ||
          parsedUrl.searchParams.get('websiteUrl') ||
          ''
      ).trim();
      try {
        let result;
        if (naturalLanguageQuery) {
          const nowIso = new Date().toISOString();
          const spec = parseNaturalLanguageCriteria({ notes: naturalLanguageQuery });
          const residualKeywords = extractUnmatchedQueryKeywords(naturalLanguageQuery, spec);
          const parsedCriteriaChips = buildNaturalLanguageSearchPreviewChips(naturalLanguageQuery);
          const qFilter = query ? normalizeInventoryLookupQuery(query) : null;
          const displayQuery = qFilter
            ? `${naturalLanguageQuery} (${qFilter.cleanQuery})`
            : naturalLanguageQuery;

          const filterAndSort = (rawList, { dealershipName, targetWebsiteUrl, isExternalDealer }) => {
            const deduped = [];
            const seen = new Set();
            for (const item of rawList || []) {
              if (!item) continue;
              const vin = String(item.vin || '').trim();
              const stock = String(item.stockNumber || '').trim();
              const key = (vin || stock || item.listingUrl || item.title || '').toUpperCase();
              if (!key || seen.has(key)) continue;
              seen.add(key);
              if (qFilter) {
                const mType = matchTypeForVehicleLookup({
                  vin,
                  stockNumber: stock,
                  cleanAlnum: qFilter.cleanAlnum,
                });
                if (!mType) continue;
              }
              deduped.push(item);
            }
            const filtered = preFilterCandidates({ notes: naturalLanguageQuery }, deduped).filter(
              (v) => doesVehicleMatchResidualKeywords(residualKeywords, v)
            );
            filtered.sort((a, b) => {
              const ya = Number(a.year || 0);
              const yb = Number(b.year || 0);
              if (yb !== ya) return yb - ya;
              const pa = typeof a.price === 'number' && a.price > 0 ? a.price : Number.MAX_SAFE_INTEGER;
              const pb = typeof b.price === 'number' && b.price > 0 ? b.price : Number.MAX_SAFE_INTEGER;
              return pa - pb;
            });
            return filtered.map((v, idx) =>
              formatLookupVehicleMatch(v, {
                dealershipName,
                websiteUrl: targetWebsiteUrl,
                isExternalDealer,
                nowIso,
                seq: idx + 1,
              })
            );
          };

          if (websiteUrl) {
            const ext = await fetchThirdPartyDealershipInventory({
              rawWebsiteUrl: websiteUrl,
              targets: [spec],
            });
            const vehicles = filterAndSort(ext.vehicles, {
              dealershipName: ext.dealershipName,
              targetWebsiteUrl: ext.websiteUrl,
              isExternalDealer: true,
            });
            result = {
              query: displayQuery,
              queryType: 'natural_language',
              naturalLanguageQuery,
              parsedCriteriaChips,
              isExternalDealer: true,
              dealershipName: ext.dealershipName,
              websiteUrl: ext.websiteUrl,
              searchedAt: nowIso,
              totalInventoryScanned: (ext.vehicles || []).length,
              vehicles,
              summary:
                vehicles.length > 0
                  ? `Found ${vehicles.length} matching vehicle${vehicles.length === 1 ? '' : 's'} for "${displayQuery}" at ${ext.dealershipName}.`
                  : `No in-stock vehicles matching "${displayQuery}" were found at ${ext.dealershipName}.`,
            };
          } else {
            let candidates = await searchPrestonInventory({ notes: naturalLanguageQuery });
            let vehicles = filterAndSort(candidates, {
              dealershipName: 'Preston Automotive Group',
              targetWebsiteUrl: 'https://www.prestonmotor.com',
              isExternalDealer: false,
            });
            let totalInventoryScanned = candidates.length;
            if (vehicles.length === 0) {
              const fullCatalog = await fetchEntirePrestonInventory();
              totalInventoryScanned = fullCatalog.length;
              vehicles = filterAndSort(fullCatalog, {
                dealershipName: 'Preston Automotive Group',
                targetWebsiteUrl: 'https://www.prestonmotor.com',
                isExternalDealer: false,
              });
            }
            result = {
              query: displayQuery,
              queryType: 'natural_language',
              naturalLanguageQuery,
              parsedCriteriaChips,
              isExternalDealer: false,
              dealershipName: 'Preston Automotive Group',
              websiteUrl: 'https://www.prestonmotor.com',
              searchedAt: nowIso,
              totalInventoryScanned,
              vehicles,
              summary:
                vehicles.length > 0
                  ? `Found ${vehicles.length} matching vehicle${vehicles.length === 1 ? '' : 's'} for "${displayQuery}" in Preston Automotive Group inventory.`
                  : `No in-stock vehicles matching "${displayQuery}" were found in Preston Automotive Group inventory.`,
            };
          }
        } else {
          result = websiteUrl
            ? await lookupThirdPartyVehicleByVinOrStock({
                rawQuery: query,
                rawWebsiteUrl: websiteUrl,
              })
            : await lookupPrestonVehicleByVinOrStock(query);
        }
        return sendJson(res, 200, { ok: true, result, ...result });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to search inventory.',
        });
      }
    }


    // Upload a guest/vehicle document & find closest equivalent vehicles across entire prestonmotor.com inventory
    if (pathname === '/api/intake/document-equivalents' && req.method === 'POST') {
      const body = await readJsonBody(req, 28 * 1024 * 1024);
      try {
        const result = await findClosestEquivalentsFromDocument({
          fileName: String(body.fileName || 'uploaded-document').trim(),
          mimeType: String(body.mimeType || '').trim(),
          base64Data: String(body.base64Data || ''),
          extraNotes: String(body.extraNotes || '').trim(),
        });
        return sendJson(res, 200, { ok: true, result });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error:
            err.message ||
            'Unable to analyze uploaded document for closest prestonmotor.com vehicles.',
        });
      }
    }

    // Auto iPacket StickerPull (dpapp.autoipacket.com/stickerpull) + Gemini Window Sticker endpoints
    if (pathname === '/api/window-sticker/recent' && req.method === 'GET') {
      const creds = getStickerPullCredentials();
      const recent = await listRecentWindowStickers();
      return sendJson(res, 200, {
        ok: true,
        portalUrl: creds.portalUrl,
        accountEmail: creds.username,
        recent,
      });
    }

    if (
      pathname === '/api/window-sticker/credentials' &&
      (req.method === 'GET' || req.method === 'PUT' || req.method === 'POST')
    ) {
      if (req.method === 'GET') {
        const creds = getStickerPullCredentials();
        return sendJson(res, 200, {
          ok: true,
          portalUrl: creds.portalUrl,
          username: creds.username,
          hasCustomCredentials: creds.hasCustomCredentials,
        });
      }
      const body = await readJsonBody(req);
      try {
        const updated = updateStickerPullCredentials({
          username: body.username,
          password: body.password,
        });
        return sendJson(res, 200, { ok: true, ...updated });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to update Auto iPacket StickerPull credentials.',
        });
      }
    }

    if (
      pathname === '/api/window-sticker/pull' &&
      (req.method === 'POST' || req.method === 'GET')
    ) {
      const body = req.method === 'POST' ? await readJsonBody(req) : {};
      const vin = String(body.vin || parsedUrl.searchParams.get('vin') || '').trim();
      try {
        const result = await pullWindowStickerByVin(vin, {
          includeBase64Pdf: body.includeBase64Pdf !== false,
        });
        const recent = await listRecentWindowStickers();
        return sendJson(res, 200, {
          ok: true,
          result,
          recent,
        });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to pull window sticker from Auto iPacket.',
        });
      }
    }

    const stickerPdfRoute = pathname.match(/^\/api\/window-sticker\/pdf\/([^/]+)$/);
    if (stickerPdfRoute && (req.method === 'GET' || req.method === 'HEAD')) {
      const vin = decodeURIComponent(stickerPdfRoute[1]);
      try {
        const pdfEntry = await getWindowStickerPdfForVin(vin);
        if (!pdfEntry || !pdfEntry.buffer) {
          return sendJson(res, 404, { error: 'Window Sticker PDF not found for VIN.' });
        }
        const forceDownload = parsedUrl.searchParams.get('download') === '1';
        res.writeHead(200, {
          'Content-Type': 'application/pdf',
          'Content-Disposition': `${forceDownload ? 'attachment' : 'inline'}; filename="${pdfEntry.fileName}"`,
          'Content-Length': pdfEntry.buffer.length,
          'Access-Control-Allow-Origin': '*',
          'Cache-Control': 'private, max-age=1800',
        });
        if (req.method === 'HEAD') return res.end();
        return res.end(pdfEntry.buffer);
      } catch (err) {
        return sendJson(res, Number(err.statusCode) || 502, {
          error: err.message || 'Unable to stream Window Sticker PDF.',
        });
      }
    }

    // Auto iPacket (dpapp.autoipacket.com) + Gemini AutoCheck History Report endpoints (by VIN or Stock #)
    if (pathname === '/api/autocheck/recent' && req.method === 'GET') {
      const creds = getStickerPullCredentials();
      const recent = listRecentAutoCheckReports();
      return sendJson(res, 200, {
        ok: true,
        portalUrl: 'https://dpapp.autoipacket.com',
        accountEmail: creds.username,
        recent,
      });
    }

    if (
      pathname === '/api/autocheck/pull' &&
      (req.method === 'POST' || req.method === 'GET')
    ) {
      const body = req.method === 'POST' ? await readJsonBody(req) : {};
      const query = String(
        body.query ||
          body.vin ||
          body.stockNumber ||
          parsedUrl.searchParams.get('query') ||
          parsedUrl.searchParams.get('vin') ||
          parsedUrl.searchParams.get('stock') ||
          ''
      ).trim();
      try {
        const result = await pullAutoCheckByVinOrStock(query);
        const recent = listRecentAutoCheckReports();
        return sendJson(res, 200, {
          ok: true,
          result,
          recent,
        });
      } catch (err) {
        const code = Number(err.statusCode) || 500;
        return sendJson(res, code, {
          error: err.message || 'Unable to retrieve AutoCheck History Report from Auto iPacket.',
        });
      }
    }

    const autoCheckReportRoute = pathname.match(/^\/api\/autocheck\/report\/([^/]+)$/);
    if (autoCheckReportRoute && (req.method === 'GET' || req.method === 'HEAD')) {
      const key = decodeURIComponent(autoCheckReportRoute[1]);
      try {
        let entry = getCachedAutoCheckReportForKey(key);
        if (!entry) {
          const pulled = await pullAutoCheckByVinOrStock(key);
          entry = {
            html: pulled.reportHtml,
            fileName: pulled.fileName || `AutoCheck-${key}.html`,
          };
        }
        if (!entry || !entry.html) {
          return sendJson(res, 404, { error: 'AutoCheck History Report not found.' });
        }
        const buf = Buffer.from(entry.html, 'utf8');
        const forceDownload = parsedUrl.searchParams.get('download') === '1';
        res.writeHead(200, {
          'Content-Type': 'text/html; charset=utf-8',
          'Content-Disposition': `${forceDownload ? 'attachment' : 'inline'}; filename="${entry.fileName}"`,
          'Content-Length': buf.length,
          'Access-Control-Allow-Origin': '*',
          'Cache-Control': 'private, max-age=1800',
        });
        if (req.method === 'HEAD') return res.end();
        return res.end(buf);
      } catch (err) {
        return sendJson(res, Number(err.statusCode) || 502, {
          error: err.message || 'Unable to stream AutoCheck History Report.',
        });
      }
    }

    // Safe image proxy strictly for prestonmotor.com vehicle photos (for Flutter Web CanvasKit CORS)
    if (pathname === '/api/image-proxy' && req.method === 'GET') {
      const targetUrl = parsedUrl.searchParams.get('url') || '';
      let parsedTarget;
      try {
        parsedTarget = new URL(targetUrl);
      } catch {
        res.writeHead(400);
        return res.end('Invalid URL');
      }
      const targetHost = parsedTarget.hostname.toLowerCase();
      const blockedHost =
        !['http:', 'https:'].includes(parsedTarget.protocol) ||
        !targetHost.includes('.') ||
        targetHost === 'localhost' ||
        targetHost.endsWith('.local') ||
        targetHost.endsWith('.internal') ||
        /^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)/.test(targetHost);
      if (blockedHost) {
        res.writeHead(403);
        return res.end('Forbidden host');
      }

      const upstream = await fetch(parsedTarget.toString(), {
        headers: { 'User-Agent': 'Mozilla/5.0' },
        signal: AbortSignal.timeout(10000),
      });
      if (!upstream.ok) {
        res.writeHead(upstream.status);
        return res.end();
      }
      const buf = Buffer.from(await upstream.arrayBuffer());
      res.writeHead(200, {
        'Content-Type': upstream.headers.get('content-type') || 'image/jpeg',
        'Cache-Control': 'public, max-age=86400',
        'Access-Control-Allow-Origin': '*',
      });
      return res.end(buf);
    }

    // Direct download endpoint for compiled Android / Googlebook APK
    if (pathname === '/download/preston-guest-scout.apk' && (req.method === 'GET' || req.method === 'HEAD')) {
      const apkPath = path.resolve(__dirname, '../preston-guest-scout.apk');
      if (!fs.existsSync(apkPath)) {
        return sendJson(res, 404, { error: 'APK file not found' });
      }
      const stat = fs.statSync(apkPath);
      res.writeHead(200, {
        'Content-Type': 'application/vnd.android.package-archive',
        'Content-Disposition': 'attachment; filename="preston-guest-scout.apk"',
        'Content-Length': stat.size,
        'Access-Control-Allow-Origin': '*',
      });
      if (req.method === 'HEAD') return res.end();
      return fs.createReadStream(apkPath).pipe(res);
    }

    // Serve compiled Flutter Web static files
    if (fs.existsSync(WEB_BUILD_DIR)) {
      let safeRel = path.normalize(pathname).replace(/^(\.\.(\/|\\|$))+/, '');
      if (safeRel === '/' || safeRel === '') safeRel = '/index.html';
      let filePath = path.join(WEB_BUILD_DIR, safeRel);

      if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
        filePath = path.join(WEB_BUILD_DIR, 'index.html');
      }

      if (fs.existsSync(filePath)) {
        const ext = path.extname(filePath).toLowerCase();
        res.writeHead(200, {
          'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
          'Access-Control-Allow-Origin': '*',
        });
        return fs.createReadStream(filePath).pipe(res);
      }
    }

    sendJson(res, 404, { error: 'Not found' });
  } catch (err) {
    console.error('[Server Error]', err);
    sendJson(res, 500, { error: err.message || 'Internal server error' });
  }
});

await seedInitialGuestsIfEmpty();
ensureInitialServerBackup();
queryAndSyncWithGoogleDrive({
  pushAfterMerge: true,
  deviceLabel: 'Preston Guest Scout Server Startup',
}).catch((err) => console.error('[DriveSync] Startup sync warning:', err.message));
startTwiceDailyScheduler({
  onScheduledRecallWatchCheck: () =>
    evaluateAllActiveBackendRecallWatches({ force: true }),
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Preston Guest Scout server listening on http://localhost:${PORT}`);
});
