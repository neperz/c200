import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

export interface HubSettings {
  cameraName: string;
  cameraIp: string;
  rtspPort: number;
  onvifPort: number;
  streamPath: 'stream1' | 'stream2';
  keyFilePath: string;
  cameraUser?: string;
  cameraPass?: string;
  recordingEnabled: boolean;
  segmentSeconds: number;
  retentionDays: number;
  maxStorageGb: number;
  geminiApiKey: string;
  geminiModel: string;
  whatsappDefaultNumber: string;
  smtpHost: string;
  smtpPort: number;
  smtpSecure: boolean;
  smtpUser: string;
  smtpPass: string;
  emailDefaultTo: string;
}

export const HUB_ROOT = path.resolve(import.meta.dirname, '..');
export const DATA_DIR = path.join(HUB_ROOT, 'data');
export const RECORDINGS_DIR = path.join(DATA_DIR, 'recordings');
export const SNAPSHOTS_DIR = path.join(DATA_DIR, 'snapshots');
export const THUMBS_DIR = path.join(DATA_DIR, 'thumbs');
export const SETTINGS_FILE = path.join(DATA_DIR, 'settings.json');
export const SUMMARIES_FILE = path.join(DATA_DIR, 'summaries.json');

for (const dir of [DATA_DIR, RECORDINGS_DIR, SNAPSHOTS_DIR, THUMBS_DIR]) {
  fs.mkdirSync(dir, { recursive: true });
}

const DEFAULT_SETTINGS: HubSettings = {
  cameraName: 'Tapo C200',
  cameraIp: '192.168.15.113',
  rtspPort: 554,
  onvifPort: 2020,
  streamPath: 'stream2',
  keyFilePath: path.join(os.homedir(), 'c200.key'),
  recordingEnabled: true,
  segmentSeconds: 30,
  retentionDays: 7,
  maxStorageGb: 10,
  geminiApiKey: process.env.GEMINI_API_KEY ?? '',
  geminiModel: 'gemini-2.5-flash',
  whatsappDefaultNumber: '',
  smtpHost: 'smtp.gmail.com',
  smtpPort: 587,
  smtpSecure: false,
  smtpUser: '',
  smtpPass: '',
  emailDefaultTo: '',
};

export function loadSettings(): HubSettings {
  try {
    if (fs.existsSync(SETTINGS_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf-8')) as Partial<HubSettings>;
      return { ...DEFAULT_SETTINGS, ...parsed };
    }
  } catch {
    // fallback to default
  }
  return { ...DEFAULT_SETTINGS };
}

export function saveSettings(patch: Partial<HubSettings>): HubSettings {
  const current = loadSettings();
  const next: HubSettings = { ...current, ...patch };
  fs.writeFileSync(SETTINGS_FILE, JSON.stringify(next, null, 2), 'utf-8');
  return next;
}

export function getPublicSettings(): Omit<HubSettings, 'cameraPass' | 'smtpPass' | 'geminiApiKey'> & {
  hasCameraCreds: boolean;
  hasGeminiKey: boolean;
  hasSmtpPass: boolean;
  lanIp: string;
} {
  const s = loadSettings();
  const creds = resolveCameraCredentials(s);
  const { cameraPass: _cp, smtpPass: _sp, geminiApiKey: _gk, ...rest } = s;
  return {
    ...rest,
    hasCameraCreds: Boolean(creds.user && creds.pass),
    hasGeminiKey: Boolean(s.geminiApiKey.trim()),
    hasSmtpPass: Boolean(s.smtpPass.trim()),
    lanIp: getLanIp(),
  };
}

export function resolveCameraCredentials(settings = loadSettings()): { user: string; pass: string } {
  if (settings.cameraUser && settings.cameraPass) {
    return { user: settings.cameraUser, pass: settings.cameraPass };
  }
  const candidates = [
    settings.keyFilePath,
    path.join(HUB_ROOT, '..', 'c200.key'),
    path.join(os.homedir(), 'c200.key'),
  ].filter(Boolean);

  for (const file of candidates) {
    try {
      if (fs.existsSync(file)) {
        const lines = fs
          .readFileSync(file, 'utf-8')
          .split(/\r?\n/)
          .map((l) => l.trim())
          .filter(Boolean);
        if (lines.length >= 2) {
          return { user: lines[0], pass: lines[1] };
        }
      }
    } catch {
      // try next candidate
    }
  }
  return { user: '', pass: '' };
}

export function getRtspUrl(settings = loadSettings(), streamOverride?: 'stream1' | 'stream2'): string {
  const { user, pass } = resolveCameraCredentials(settings);
  const u = encodeURIComponent(user);
  const p = encodeURIComponent(pass);
  const stream = streamOverride ?? settings.streamPath;
  return `rtsp://${u}:${p}@${settings.cameraIp}:${settings.rtspPort}/${stream}`;
}

export function getLanIp(): string {
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] ?? []) {
      if (net.family === 'IPv4' && !net.internal) {
        return net.address;
      }
    }
  }
  return '127.0.0.1';
}
