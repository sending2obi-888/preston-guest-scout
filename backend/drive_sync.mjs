import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { db, getSetting, setSetting, mapGuestRow, mapMatchRow } from './db.mjs';
import { resolveMatchingTargetForStoredMatch } from './gemini_agent.mjs';
import {
  exportServerBackupsForDrive,
  mergeRemoteBackupsIntoLocal,
} from './backups.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const WEB_OAUTH_CONFIG_PATH = path.resolve(__dirname, '..', 'config', 'web_oauth.json');

export function extractWebClientIdFromAny(raw) {
  if (!raw) return '';
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed) return '';
    if (trimmed.startsWith('{')) {
      try {
        return extractWebClientIdFromAny(JSON.parse(trimmed));
      } catch {}
    }
    const m = trimmed.match(/([0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com)/);
    if (m) return m[1];
    return trimmed.includes('.apps.googleusercontent.com') ? trimmed : '';
  }
  if (typeof raw === 'object') {
    const direct =
      raw.webClientId ||
      raw.googleWebClientId ||
      raw.googleOAuthClientId ||
      raw.clientId ||
      raw.client_id ||
      raw?.web?.client_id ||
      raw?.installed?.client_id ||
      '';
    if (typeof direct === 'string' && direct.trim()) {
      return extractWebClientIdFromAny(direct);
    }
  }
  return '';
}

export function getEffectiveWebOAuthClientId() {
  const fromDb = extractWebClientIdFromAny(getSetting('google_oauth_client_id') || '');
  if (fromDb) return fromDb;
  const fromEnv = extractWebClientIdFromAny(process.env.GOOGLE_WEB_OAUTH_CLIENT_ID || '');
  if (fromEnv) return fromEnv;
  try {
    if (fs.existsSync(WEB_OAUTH_CONFIG_PATH)) {
      const parsed = JSON.parse(fs.readFileSync(WEB_OAUTH_CONFIG_PATH, 'utf8'));
      const fromFile = extractWebClientIdFromAny(parsed);
      if (fromFile) return fromFile;
    }
  } catch {}
  return '';
}

const execFileAsync = promisify(execFile);
export const DRIVE_SYNC_FILENAME = 'preston_guest_scout_cloud_sync.json';

let lastSyncedAt = null;
let lastPushedAt = null;
let lastSyncError = null;
let syncInFlight = null;
let autoPushTimer = null;
let cachedGdriveFileId = getSetting('drive_sync_file_id') || '';

let cachedConnectedUser = null;

async function checkGdriveCliAvailable() {
  try {
    const { stdout, stderr } = await execFileAsync('gdrive', ['auth', 'status'], {
      timeout: 8000,
    });
    const combined = `${stdout || ''}\n${stderr || ''}`;
    const available = /Authentication Status:\s*Logged in/i.test(combined);
    if (!available) {
      return { available: false, email: '', displayName: '', photoUrl: '' };
    }
    if (!cachedConnectedUser) {
      try {
        const { stdout: recentOut } = await execFileAsync(
          'gdrive',
          ['readonly', 'recent', '--max', '10', '--json'],
          { timeout: 10000 }
        );
        const files = JSON.parse(recentOut || '[]');
        const list = Array.isArray(files) ? files : files?.files || [];
        for (const f of list) {
          const meOwner = Array.isArray(f?.owners) ? f.owners.find((o) => o?.me) : null;
          if (meOwner?.emailAddress) {
            cachedConnectedUser = {
              email: meOwner.emailAddress,
              displayName: meOwner.displayName || meOwner.emailAddress,
              photoUrl: meOwner.photoLink || '',
            };
            break;
          }
        }
      } catch {}
    }
    return {
      available: true,
      email: cachedConnectedUser?.email || 'Connected Google Account',
      displayName: cachedConnectedUser?.displayName || 'Google Drive Connected',
      photoUrl: cachedConnectedUser?.photoUrl || '',
    };
  } catch {
    return { available: false, email: '', displayName: '', photoUrl: '' };
  }
}

export function exportLocalSnapshot(deviceLabel = 'Preston Guest Scout Server') {
  const guestRows = db.prepare('SELECT * FROM guests ORDER BY created_at DESC').all();
  const guests = guestRows.map(mapGuestRow);

  const matchRows = db
    .prepare('SELECT * FROM matches ORDER BY match_score DESC, found_at DESC')
    .all();
  const matches = matchRows.map((r) => {
    const m = mapMatchRow(r);
    return {
      ...m,
      allHighlights: (m.allHighlights || []).slice(0, 8),
    };
  });

  const deletedRows = db.prepare('SELECT id, deleted_at FROM deleted_guests').all();
  const deletedGuestIds = {};
  for (const r of deletedRows) {
    deletedGuestIds[r.id] = r.deleted_at;
  }

  const delistedRows = db
    .prepare('SELECT vin, delisted_at FROM delisted_website_vins ORDER BY delisted_at DESC LIMIT 2000')
    .all();
  const delistedWebsiteVins = {};
  for (const r of delistedRows) {
    if (r.vin && r.delisted_at) {
      delistedWebsiteVins[String(r.vin).trim().toUpperCase()] = String(r.delisted_at);
    }
  }

  return {
    schemaVersion: 2,
    updatedAt: new Date().toISOString(),
    updatedByDevice: deviceLabel,
    guests,
    deletedGuestIds,
    delistedWebsiteVins,
    matches,
    backups: exportServerBackupsForDrive(),
    settings: {
      geminiModel: getSetting('gemini_model') || 'gemini-2.5-flash',
      timezone: getSetting('timezone') || 'America/New_York',
      geminiApiKey: getSetting('gemini_api_key') || '',
      calendarPermissionGranted:
        getSetting('calendar_permission_granted') === '1' ||
        getSetting('calendar_permission_permanent') === '1',
      keepCalendarPermissionPermanently:
        getSetting('calendar_permission_permanent') === '1' ||
        getSetting('calendar_permission_granted') === '1',
      calendarPromptDismissed:
        getSetting('calendar_prompt_dismissed') === '1' ||
        getSetting('calendar_permission_granted') === '1' ||
        getSetting('calendar_permission_permanent') === '1',
    },
  };
}

/**
 * Merges a remote Google Drive snapshot into SQLite using conflict-free timestamps
 * and tombstones so guests/matches added or deleted on any device stay in sync.
 */
export function mergeRemoteSnapshotIntoLocal(remote) {
  if (!remote || typeof remote !== 'object') {
    return { mergedGuests: 0, mergedMatches: 0, localChanged: false };
  }

  let localChanged = false;
  const remoteDeleted =
    remote.deletedGuestIds && typeof remote.deletedGuestIds === 'object'
      ? remote.deletedGuestIds
      : {};
  const remoteDelistedVins =
    remote.delistedWebsiteVins && typeof remote.delistedWebsiteVins === 'object'
      ? remote.delistedWebsiteVins
      : {};

  db.exec('BEGIN IMMEDIATE');
  try {
    // 1. Apply remote guest delete tombstones + delisted website VIN tombstones
    const upsertDeletedStmt = db.prepare(
      `INSERT INTO deleted_guests (id, deleted_at) VALUES (?, ?)
       ON CONFLICT(id) DO UPDATE SET deleted_at = CASE
         WHEN excluded.deleted_at > deleted_guests.deleted_at THEN excluded.deleted_at
         ELSE deleted_guests.deleted_at
       END`
    );
    const deleteGuestStmt = db.prepare('DELETE FROM guests WHERE id = ?');

    for (const [delId, delIso] of Object.entries(remoteDeleted)) {
      if (!delId || !delIso) continue;
      upsertDeletedStmt.run(delId, String(delIso));
      const existing = db.prepare('SELECT created_at, updated_at FROM guests WHERE id = ?').get(delId);
      if (existing) {
        const localStamp = existing.updated_at || existing.created_at || '';
        if (String(delIso) >= localStamp) {
          deleteGuestStmt.run(delId);
          localChanged = true;
        }
      }
    }

    const upsertDelistedVinStmt = db.prepare(
      `INSERT INTO delisted_website_vins (vin, delisted_at) VALUES (?, ?)
       ON CONFLICT(vin) DO UPDATE SET delisted_at = CASE
         WHEN excluded.delisted_at > delisted_website_vins.delisted_at THEN excluded.delisted_at
         ELSE delisted_website_vins.delisted_at
       END`
    );
    const deleteDelistedVinStmt = db.prepare('DELETE FROM delisted_website_vins WHERE vin = ?');

    for (const [rawVin, rawIso] of Object.entries(remoteDelistedVins)) {
      const cleanVin = String(rawVin || '').trim().toUpperCase();
      const cleanIso = String(rawIso || '').trim();
      if (!cleanVin || !cleanIso) continue;
      upsertDelistedVinStmt.run(cleanVin, cleanIso);
    }

    const allDeletedRows = db.prepare('SELECT id, deleted_at FROM deleted_guests').all();
    const localDeletedMap = new Map(allDeletedRows.map((r) => [r.id, r.deleted_at]));

    const allDelistedRows = db.prepare('SELECT vin, delisted_at FROM delisted_website_vins').all();
    const delistedVinMap = new Map(
      allDelistedRows.map((r) => [String(r.vin || '').trim().toUpperCase(), String(r.delisted_at || '')])
    );

    // 2. Merge remote guests (including conflict-free union merge of dated clientNotes, seenMatchVins, & scheduledCallVins)
    const upsertGuestStmt = db.prepare(`
      INSERT INTO guests (
        id, name, phone, email, condition, vehicle_type, min_year, max_year, make, model, trim,
        min_price, max_price, max_mileage, drivetrain, transmission, exterior_color, features_json, notes,
        vehicle_targets_json, client_notes_json, deleted_note_ids_json,
        initial_search_completed, seen_match_vins_json, scheduled_call_vins_json,
        active, last_searched_at, last_full_scan_at, last_search_summary, created_at, updated_at, criteria_updated_at
      ) VALUES (
        @id, @name, @phone, @email, @condition, @vehicle_type, @min_year, @max_year, @make, @model, @trim,
        @min_price, @max_price, @max_mileage, @drivetrain, @transmission, @exterior_color, @features_json, @notes,
        @vehicle_targets_json, @client_notes_json, @deleted_note_ids_json,
        @initial_search_completed, @seen_match_vins_json, @scheduled_call_vins_json,
        @active, @last_searched_at, @last_full_scan_at, @last_search_summary, @created_at, @updated_at, @criteria_updated_at
      )
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name,
        phone = excluded.phone,
        email = excluded.email,
        condition = excluded.condition,
        vehicle_type = excluded.vehicle_type,
        min_year = excluded.min_year,
        max_year = excluded.max_year,
        make = excluded.make,
        model = excluded.model,
        trim = excluded.trim,
        min_price = excluded.min_price,
        max_price = excluded.max_price,
        max_mileage = excluded.max_mileage,
        drivetrain = excluded.drivetrain,
        transmission = excluded.transmission,
        exterior_color = excluded.exterior_color,
        features_json = excluded.features_json,
        notes = excluded.notes,
        vehicle_targets_json = CASE
          WHEN excluded.vehicle_targets_json != '[]' THEN excluded.vehicle_targets_json
          ELSE guests.vehicle_targets_json
        END,
        client_notes_json = excluded.client_notes_json,
        deleted_note_ids_json = excluded.deleted_note_ids_json,
        initial_search_completed = MAX(guests.initial_search_completed, excluded.initial_search_completed),
        seen_match_vins_json = excluded.seen_match_vins_json,
        scheduled_call_vins_json = excluded.scheduled_call_vins_json,
        active = excluded.active,
        last_searched_at = COALESCE(excluded.last_searched_at, guests.last_searched_at),
        last_full_scan_at = CASE
          WHEN excluded.last_full_scan_at IS NOT NULL AND (guests.last_full_scan_at IS NULL OR excluded.last_full_scan_at > guests.last_full_scan_at)
            THEN excluded.last_full_scan_at
          ELSE guests.last_full_scan_at
        END,
        last_search_summary = CASE
          WHEN excluded.last_search_summary != '' THEN excluded.last_search_summary
          ELSE guests.last_search_summary
        END,
        updated_at = excluded.updated_at,
        criteria_updated_at = CASE
          WHEN excluded.criteria_updated_at IS NOT NULL AND (guests.criteria_updated_at IS NULL OR excluded.criteria_updated_at > guests.criteria_updated_at)
            THEN excluded.criteria_updated_at
          ELSE guests.criteria_updated_at
        END
    `);

    const updateOnlyNotesStmt = db.prepare(
      'UPDATE guests SET vehicle_targets_json = ?, client_notes_json = ?, deleted_note_ids_json = ?, initial_search_completed = MAX(initial_search_completed, ?), seen_match_vins_json = ?, scheduled_call_vins_json = ?, last_full_scan_at = ?, updated_at = ? WHERE id = ?'
    );

    const mergeClientNotes = (localNotesArr, remoteNotesArr, localDelArr, remoteDelArr) => {
      const delSet = new Set([
        ...(Array.isArray(localDelArr) ? localDelArr.map(String) : []),
        ...(Array.isArray(remoteDelArr) ? remoteDelArr.map(String) : []),
      ]);
      const byId = new Map();
      for (const n of [
        ...(Array.isArray(localNotesArr) ? localNotesArr : []),
        ...(Array.isArray(remoteNotesArr) ? remoteNotesArr : []),
      ]) {
        if (!n || typeof n !== 'object') continue;
        const text = String(n.text || '').trim();
        const id = String(n.id || '');
        if (!id || !text || delSet.has(id)) continue;
        const createdAt = String(n.createdAt || new Date().toISOString());
        byId.set(id, { id, text, createdAt });
      }
      const notes = [...byId.values()].sort((a, b) =>
        b.createdAt.localeCompare(a.createdAt)
      );
      return { notes, deletedNoteIds: [...delSet] };
    };

    const mergeTargetSearchStamps = (baseTargets, otherTargets) => {
      if (!Array.isArray(baseTargets) || baseTargets.length === 0) return [];
      const otherById = new Map();
      if (Array.isArray(otherTargets)) {
        for (const ot of otherTargets) {
          if (ot && ot.id) otherById.set(String(ot.id), ot);
        }
      }
      return baseTargets.map((bt) => {
        if (!bt || typeof bt !== 'object') return bt;
        const ot = bt.id ? otherById.get(String(bt.id)) : null;
        if (!ot) return bt;
        const bSearch = String(bt.lastSearchedAt || '');
        const oSearch = String(ot.lastSearchedAt || '');
        const mergedSearch = oSearch > bSearch ? oSearch : bSearch;
        return mergedSearch ? { ...bt, lastSearchedAt: mergedSearch } : bt;
      });
    };

    const remoteGuests = Array.isArray(remote.guests) ? remote.guests : [];
    for (const rg of remoteGuests) {
      if (!rg || !rg.id || !rg.name) continue;
      const rgStamp = rg.updatedAt || rg.lastSearchedAt || rg.createdAt || new Date().toISOString();
      const tomb = localDeletedMap.get(rg.id);
      if (tomb && tomb >= rgStamp) continue;

      const existing = db
        .prepare(
          'SELECT updated_at, last_searched_at, last_full_scan_at, created_at, criteria_updated_at, vehicle_targets_json, client_notes_json, deleted_note_ids_json, initial_search_completed, seen_match_vins_json, scheduled_call_vins_json FROM guests WHERE id = ?'
        )
        .get(rg.id);
      const localStamp = existing
        ? existing.updated_at || existing.last_searched_at || existing.created_at || ''
        : '';

      let localTargets = [];
      let localNotes = [];
      let localDelNotes = [];
      let localSeenVins = [];
      let localSchedVins = [];
      if (existing) {
        try {
          localTargets = JSON.parse(existing.vehicle_targets_json || '[]');
        } catch {}
        try {
          localNotes = JSON.parse(existing.client_notes_json || '[]');
        } catch {}
        try {
          localDelNotes = JSON.parse(existing.deleted_note_ids_json || '[]');
        } catch {}
        try {
          localSeenVins = JSON.parse(existing.seen_match_vins_json || '[]');
        } catch {}
        try {
          localSchedVins = JSON.parse(existing.scheduled_call_vins_json || '[]');
        } catch {}
      }

      const mergedSeenVins = [
        ...new Set([
          ...(Array.isArray(localSeenVins) ? localSeenVins.map(String) : []),
          ...(Array.isArray(rg.seenMatchVins) ? rg.seenMatchVins.map(String) : []),
        ].filter(Boolean)),
      ];
      const mergedSchedVins = [
        ...new Set([
          ...(Array.isArray(localSchedVins) ? localSchedVins.map(String) : []),
          ...(Array.isArray(rg.scheduledCallVins) ? rg.scheduledCallVins.map(String) : []),
        ].filter(Boolean)),
      ];
      const mergedInitialDone =
        Boolean(existing?.initial_search_completed) ||
        Boolean(existing?.last_searched_at) ||
        Boolean(rg.initialSearchCompleted) ||
        Boolean(rg.lastSearchedAt)
          ? 1
          : 0;

      const localFullScan = String(existing?.last_full_scan_at || '');
      const remoteFullScan = String(rg.lastFullScanAt || '');
      const mergedFullScan =
        remoteFullScan > localFullScan ? remoteFullScan : localFullScan;

      const mergedNotes = mergeClientNotes(
        localNotes,
        rg.clientNotes,
        localDelNotes,
        rg.deletedNoteIds
      );

      if (!existing || rgStamp > localStamp) {
        const rgTargets = mergeTargetSearchStamps(
          Array.isArray(rg.vehicleTargets) ? rg.vehicleTargets : [],
          localTargets
        );
        upsertGuestStmt.run({
          id: String(rg.id),
          name: String(rg.name),
          phone: String(rg.phone || ''),
          email: String(rg.email || ''),
          condition: String(rg.condition || 'Any'),
          vehicle_type: String(rg.vehicleType || 'Any'),
          min_year: rg.minYear != null ? Number(rg.minYear) : null,
          max_year: rg.maxYear != null ? Number(rg.maxYear) : null,
          make: String(rg.make || ''),
          model: String(rg.model || ''),
          trim: String(rg.trim || ''),
          min_price: rg.minPrice != null ? Number(rg.minPrice) : null,
          max_price: rg.maxPrice != null ? Number(rg.maxPrice) : null,
          max_mileage: rg.maxMileage != null ? Number(rg.maxMileage) : null,
          drivetrain: String(rg.drivetrain || 'Any'),
          transmission: String(rg.transmission || 'Any'),
          exterior_color: String(rg.exteriorColor || ''),
          features_json: JSON.stringify(Array.isArray(rg.features) ? rg.features : []),
          notes: String(rg.notes || ''),
          vehicle_targets_json: JSON.stringify(rgTargets),
          client_notes_json: JSON.stringify(mergedNotes.notes),
          deleted_note_ids_json: JSON.stringify(mergedNotes.deletedNoteIds),
          initial_search_completed: mergedInitialDone,
          seen_match_vins_json: JSON.stringify(mergedSeenVins),
          scheduled_call_vins_json: JSON.stringify(mergedSchedVins),
          active: rg.active === false ? 0 : 1,
          last_searched_at: rg.lastSearchedAt || null,
          last_full_scan_at: mergedFullScan || null,
          last_search_summary: String(rg.lastSearchSummary || ''),
          created_at: String(rg.createdAt || rgStamp),
          updated_at: String(rgStamp),
          criteria_updated_at: rg.criteriaUpdatedAt ? String(rg.criteriaUpdatedAt) : null,
        });
        localChanged = true;
      } else {
        const updatedLocalTargets = mergeTargetSearchStamps(
          localTargets,
          rg.vehicleTargets
        );
        const targetsChanged =
          JSON.stringify(updatedLocalTargets) !== JSON.stringify(localTargets);
        if (
          targetsChanged ||
          mergedFullScan !== localFullScan ||
          mergedNotes.notes.length !== (Array.isArray(localNotes) ? localNotes.length : 0) ||
          mergedNotes.deletedNoteIds.length !==
            (Array.isArray(localDelNotes) ? localDelNotes.length : 0) ||
          mergedSeenVins.length !== (Array.isArray(localSeenVins) ? localSeenVins.length : 0) ||
          mergedSchedVins.length !== (Array.isArray(localSchedVins) ? localSchedVins.length : 0)
        ) {
          updateOnlyNotesStmt.run(
            JSON.stringify(updatedLocalTargets),
            JSON.stringify(mergedNotes.notes),
            JSON.stringify(mergedNotes.deletedNoteIds),
            mergedInitialDone,
            JSON.stringify(mergedSeenVins),
            JSON.stringify(mergedSchedVins),
            mergedFullScan || null,
            localStamp > rgStamp ? localStamp : rgStamp,
            String(rg.id)
          );
          localChanged = true;
        }
      }
    }

    // 3. Merge remote matches for active guests (rejecting pre-edit, non-matching, or website-delisted vehicles)
    const activeGuestRows = db.prepare('SELECT * FROM guests').all();
    const activeGuestsById = new Map(
      activeGuestRows.map((row) => [row.id, mapGuestRow(row)])
    );

    const isMatchDelistedOrStale = (
      vinRaw,
      seenIso,
      mergedGuest,
      matchedTarget,
      { isManuallyLinkedSelected = false } = {}
    ) => {
      const upperVin = String(vinRaw || '').trim().toUpperCase();
      const seen = String(seenIso || '').trim();
      if (upperVin) {
        const delistedIso = delistedVinMap.get(upperVin) || '';
        if (delistedIso) {
          if (!seen || seen <= delistedIso) {
            return true;
          }
          // Vehicle was seen on prestonmotor.com AFTER the delisted timestamp (relisted)
          delistedVinMap.delete(upperVin);
          deleteDelistedVinStmt.run(upperVin);
        }
      }
      if (isManuallyLinkedSelected) {
        return false;
      }
      const guestScan = String(mergedGuest?.lastFullScanAt || '');
      const targetScan = String(matchedTarget?.lastSearchedAt || '');
      const scanCutoff = targetScan > guestScan ? targetScan : guestScan;
      if (scanCutoff && seen && seen < scanCutoff) {
        return true;
      }
      return false;
    };

    const existingMatches = db.prepare('SELECT * FROM matches').all();
    const delMatchByIdStmt = db.prepare('DELETE FROM matches WHERE id = ?');
    const localMatchMap = new Map();

    // Prune any existing local matches that no longer satisfy criteria OR were removed from prestonmotor.com
    for (const mRow of existingMatches) {
      const mergedGuest = activeGuestsById.get(mRow.guest_id);
      if (!mergedGuest) {
        delMatchByIdStmt.run(mRow.id);
        localChanged = true;
        continue;
      }
      const mappedLocal = mapMatchRow(mRow);
      if (mappedLocal.isThirdPartyCandidate && !mappedLocal.isSelectedCandidate) {
        delMatchByIdStmt.run(mRow.id);
        localChanged = true;
        continue;
      }
      const matchedTarget = resolveMatchingTargetForStoredMatch(mappedLocal, mergedGuest);
      if (!matchedTarget) {
        delMatchByIdStmt.run(mRow.id);
        localChanged = true;
        continue;
      }
      const localSeen = mRow.last_seen_at || mRow.found_at || '';
      const localIsManualSelected =
        Boolean(mappedLocal.isManuallyLinked) && Boolean(mappedLocal.isSelectedCandidate);
      if (
        !mappedLocal.isThirdPartyCandidate &&
        isMatchDelistedOrStale(mRow.vin, localSeen, mergedGuest, matchedTarget, {
          isManuallyLinkedSelected: localIsManualSelected,
        })
      ) {
        delMatchByIdStmt.run(mRow.id);
        localChanged = true;
        continue;
      }
      localMatchMap.set(`${mRow.guest_id}::${mRow.vin}`, mRow);
    }

    const upsertMatchStmt = db.prepare(`
      INSERT INTO matches (
        id, guest_id, vin, stock_number, title, year, make, model, trim, condition,
        price, msrp, dealer_fee, location, mileage, drivetrain, transmission, engine,
        doors, bed_length, body_style, comments_summary,
        exterior_color, interior_color, photo_url, listing_url,
        matched_features_json, all_highlights_json, agent_summary, match_score,
        found_at, search_slot, last_seen_at, target_id, target_label,
        is_selected_candidate, selected_at, selected_updated_at,
        is_on_recall_watch, recall_watch_added_at, recall_watch_updated_at,
        recall_watch_status, recall_watch_summary, recall_watch_campaigns_json,
        recall_watch_last_checked_at, recall_watch_fix_notified_at,
        is_third_party_candidate, is_manually_linked, source_website
      ) VALUES (
        @id, @guest_id, @vin, @stock_number, @title, @year, @make, @model, @trim, @condition,
        @price, @msrp, @dealer_fee, @location, @mileage, @drivetrain, @transmission, @engine,
        @doors, @bed_length, @body_style, @comments_summary,
        @exterior_color, @interior_color, @photo_url, @listing_url,
        @matched_features_json, @all_highlights_json, @agent_summary, @match_score,
        @found_at, @search_slot, @last_seen_at, @target_id, @target_label,
        @is_selected_candidate, @selected_at, @selected_updated_at,
        @is_on_recall_watch, @recall_watch_added_at, @recall_watch_updated_at,
        @recall_watch_status, @recall_watch_summary, @recall_watch_campaigns_json,
        @recall_watch_last_checked_at, @recall_watch_fix_notified_at,
        @is_third_party_candidate, @is_manually_linked, @source_website
      )
      ON CONFLICT(guest_id, vin) DO UPDATE SET
        price = excluded.price,
        msrp = excluded.msrp,
        dealer_fee = excluded.dealer_fee,
        location = excluded.location,
        mileage = excluded.mileage,
        transmission = CASE WHEN excluded.transmission != '' THEN excluded.transmission ELSE matches.transmission END,
        doors = CASE WHEN excluded.doors != '' THEN excluded.doors ELSE matches.doors END,
        bed_length = CASE WHEN excluded.bed_length != '' THEN excluded.bed_length ELSE matches.bed_length END,
        body_style = CASE WHEN excluded.body_style != '' THEN excluded.body_style ELSE matches.body_style END,
        comments_summary = CASE WHEN excluded.comments_summary != '' THEN excluded.comments_summary ELSE matches.comments_summary END,
        photo_url = excluded.photo_url,
        listing_url = excluded.listing_url,
        matched_features_json = excluded.matched_features_json,
        all_highlights_json = excluded.all_highlights_json,
        agent_summary = excluded.agent_summary,
        match_score = excluded.match_score,
        found_at = CASE
          WHEN excluded.found_at < matches.found_at THEN excluded.found_at
          ELSE matches.found_at
        END,
        last_seen_at = excluded.last_seen_at,
        target_id = CASE
          WHEN excluded.target_id != '' THEN excluded.target_id
          ELSE matches.target_id
        END,
        target_label = CASE
          WHEN excluded.target_label != '' THEN excluded.target_label
          ELSE matches.target_label
        END,
        is_selected_candidate = excluded.is_selected_candidate,
        selected_at = excluded.selected_at,
        selected_updated_at = excluded.selected_updated_at,
        is_on_recall_watch = excluded.is_on_recall_watch,
        recall_watch_added_at = excluded.recall_watch_added_at,
        recall_watch_updated_at = excluded.recall_watch_updated_at,
        recall_watch_status = excluded.recall_watch_status,
        recall_watch_summary = excluded.recall_watch_summary,
        recall_watch_campaigns_json = excluded.recall_watch_campaigns_json,
        recall_watch_last_checked_at = excluded.recall_watch_last_checked_at,
        recall_watch_fix_notified_at = excluded.recall_watch_fix_notified_at,
        is_third_party_candidate = MAX(matches.is_third_party_candidate, excluded.is_third_party_candidate),
        is_manually_linked = MAX(COALESCE(matches.is_manually_linked, 0), excluded.is_manually_linked),
        source_website = CASE WHEN excluded.source_website != '' THEN excluded.source_website ELSE matches.source_website END
    `);

    const updateSelectionOnlyStmt = db.prepare(`
      UPDATE matches
         SET is_selected_candidate = ?, selected_at = ?, selected_updated_at = ?,
             is_on_recall_watch = ?, recall_watch_added_at = ?, recall_watch_updated_at = ?,
             recall_watch_status = ?, recall_watch_summary = ?, recall_watch_campaigns_json = ?,
             recall_watch_last_checked_at = ?, recall_watch_fix_notified_at = ?,
             is_manually_linked = MAX(COALESCE(is_manually_linked, 0), ?)
       WHERE guest_id = ? AND vin = ?
    `);

    const remoteMatches = Array.isArray(remote.matches) ? remote.matches : [];
    for (const rm of remoteMatches) {
      if (!rm || !rm.guestId || !rm.vin) continue;
      const mergedGuest = activeGuestsById.get(rm.guestId);
      if (!mergedGuest) continue;

      const rawRmSource = String(rm.sourceWebsite || '').trim();
      const rmIsThirdParty =
        Boolean(rm.isThirdPartyCandidate) ||
        (Boolean(rawRmSource) && !rawRmSource.toLowerCase().includes('prestonmotor.com'));
      const rmIsManuallyLinked = Boolean(rm.isManuallyLinked);
      if (rmIsThirdParty && !rm.isSelectedCandidate) {
        // If remote unselected a third-party candidate, check if remote timestamp wins below; if not locally present, skip
        const keyCheck = `${rm.guestId}::${rm.vin}`;
        if (!localMatchMap.has(keyCheck)) continue;
      }

      const key = `${rm.guestId}::${rm.vin}`;
      const existing = localMatchMap.get(key);
      const rmSeen = rm.lastSeenAt || rm.foundAt || '';

      // Reject remote matches that do not satisfy the guest's current search criteria (unless manually linked & selected)
      const matchedTarget = resolveMatchingTargetForStoredMatch(rm, mergedGuest);
      if (!matchedTarget && !existing) {
        localChanged = true;
        continue;
      }

      const rmIsManualSelected = rmIsManuallyLinked && Boolean(rm.isSelectedCandidate);
      // Reject remote matches for Preston vehicles no longer on prestonmotor.com
      if (
        !rmIsThirdParty &&
        matchedTarget &&
        isMatchDelistedOrStale(rm.vin, rmSeen, mergedGuest, matchedTarget, {
          isManuallyLinkedSelected: rmIsManualSelected,
        })
      ) {
        localChanged = true;
        continue;
      }

      // Also reject deleted pre-edit matches whose lastSeenAt predates a search edit
      if (!existing && matchedTarget) {
        const rmTid = String(rm.targetId || '').trim();
        const guestTargets = mergedGuest.vehicleTargets || [];
        if (
          !rmIsManualSelected &&
          rmTid &&
          guestTargets.length > 1 &&
          !guestTargets.some((t) => t.id === rmTid)
        ) {
          localChanged = true;
          continue;
        }
        const targetCutoff = String(
          matchedTarget.criteriaUpdatedAt || mergedGuest.criteriaUpdatedAt || ''
        );
        if (
          !rmIsThirdParty &&
          !rmIsManualSelected &&
          targetCutoff &&
          rmSeen &&
          rmSeen < targetCutoff
        ) {
          localChanged = true;
          continue;
        }
      }

      const rmSelUpdated = String(rm.selectedUpdatedAt || rm.selectedAt || '');
      const locSelUpdated = String(existing?.selected_updated_at || existing?.selected_at || '');
      const remoteSelectionWins =
        !existing ||
        (rmSelUpdated && rmSelUpdated >= locSelUpdated) ||
        (!locSelUpdated && Boolean(rm.isSelectedCandidate));
      const mergedIsSelected = remoteSelectionWins
        ? rm.isSelectedCandidate
          ? 1
          : 0
        : existing?.is_selected_candidate
          ? 1
          : 0;
      const mergedSelectedAt = remoteSelectionWins
        ? rm.selectedAt
          ? String(rm.selectedAt)
          : null
        : existing?.selected_at || null;
      const mergedSelectedUpdatedAt = remoteSelectionWins
        ? rmSelUpdated || null
        : locSelUpdated || null;
      const mergedIsManuallyLinked =
        rmIsManuallyLinked || Boolean(existing?.is_manually_linked) ? 1 : 0;

      const rmRwUpdated = String(rm.recallWatchUpdatedAt || rm.recallWatchAddedAt || '');
      const locRwUpdated = String(
        existing?.recall_watch_updated_at || existing?.recall_watch_added_at || ''
      );
      const remoteRwWins =
        !existing ||
        (rmRwUpdated && rmRwUpdated >= locRwUpdated) ||
        (!locRwUpdated && Boolean(rm.isOnRecallWatch));
      const mergedIsOnRw = remoteRwWins
        ? rm.isOnRecallWatch
          ? 1
          : 0
        : existing?.is_on_recall_watch
          ? 1
          : 0;
      const mergedRwAddedAt = remoteRwWins
        ? rm.recallWatchAddedAt
          ? String(rm.recallWatchAddedAt)
          : null
        : existing?.recall_watch_added_at || null;
      const mergedRwUpdatedAt = remoteRwWins ? rmRwUpdated || null : locRwUpdated || null;
      const mergedRwStatus = remoteRwWins
        ? String(rm.recallWatchStatus || '')
        : String(existing?.recall_watch_status || '');
      const mergedRwSummary = remoteRwWins
        ? String(rm.recallWatchSummary || '')
        : String(existing?.recall_watch_summary || '');
      const mergedRwCampaignsJson = remoteRwWins
        ? JSON.stringify(Array.isArray(rm.recallWatchCampaigns) ? rm.recallWatchCampaigns : [])
        : String(existing?.recall_watch_campaigns_json || '[]');
      const mergedRwCheckedAt = remoteRwWins
        ? rm.recallWatchLastCheckedAt
          ? String(rm.recallWatchLastCheckedAt)
          : null
        : existing?.recall_watch_last_checked_at || null;
      const mergedRwNotifiedAt = mergedIsOnRw
        ? String(rm.recallWatchFixNotifiedAt || existing?.recall_watch_fix_notified_at || '') ||
          null
        : null;

      if (!existing || rmSeen > (existing.last_seen_at || '')) {
        upsertMatchStmt.run({
          id: String(rm.id || crypto.randomUUID()),
          guest_id: String(rm.guestId),
          vin: String(rm.vin),
          stock_number: String(rm.stockNumber || ''),
          title: String(rm.title || ''),
          year: rm.year != null ? Number(rm.year) : null,
          make: String(rm.make || ''),
          model: String(rm.model || ''),
          trim: String(rm.trim || ''),
          condition: String(rm.condition || ''),
          price: rm.price != null ? Number(rm.price) : null,
          msrp: rm.msrp != null ? Number(rm.msrp) : null,
          dealer_fee: rm.dealerFee != null ? Number(rm.dealerFee) : null,
          location: String(rm.location || 'Preston Automotive Group'),
          mileage: rm.mileage != null ? Number(rm.mileage) : 0,
          drivetrain: String(rm.drivetrain || ''),
          transmission: String(rm.transmission || ''),
          engine: String(rm.engine || ''),
          doors: String(rm.doors || ''),
          bed_length: String(rm.bedLength || ''),
          body_style: String(rm.bodyStyle || ''),
          comments_summary: String(rm.commentsSummary || ''),
          exterior_color: String(rm.exteriorColor || ''),
          interior_color: String(rm.interiorColor || ''),
          photo_url: String(rm.photoUrl || ''),
          listing_url: String(rm.listingUrl || 'https://www.prestonmotor.com'),
          matched_features_json: JSON.stringify(
            Array.isArray(rm.matchedFeatures) ? rm.matchedFeatures : []
          ),
          all_highlights_json: JSON.stringify(
            Array.isArray(rm.allHighlights) ? rm.allHighlights.slice(0, 8) : []
          ),
          agent_summary: String(rm.agentSummary || ''),
          match_score: rm.matchScore != null ? Number(rm.matchScore) : 85,
          found_at: String(rm.foundAt || rmSeen || new Date().toISOString()),
          search_slot: String(rm.searchSlot || 'Cloud Sync'),
          last_seen_at: String(rmSeen || new Date().toISOString()),
          target_id: String(rm.targetId || matchedTarget?.id || ''),
          target_label: String(rm.targetLabel || ''),
          is_selected_candidate: mergedIsSelected,
          selected_at: mergedSelectedAt,
          selected_updated_at: mergedSelectedUpdatedAt,
          is_on_recall_watch: mergedIsOnRw,
          recall_watch_added_at: mergedRwAddedAt,
          recall_watch_updated_at: mergedRwUpdatedAt,
          recall_watch_status: mergedRwStatus,
          recall_watch_summary: mergedRwSummary,
          recall_watch_campaigns_json: mergedRwCampaignsJson,
          recall_watch_last_checked_at: mergedRwCheckedAt,
          recall_watch_fix_notified_at: mergedRwNotifiedAt,
          is_third_party_candidate: rmIsThirdParty ? 1 : 0,
          is_manually_linked: mergedIsManuallyLinked,
          source_website: String(rm.sourceWebsite || ''),
        });
        localChanged = true;
      } else if (
        (rmSelUpdated && rmSelUpdated > locSelUpdated) ||
        (rmRwUpdated && rmRwUpdated > locRwUpdated) ||
        (rmIsManuallyLinked && !existing.is_manually_linked)
      ) {
        updateSelectionOnlyStmt.run(
          mergedIsSelected,
          mergedSelectedAt,
          mergedSelectedUpdatedAt,
          mergedIsOnRw,
          mergedRwAddedAt,
          mergedRwUpdatedAt,
          mergedRwStatus,
          mergedRwSummary,
          mergedRwCampaignsJson,
          mergedRwCheckedAt,
          mergedRwNotifiedAt,
          mergedIsManuallyLinked,
          String(rm.guestId),
          String(rm.vin)
        );
        localChanged = true;
      }
    }

    // Sweep any unselected third-party matches or unselected manual non-criteria matches
    const postMergeRows = db.prepare('SELECT * FROM matches').all();
    for (const pmRow of postMergeRows) {
      const mappedPm = mapMatchRow(pmRow);
      if (mappedPm.isThirdPartyCandidate && !mappedPm.isSelectedCandidate) {
        delMatchByIdStmt.run(pmRow.id);
        localChanged = true;
        continue;
      }
      const pmGuest = activeGuestsById.get(pmRow.guest_id);
      if (!pmGuest || !resolveMatchingTargetForStoredMatch(mappedPm, pmGuest)) {
        delMatchByIdStmt.run(pmRow.id);
        localChanged = true;
      }
    }

    // 4. Merge settings if remote provides non-empty values
    if (remote.settings && typeof remote.settings === 'object') {
      if (remote.settings.geminiApiKey && !getSetting('gemini_api_key')) {
        setSetting('gemini_api_key', String(remote.settings.geminiApiKey).trim());
        localChanged = true;
      }
      if (remote.settings.geminiModel) {
        setSetting('gemini_model', String(remote.settings.geminiModel).trim());
      }
      if (remote.settings.timezone) {
        setSetting('timezone', String(remote.settings.timezone).trim());
      }
      if (
        remote.settings.calendarPermissionGranted === true ||
        remote.settings.keepCalendarPermissionPermanently === true
      ) {
        if (
          getSetting('calendar_permission_granted') !== '1' ||
          getSetting('calendar_permission_permanent') !== '1'
        ) {
          setSetting('calendar_permission_granted', '1');
          setSetting('calendar_permission_permanent', '1');
          setSetting('calendar_prompt_dismissed', '1');
          localChanged = true;
        }
      } else if (
        remote.settings.calendarPromptDismissed === true &&
        getSetting('calendar_prompt_dismissed') !== '1'
      ) {
        setSetting('calendar_prompt_dismissed', '1');
        localChanged = true;
      }
    }

    db.exec('COMMIT');
  } catch (err) {
    try {
      db.exec('ROLLBACK');
    } catch {}
    throw err;
  }

  if (Array.isArray(remote.backups) && remote.backups.length > 0) {
    try {
      mergeRemoteBackupsIntoLocal(remote.backups);
    } catch {}
  }

  const totalGuests = db.prepare('SELECT COUNT(*) AS c FROM guests').get()?.c || 0;
  const totalMatches = db.prepare('SELECT COUNT(*) AS c FROM matches').get()?.c || 0;
  return { mergedGuests: totalGuests, mergedMatches: totalMatches, localChanged };
}

// --- Google Drive REST v3 Helpers (when Bearer token is supplied by Google SSO) ---

async function findDriveFileWithBearer(accessToken) {
  const q = encodeURIComponent(`name = '${DRIVE_SYNC_FILENAME}' and trashed = false`);
  const url = `https://www.googleapis.com/drive/v3/files?q=${q}&spaces=drive&fields=files(id,name,modifiedTime)&orderBy=modifiedTime%20desc&pageSize=5`;
  const res = await fetch(url, {
    headers: { Authorization: `Bearer ${accessToken}` },
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) {
    throw new Error(`Drive search HTTP ${res.status}`);
  }
  const data = await res.json();
  return data?.files?.[0] || null;
}

async function downloadDriveFileWithBearer(accessToken, fileId) {
  const url = `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media`;
  const res = await fetch(url, {
    headers: { Authorization: `Bearer ${accessToken}` },
    signal: AbortSignal.timeout(20000),
  });
  if (!res.ok) {
    throw new Error(`Drive download HTTP ${res.status}`);
  }
  return res.json();
}

async function uploadDriveFileWithBearer(accessToken, existingFileId, snapshotObj) {
  const jsonBody = JSON.stringify(snapshotObj);
  if (existingFileId) {
    const url = `https://www.googleapis.com/upload/drive/v3/files/${encodeURIComponent(
      existingFileId
    )}?uploadType=media`;
    const res = await fetch(url, {
      method: 'PATCH',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: jsonBody,
      signal: AbortSignal.timeout(25000),
    });
    if (!res.ok) throw new Error(`Drive update HTTP ${res.status}`);
    return res.json();
  }

  const boundary = `preston_sync_${Date.now()}`;
  const metadata = JSON.stringify({
    name: DRIVE_SYNC_FILENAME,
    mimeType: 'application/json',
    description: 'Preston Motor Guest Scout multi-device search & vehicle match sync file',
  });
  const multipart =
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n` +
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${jsonBody}\r\n` +
    `--${boundary}--`;

  const res = await fetch(
    'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,modifiedTime',
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': `multipart/related; boundary=${boundary}`,
      },
      body: multipart,
      signal: AbortSignal.timeout(25000),
    }
  );
  if (!res.ok) throw new Error(`Drive create HTTP ${res.status}`);
  return res.json();
}

// --- Connected gdrive CLI Helpers (for seamless cloud workspace Drive sync) ---

async function findGdriveCliFileId() {
  if (cachedGdriveFileId) {
    try {
      await execFileAsync('gdrive', ['readonly', 'info', cachedGdriveFileId, '--json'], {
        timeout: 10000,
      });
      return cachedGdriveFileId;
    } catch {
      cachedGdriveFileId = '';
    }
  }

  const { stdout } = await execFileAsync(
    'gdrive',
    ['readonly', 'search', '--name-contains', DRIVE_SYNC_FILENAME, '--json'],
    { timeout: 15000 }
  );
  const parsed = JSON.parse(stdout || '[]');
  const list = Array.isArray(parsed) ? parsed : parsed?.files || [];
  const exact = list.find((f) => f?.name === DRIVE_SYNC_FILENAME && !f?.trashed);
  if (exact?.id) {
    cachedGdriveFileId = exact.id;
    setSetting('drive_sync_file_id', cachedGdriveFileId);
    return cachedGdriveFileId;
  }
  return '';
}

async function pullViaGdriveCli() {
  const fileId = await findGdriveCliFileId();
  if (!fileId) return null;
  const tmpFile = path.join(os.tmpdir(), `preston_pull_${Date.now()}_${process.pid}.json`);
  try {
    await execFileAsync('gdrive', ['readonly', 'download', fileId, '--out', tmpFile], {
      timeout: 20000,
    });
    const raw = fs.readFileSync(tmpFile, 'utf8');
    return JSON.parse(raw);
  } finally {
    try {
      fs.unlinkSync(tmpFile);
    } catch {}
  }
}

async function pushViaGdriveCli(snapshotObj) {
  let fileId = await findGdriveCliFileId();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'preston-drive-'));
  const tmpPath = path.join(tmpDir, DRIVE_SYNC_FILENAME);
  try {
    fs.writeFileSync(tmpPath, JSON.stringify(snapshotObj), 'utf8');
    if (fileId) {
      await execFileAsync(
        'gdrive',
        ['mutate', 'update', fileId, tmpPath, '--mime-type', 'application/json'],
        { timeout: 25000 }
      );
    } else {
      const { stdout } = await execFileAsync(
        'gdrive',
        ['mutate', 'upload', tmpPath, '--mime-type', 'application/json'],
        { timeout: 25000 }
      );
      try {
        const uploaded = JSON.parse(stdout || '{}');
        if (uploaded?.id) {
          fileId = uploaded.id;
        }
      } catch {}
      if (!fileId) {
        fileId = await findGdriveCliFileId();
      }
      if (fileId) {
        cachedGdriveFileId = fileId;
        setSetting('drive_sync_file_id', fileId);
      }
    }
    return fileId;
  } finally {
    try {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    } catch {}
  }
}

/**
 * Queries Google Drive on app open (pull + conflict-free merge) and ensures Google Drive
 * holds the complete up-to-date multi-device snapshot.
 */
export async function queryAndSyncWithGoogleDrive({
  bearerToken = '',
  pushAfterMerge = true,
  deviceLabel = 'Preston Guest Scout Web',
} = {}) {
  if (syncInFlight) return syncInFlight;

  syncInFlight = (async () => {
    try {
      lastSyncError = null;
      if (bearerToken) {
        const remoteFile = await findDriveFileWithBearer(bearerToken);
        if (remoteFile?.id) {
          const remoteJson = await downloadDriveFileWithBearer(bearerToken, remoteFile.id);
          mergeRemoteSnapshotIntoLocal(remoteJson);
          if (pushAfterMerge) {
            const merged = exportLocalSnapshot(deviceLabel);
            await uploadDriveFileWithBearer(bearerToken, remoteFile.id, merged);
            lastPushedAt = merged.updatedAt;
          }
        } else {
          const initial = exportLocalSnapshot(deviceLabel);
          const created = await uploadDriveFileWithBearer(bearerToken, null, initial);
          if (created?.id) setSetting('drive_sync_file_id', created.id);
          lastPushedAt = initial.updatedAt;
        }
        lastSyncedAt = new Date().toISOString();
        return { ok: true, mode: 'google-sso-bearer', lastSyncedAt, lastPushedAt };
      }

      const cli = await checkGdriveCliAvailable();
      if (!cli.available) {
        return { ok: false, mode: 'unauthenticated', reason: 'Not signed in to Google Drive yet.' };
      }

      const remoteJson = await pullViaGdriveCli();
      if (remoteJson) {
        mergeRemoteSnapshotIntoLocal(remoteJson);
      }
      if (pushAfterMerge || !remoteJson) {
        const snapshot = exportLocalSnapshot(deviceLabel);
        await pushViaGdriveCli(snapshot);
        lastPushedAt = snapshot.updatedAt;
      }
      lastSyncedAt = new Date().toISOString();
      return {
        ok: true,
        mode: 'connected-google-drive',
        fileId: cachedGdriveFileId,
        lastSyncedAt,
        lastPushedAt,
      };
    } catch (err) {
      lastSyncError = err.message;
      return { ok: false, error: err.message };
    } finally {
      syncInFlight = null;
    }
  })();

  return syncInFlight;
}

/**
 * Automatically saves the latest guest & vehicle search info to Google Drive in the background
 * whenever guests, matches, or settings change.
 */
export function scheduleAutoSaveToGoogleDrive(bearerToken = '') {
  if (autoPushTimer) clearTimeout(autoPushTimer);
  autoPushTimer = setTimeout(() => {
    queryAndSyncWithGoogleDrive({
      bearerToken,
      pushAfterMerge: true,
      deviceLabel: 'Preston Guest Scout Auto-Save',
    }).catch((err) => console.error('[DriveSync] Auto-save error:', err.message));
  }, 600);
}

export async function getDriveSyncStatus() {
  const cli = await checkGdriveCliAvailable();
  return {
    connectedDriveAvailable: cli.available,
    connectedAccountEmail: cli.email || '',
    connectedAccountName: cli.displayName || '',
    connectedAccountPhotoUrl: cli.photoUrl || '',
    fileName: DRIVE_SYNC_FILENAME,
    fileId: cachedGdriveFileId || getSetting('drive_sync_file_id') || '',
    googleWebClientId: getEffectiveWebOAuthClientId(),
    lastSyncedAt,
    lastPushedAt,
    lastSyncError,
  };
}
