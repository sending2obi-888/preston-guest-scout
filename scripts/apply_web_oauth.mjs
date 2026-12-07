#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');
const configPath = path.join(repoRoot, 'config', 'web_oauth.json');

export function extractWebClientId(raw) {
  if (!raw) return '';
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed) return '';
    if (trimmed.startsWith('{')) {
      try {
        return extractWebClientId(JSON.parse(trimmed));
      } catch {
        // Fall through to regex extraction
      }
    }
    const match = trimmed.match(/([0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com)/);
    if (match) return match[1];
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
      return extractWebClientId(direct);
    }
  }
  return '';
}

const isMain =
  process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isMain) {
  const outPathArg = process.argv[2] || '';
  let baseCfg = {
    webClientId: '',
    authorizedJavaScriptOrigins: [
      'https://sending2obi-888.github.io',
      'http://localhost:8080',
    ],
    publicWebAppUrl: 'https://sending2obi-888.github.io/preston-guest-scout/',
  };
  try {
    if (fs.existsSync(configPath)) {
      const parsed = JSON.parse(fs.readFileSync(configPath, 'utf8'));
      baseCfg = { ...baseCfg, ...parsed };
    }
  } catch {}

  const envOverride = extractWebClientId(process.env.GOOGLE_WEB_OAUTH_CLIENT_ID || '');
  const resolvedId = envOverride || extractWebClientId(baseCfg);
  const resolvedAndroidId = extractWebClientId(
    process.env.GOOGLE_ANDROID_OAUTH_CLIENT_ID || baseCfg.androidClientId || ''
  );
  const finalPayload = {
    webClientId: resolvedId,
    ...(resolvedAndroidId ? { androidClientId: resolvedAndroidId } : {}),
    ...(baseCfg.androidPackageName ? { androidPackageName: baseCfg.androidPackageName } : {}),
    ...(baseCfg.androidSigningSha1 ? { androidSigningSha1: baseCfg.androidSigningSha1 } : {}),
    authorizedJavaScriptOrigins: baseCfg.authorizedJavaScriptOrigins || [
      'https://sending2obi-888.github.io',
      'http://localhost:8080',
    ],
    publicWebAppUrl:
      baseCfg.publicWebAppUrl ||
      'https://sending2obi-888.github.io/preston-guest-scout/',
  };

  if (outPathArg) {
    const absOut = path.resolve(process.cwd(), outPathArg);
    fs.mkdirSync(path.dirname(absOut), { recursive: true });
    fs.writeFileSync(absOut, JSON.stringify(finalPayload, null, 2) + '\n');
    console.log(
      `[OAuthConfig] Wrote ${absOut} (webClientId configured: ${Boolean(resolvedId)})`
    );
  } else {
    console.log(JSON.stringify(finalPayload, null, 2));
  }
}
