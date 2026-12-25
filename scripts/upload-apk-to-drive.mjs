#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

const CANONICAL_ROOT_FILE_ID = '1_pYNQxbjzKiKi3-LZqGa7OQGS5Ky-eFu';
const KNOWN_FOLDER_CANONICAL_FILE_ID = '1xRgQx7LCMfr8G_P02WEfHVztzii48wgX';
const KNOWN_RELEASES_FOLDER_ID = '1uc4-J2i0r7CYVTpQMw1i261kpTv_Jm6w';
const APP_FOLDER_NAME = 'Preston Guest Scout';
const RELEASES_SUBFOLDER_NAME = 'APK Releases';
const APK_MIME = 'application/vnd.android.package-archive';

function sleepSync(ms) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

function runGdrive(args, maxRetries = 4) {
  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    try {
      const out = execFileSync('gdrive', args, {
        encoding: 'utf8',
        maxBuffer: 16 * 1024 * 1024,
      });
      return out.trim();
    } catch (err) {
      const stderr = String(err?.stderr || err?.message || '');
      const isRateLimit =
        stderr.includes('rateLimitExceeded') ||
        stderr.includes('RATE_LIMIT_EXCEEDED') ||
        stderr.includes('Quota exceeded');
      if (isRateLimit && attempt < maxRetries) {
        const waitMs = (attempt + 1) * 15000;
        console.warn(
          `[Drive APK Upload] Drive API rate limit hit, retrying in ${waitMs / 1000}s (attempt ${attempt + 1}/${maxRetries})...`
        );
        sleepSync(waitMs);
        continue;
      }
      throw err;
    }
  }
  return '';
}

function readPubspecVersion() {
  const pubspecPath = path.join(repoRoot, 'flutter_app', 'pubspec.yaml');
  if (!fs.existsSync(pubspecPath)) return '1.0.0';
  const raw = fs.readFileSync(pubspecPath, 'utf8');
  const m = raw.match(/^version:\s*([^\s+]+)/m);
  return m ? m[1].trim() : '1.0.0';
}

function resolveApkPath() {
  const candidates = [
    path.join(repoRoot, 'releases', 'preston-guest-scout.apk'),
    path.join(repoRoot, 'preston-guest-scout.apk'),
    path.join(
      repoRoot,
      'flutter_app',
      'build',
      'app',
      'outputs',
      'flutter-apk',
      'app-release.apk'
    ),
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error('No built APK found to upload to Google Drive.');
}

function ensureFolder(name, parentId = null) {
  const searchArgs = [
    'readonly',
    'search',
    '--name-exact',
    name,
    '--type',
    'folder',
    '--json',
  ];
  if (parentId) {
    searchArgs.push('--parent-id', parentId);
  }
  const existing = JSON.parse(runGdrive(searchArgs) || '[]');
  const match = Array.isArray(existing)
    ? existing.find((item) => item?.name === name && !item?.trashed)
    : null;
  if (match?.id) return match.id;

  const mkdirArgs = ['mutate', 'mkdir', name, '--json'];
  if (parentId) {
    mkdirArgs.push('--parent', parentId);
  }
  const createdRaw = runGdrive(mkdirArgs);
  try {
    const parsed = JSON.parse(createdRaw);
    if (parsed?.id) return parsed.id;
  } catch {}
  const idMatch = createdRaw.match(/([A-Za-z0-9_-]{20,})/);
  if (idMatch) return idMatch[1];
  throw new Error(`Unable to resolve created folder ID for ${name}`);
}

function main() {
  const apkPath = resolveApkPath();
  const version = readPubspecVersion();
  const now = new Date();
  const pad = (n) => String(n).padStart(2, '0');
  const stamp = `${now.getUTCFullYear()}-${pad(now.getUTCMonth() + 1)}-${pad(
    now.getUTCDate()
  )}_${pad(now.getUTCHours())}-${pad(now.getUTCMinutes())}`;

  console.log(`[Drive APK Upload] Updating canonical APK (${CANONICAL_ROOT_FILE_ID})...`);
  runGdrive([
    'mutate',
    'update',
    CANONICAL_ROOT_FILE_ID,
    apkPath,
    '--mime-type',
    APK_MIME,
  ]);

  let updatedKnownFolderFile = false;
  if (KNOWN_FOLDER_CANONICAL_FILE_ID) {
    try {
      console.log(
        `[Drive APK Upload] Updating ${APP_FOLDER_NAME}/preston-guest-scout.apk (${KNOWN_FOLDER_CANONICAL_FILE_ID})...`
      );
      runGdrive([
        'mutate',
        'update',
        KNOWN_FOLDER_CANONICAL_FILE_ID,
        apkPath,
        '--mime-type',
        APK_MIME,
      ]);
      updatedKnownFolderFile = true;
    } catch {}
  }

  let releasesFolderId = KNOWN_RELEASES_FOLDER_ID;
  if (!updatedKnownFolderFile || !releasesFolderId) {
    const appFolderId = ensureFolder(APP_FOLDER_NAME);
    releasesFolderId = ensureFolder(RELEASES_SUBFOLDER_NAME, appFolderId);

    if (!updatedKnownFolderFile) {
      const folderCanonicalList = JSON.parse(
        runGdrive([
          'readonly',
          'search',
          '--name-exact',
          'preston-guest-scout.apk',
          '--parent-id',
          appFolderId,
          '--json',
        ]) || '[]'
      );
      const folderCanonical = Array.isArray(folderCanonicalList)
        ? folderCanonicalList.find((f) => f?.name === 'preston-guest-scout.apk')
        : null;

      if (folderCanonical?.id) {
        console.log(
          `[Drive APK Upload] Updating ${APP_FOLDER_NAME}/preston-guest-scout.apk (${folderCanonical.id})...`
        );
        runGdrive([
          'mutate',
          'update',
          folderCanonical.id,
          apkPath,
          '--mime-type',
          APK_MIME,
        ]);
      } else {
        console.log(
          `[Drive APK Upload] Uploading ${APP_FOLDER_NAME}/preston-guest-scout.apk...`
        );
        runGdrive([
          'mutate',
          'upload',
          apkPath,
          '--parent',
          appFolderId,
          '--mime-type',
          APK_MIME,
        ]);
      }
    }
  }

  const versionedName = `preston-guest-scout-v${version}-${stamp}.apk`;
  const tmpVersionedPath = path.join('/tmp', versionedName);
  fs.copyFileSync(apkPath, tmpVersionedPath);
  try {
    console.log(
      `[Drive APK Upload] Uploading versioned copy ${APP_FOLDER_NAME}/${RELEASES_SUBFOLDER_NAME}/${versionedName}...`
    );
    runGdrive([
      'mutate',
      'upload',
      tmpVersionedPath,
      '--parent',
      releasesFolderId,
      '--mime-type',
      APK_MIME,
    ]);
  } finally {
    fs.rmSync(tmpVersionedPath, { force: true });
  }

  const info = JSON.parse(
    runGdrive(['readonly', 'info', CANONICAL_ROOT_FILE_ID, '--json'])
  );
  console.log(
    `[Drive APK Upload] Complete! Canonical APK: ${info.name} (${info.size} bytes) -> ${info.webViewLink}`
  );
}

main();
