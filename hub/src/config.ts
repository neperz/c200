import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

export interface CameraConfig {
  id: string;
  name: string;
  ip: string;
  rtspPort: number;
  onvifPort: number;
  streamPath: 'stream1' | 'stream2';
  user?: string;
  pass?: string;
  enabled: boolean;
}

export interface TvConfig {
  name: string;
  ip: string;
  mac: string;
  token: string;
}

export interface HubSettings {
  cameraName: string;
  cameraIp: string;
  rtspPort: number;
  onvifPort: number;
  streamPath: 'stream1' | 'stream2';
  cameras: CameraConfig[];
  keyFilePath: string;
  cameraUser?: string;
  cameraPass?: string;
  tapoCloudPass?: string;
  speakerVolume: number; // 20..250 (%)
  alarmArmed: boolean;
  alarmAutoSiren: boolean;
  alarmSound: 'siren' | 'dog' | 'voice';
  privacyMode: boolean;
  patrolEnabled: boolean;
  soundDetectionEnabled: boolean;
  tv: TvConfig;
  accessToken: string;
  recordingEnabled: boolean;
  recordingMode: 'motion' | 'continuous';
  motionSensitivity: 'low' | 'medium' | 'high';
  segmentSeconds: number;
  retentionDays: number;
  maxStorageGb: number;
  storageMode: 'local' | 'gdrive' | 'onedrive' | 'network';
  storagePath: string;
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
  cameras: [],
  keyFilePath: path.join(os.homedir(), 'c200.key'),
  speakerVolume: 100,
  alarmArmed: false,
  alarmAutoSiren: true,
  alarmSound: 'siren',
  privacyMode: false,
  patrolEnabled: false,
  soundDetectionEnabled: false,
  tv: {
    name: 'tv julu',
    ip: '192.168.0.4',
    mac: 'CC:20:AC:FA:C0:40',
    token: '',
  },
  accessToken: '',
  recordingEnabled: true,
  recordingMode: 'motion',
  motionSensitivity: 'medium',
  segmentSeconds: 30,
  retentionDays: 7,
  maxStorageGb: 10,
  storageMode: 'local',
  storagePath: '',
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
  let merged: HubSettings = { ...DEFAULT_SETTINGS, cameras: [] };
  try {
    if (fs.existsSync(SETTINGS_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(SETTINGS_FILE, 'utf-8')) as Partial<HubSettings>;
      merged = { ...DEFAULT_SETTINGS, ...parsed, cameras: Array.isArray(parsed.cameras) ? parsed.cameras : [] };
    }
  } catch {
    // fallback to default
  }
  if (!merged.cameras || merged.cameras.length === 0) {
    merged.cameras = [
      {
        id: 'cam-1',
        name: merged.cameraName || 'Tapo C200',
        ip: merged.cameraIp || '192.168.15.113',
        rtspPort: merged.rtspPort || 554,
        onvifPort: merged.onvifPort || 2020,
        streamPath: merged.streamPath || 'stream2',
        enabled: true,
      },
    ];
  }
  if (!merged.accessToken || merged.accessToken.trim().length < 6) {
    merged.accessToken = crypto.randomBytes(6).toString('hex');
    try {
      fs.writeFileSync(SETTINGS_FILE, JSON.stringify(merged, null, 2), 'utf-8');
    } catch {
      // ignore
    }
  }
  return merged;
}

export function listCameras(settings = loadSettings()): CameraConfig[] {
  return settings.cameras;
}

export function getCameraById(cameraId?: string, settings = loadSettings()): CameraConfig {
  const cams = listCameras(settings);
  if (cameraId) {
    const found = cams.find((c) => c.id === cameraId);
    if (found) return found;
  }
  return cams[0];
}

export function getPublicCameras(settings = loadSettings()) {
  return listCameras(settings).map(({ pass: _p, ...rest }) => ({
    ...rest,
    hasCustomCreds: Boolean(rest.user),
  }));
}

export function saveSettings(patch: Partial<HubSettings>): HubSettings {
  const current = loadSettings();
  const next: HubSettings = { ...current, ...patch };
  fs.writeFileSync(SETTINGS_FILE, JSON.stringify(next, null, 2), 'utf-8');
  return next;
}

export function getPublicSettings(): Omit<
  HubSettings,
  'cameraPass' | 'smtpPass' | 'geminiApiKey' | 'tapoCloudPass' | 'accessToken' | 'tv'
> & {
  hasCameraCreds: boolean;
  hasTapoCloudPass: boolean;
  hasGeminiKey: boolean;
  hasSmtpPass: boolean;
  hasAccessToken: boolean;
  tv: Omit<TvConfig, 'token'> & { paired: boolean };
  lanIp: string;
} {
  const s = loadSettings();
  const creds = resolveCameraCredentials(s);
  const {
    cameraPass: _cp,
    smtpPass: _sp,
    geminiApiKey: _gk,
    tapoCloudPass: _tp,
    accessToken: _at,
    tv,
    ...rest
  } = s;
  return {
    ...rest,
    hasCameraCreds: Boolean(creds.user && creds.pass),
    hasTapoCloudPass: Boolean(s.tapoCloudPass?.trim()),
    hasGeminiKey: Boolean(s.geminiApiKey.trim()),
    hasSmtpPass: Boolean(s.smtpPass.trim()),
    hasAccessToken: Boolean(s.accessToken.trim()),
    tv: {
      name: tv?.name || 'tv julu',
      ip: tv?.ip || '192.168.0.4',
      mac: tv?.mac || 'CC:20:AC:FA:C0:40',
      paired: Boolean(tv?.token?.trim()),
    },
    lanIp: getLanIp(),
  };
}

export function resolveCameraCredentials(
  settings = loadSettings(),
  camera?: CameraConfig,
): { user: string; pass: string } {
  if (camera?.user && camera?.pass) {
    return { user: camera.user, pass: camera.pass };
  }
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

export function getRtspUrl(
  settings = loadSettings(),
  streamOverride?: 'stream1' | 'stream2',
  cameraId?: string,
): string {
  const cam = getCameraById(cameraId, settings);
  const { user, pass } = resolveCameraCredentials(settings, cam);
  const u = encodeURIComponent(user);
  const p = encodeURIComponent(pass);
  const stream = streamOverride ?? cam.streamPath;
  return `rtsp://${u}:${p}@${cam.ip}:${cam.rtspPort}/${stream}`;
}

export function getStorageDirs(settings = loadSettings()): {
  baseDir: string;
  recordingsDir: string;
  snapshotsDir: string;
  thumbsDir: string;
} {
  const custom = settings.storagePath.trim();
  const baseDir = custom ? path.resolve(custom.replace(/^~(?=\/|$)/, os.homedir()), 'C200-Vision') : DATA_DIR;
  const recordingsDir = path.join(baseDir, 'recordings');
  const snapshotsDir = path.join(baseDir, 'snapshots');
  const thumbsDir = path.join(baseDir, 'thumbs');
  try {
    for (const dir of [baseDir, recordingsDir, snapshotsDir, thumbsDir]) {
      fs.mkdirSync(dir, { recursive: true });
    }
    return { baseDir, recordingsDir, snapshotsDir, thumbsDir };
  } catch {
    return {
      baseDir: DATA_DIR,
      recordingsDir: RECORDINGS_DIR,
      snapshotsDir: SNAPSHOTS_DIR,
      thumbsDir: THUMBS_DIR,
    };
  }
}

export interface StorageDestinationOption {
  mode: 'local' | 'gdrive' | 'onedrive' | 'network';
  label: string;
  path: string;
  detected: boolean;
}

export function detectStorageDestinations(): StorageDestinationOption[] {
  const options: StorageDestinationOption[] = [
    {
      mode: 'local',
      label: 'Pasta Local do Hub (Padrão)',
      path: DATA_DIR,
      detected: true,
    },
  ];

  const cloudRoot = path.join(os.homedir(), 'Library', 'CloudStorage');
  if (fs.existsSync(cloudRoot)) {
    for (const entry of fs.readdirSync(cloudRoot)) {
      const full = path.join(cloudRoot, entry);
      if (entry.toLowerCase().includes('googledrive')) {
        const myDrive = path.join(full, 'My Drive');
        options.push({
          mode: 'gdrive',
          label: `Google Drive (${entry})`,
          path: fs.existsSync(myDrive) ? myDrive : full,
          detected: true,
        });
      } else if (entry.toLowerCase().includes('onedrive')) {
        options.push({
          mode: 'onedrive',
          label: `OneDrive (${entry})`,
          path: full,
          detected: true,
        });
      }
    }
  }

  const volumesRoot = '/Volumes';
  if (fs.existsSync(volumesRoot)) {
    for (const entry of fs.readdirSync(volumesRoot)) {
      if (entry === 'Macintosh HD' || entry === 'Recovery' || entry.startsWith('.')) continue;
      const full = path.join(volumesRoot, entry);
      try {
        if (fs.statSync(full).isDirectory()) {
          options.push({
            mode: 'network',
            label: `Volume / Rede (${entry})`,
            path: full,
            detected: true,
          });
        }
      } catch {
        // ignore unreadable volume
      }
    }
  }

  return options;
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
