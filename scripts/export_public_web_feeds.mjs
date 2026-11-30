#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { fetchEntirePrestonInventory } from '../backend/preston_scraper.mjs';
import { scan2026NautilusHybridsRecallFree } from '../backend/nhtsa_recall_agent.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const outDir = process.argv[2]
  ? path.resolve(process.argv[2])
  : path.resolve(__dirname, '../flutter_app/web/data');

fs.mkdirSync(outDir, { recursive: true });

function compactVehicleForWeb(v) {
  const rawFull = String(v.fullCommentsSearchText || '');
  // Strip repetitive dealer legal disclaimers starting at "Price does not include" / "While great effort" while preserving 100% of factory equipment & packages!
  const cleanedFull = rawFull
    .replace(/(?:price does not include|while great effort is made|all prices? (?:and|exclude)|dealer not responsible|internet price includes)[\s\S]*$/i, '')
    .trim()
    .slice(0, 1200);

  return {
    ...v,
    commentsSummary: String(v.commentsSummary || '').slice(0, 650),
    fullCommentsSearchText: cleanedFull,
  };
}

console.log(`[PublicWebFeed] Fetching full live prestonmotor.com inventory...`);
const vehicles = await fetchEntirePrestonInventory({ forceRefresh: true });
if (!Array.isArray(vehicles) || vehicles.length === 0) {
  throw new Error('Fetched 0 vehicles from prestonmotor.com — aborting feed export.');
}

const compactVehicles = vehicles.map(compactVehicleForWeb);
const nowIso = new Date().toISOString();
const inventoryPayload = {
  generatedAt: nowIso,
  source: 'https://www.prestonmotor.com',
  totalVehicles: compactVehicles.length,
  vehicles: compactVehicles,
};

const invPath = path.join(outDir, 'preston_inventory.json');
fs.writeFileSync(invPath, JSON.stringify(inventoryPayload));
console.log(
  `[PublicWebFeed] Wrote ${compactVehicles.length} live vehicles to ${invPath} (${(
    fs.statSync(invPath).size /
    (1024 * 1024)
  ).toFixed(2)} MB)`
);

console.log(`[PublicWebFeed] Scanning 2026 Lincoln Nautilus Hybrid recall-free units...`);
try {
  const nautilusScan = await scan2026NautilusHybridsRecallFree({ forceRefresh: true });
  const nautilusPath = path.join(outDir, 'nautilus_hybrids_2026.json');
  fs.writeFileSync(nautilusPath, JSON.stringify(nautilusScan));
  console.log(
    `[PublicWebFeed] Wrote 2026 Nautilus Hybrid scan (${nautilusScan.recallFreeCount || 0} recall-free of ${nautilusScan.totalHybridsInStock || 0} hybrids) to ${nautilusPath}`
  );
} catch (err) {
  console.warn(`[PublicWebFeed] Warning during Nautilus Hybrid scan: ${err.message}`);
}
