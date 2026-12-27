import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { Response } from 'express';
import { getCameraById, getRtspUrl, getStorageDirs, loadSettings, saveSettings } from './config.js';
import { ptzContinuousMove, ptzGetPresets, ptzGotoHome, ptzGotoPreset } from './onvif.js';
import { storageRecorder } from './recorder.js';
import { triggerCameraSiren } from './talk.js';

// 1. Live Room Audio Stream (RTSP track2 -> live MP3 HTTP stream)
export function streamLiveAudioMp3(res: Response, cameraId?: string): void {
  const settings = loadSettings();
  if (settings.privacyMode) {
    res.status(423).json({ ok: false, error: 'Modo Privacidade ativo.' });
    return;
  }
  const rtspUrl = getRtspUrl(settings, 'stream2', cameraId);

  res.writeHead(200, {
    'Content-Type': 'audio/mpeg',
    'Cache-Control': 'no-cache, no-store, must-revalidate',
    Connection: 'keep-alive',
    'Access-Control-Allow-Origin': '*',
  });

  const proc = spawn(
    'ffmpeg',
    [
      '-hide_banner',
      '-loglevel',
      'error',
      '-rtsp_transport',
      'tcp',
      '-fflags',
      'nobuffer',
      '-i',
      rtspUrl,
      '-vn',
      '-acodec',
      'libmp3lame',
      '-b:a',
      '48k',
      '-ar',
      '16000',
      '-ac',
      '1',
      '-f',
      'mp3',
      'pipe:1',
    ],
    { stdio: ['ignore', 'pipe', 'ignore'] },
  );

  proc.stdout.pipe(res);

  res.on('close', () => {
    proc.kill('SIGTERM');
  });
}

// 2. Privacy Mode (tilts camera down/away + pauses recording)
export async function setPrivacyMode(enabled: boolean, cameraId?: string): Promise<void> {
  saveSettings({ privacyMode: enabled });
  if (enabled) {
    patrolManager.stop();
    storageRecorder.stop();
    await ptzContinuousMove(0, -1, 1800, cameraId).catch(() => {});
  } else {
    await ptzGotoHome(cameraId).catch(() => {});
    if (loadSettings().recordingEnabled) {
      storageRecorder.start();
    }
    if (loadSettings().patrolEnabled) {
      patrolManager.start();
    }
  }
}

// 3. Patrol Mode (auto-cruise across saved presets or left/center/right sweep)
class PatrolManager {
  private timer: NodeJS.Timeout | null = null;
  private step = 0;

  public start() {
    if (this.timer) return;
    const settings = loadSettings();
    if (!settings.patrolEnabled || settings.privacyMode) return;
    this.timer = setInterval(() => {
      this.tick().catch(() => {});
    }, 20000);
    this.tick().catch(() => {});
  }

  public stop() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }

  private async tick() {
    const s = loadSettings();
    if (!s.patrolEnabled || s.privacyMode) {
      this.stop();
      return;
    }
    const presets = await ptzGetPresets().catch(() => []);
    if (presets.length >= 2) {
      const target = presets[this.step % presets.length];
      await ptzGotoPreset(target.token).catch(() => {});
    } else {
      const dirs: Array<[number, number]> = [
        [-0.55, 0],
        [0.55, 0],
        [0.55, 0],
        [-0.55, 0],
      ];
      const [pan, tilt] = dirs[this.step % dirs.length];
      await ptzContinuousMove(pan, tilt, 600).catch(() => {});
    }
    this.step++;
  }
}

export const patrolManager = new PatrolManager();

// 4. Sound Detector (detects loud noise / barking / crying via RTSP audio RMS level)
class SoundDetector {
  private proc: ChildProcess | null = null;
  private lastSoundAt = 0;
  private lastAlarmAt = 0;
  private stopping = false;

  public getStatus() {
    return {
      enabled: loadSettings().soundDetectionEnabled,
      soundDetected: Date.now() - this.lastSoundAt < 15000,
      lastSoundAt: this.lastSoundAt ? new Date(this.lastSoundAt).toISOString() : null,
    };
  }

  public start() {
    if (this.proc) return;
    const s = loadSettings();
    if (!s.soundDetectionEnabled || s.privacyMode) return;
    this.stopping = false;
    const rtspUrl = getRtspUrl(s, 'stream2');

    const proc = spawn(
      'ffmpeg',
      [
        '-hide_banner',
        '-loglevel',
        'error',
        '-rtsp_transport',
        'tcp',
        '-i',
        rtspUrl,
        '-vn',
        '-af',
        'astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level:file=-',
        '-f',
        'null',
        '-',
      ],
      { stdio: ['ignore', 'pipe', 'ignore'] },
    );
    this.proc = proc;

    proc.stdout.on('data', (chunk: Buffer) => {
      const text = chunk.toString();
      const matches = text.matchAll(/RMS_level=([-\d.]+)/g);
      for (const m of matches) {
        const db = parseFloat(m[1]);
        // Trigger on loud sound (> -22 dB)
        if (!Number.isNaN(db) && db > -22 && db < 0) {
          this.onLoudSound();
          break;
        }
      }
    });

    proc.on('exit', () => {
      if (this.proc === proc) {
        this.proc = null;
        if (!this.stopping && loadSettings().soundDetectionEnabled && !loadSettings().privacyMode) {
          setTimeout(() => this.start(), 6000);
        }
      }
    });
  }

  public stop() {
    this.stopping = true;
    if (this.proc) {
      this.proc.kill('SIGTERM');
      this.proc = null;
    }
  }

  private onLoudSound() {
    const now = Date.now();
    this.lastSoundAt = now;
    const s = loadSettings();
    if (s.alarmArmed && s.alarmAutoSiren && now - this.lastAlarmAt > 60_000) {
      this.lastAlarmAt = now;
      triggerCameraSiren(undefined, 5).catch(() => {});
    }
  }
}

export const soundDetector = new SoundDetector();

// 5. Timelapse of the Day (15s highlights MP4 from thumbnails!)
export async function generateDailyTimelapse(): Promise<{
  id: string;
  filename: string;
  mediaUrl: string;
  frameCount: number;
}> {
  await storageRecorder.generateMissingThumbnails().catch(() => {});
  const { thumbsDir, recordingsDir } = getStorageDirs();
  const thumbs = fs.existsSync(thumbsDir)
    ? fs
        .readdirSync(thumbsDir)
        .filter((f) => f.endsWith('.jpg'))
        .sort()
    : [];

  if (thumbs.length < 2) {
    throw new Error('Precisa de pelo menos 2 gravações com miniatura para gerar o Timelapse.');
  }

  // Pick up to 45 evenly spaced frames -> ~15s at 3 fps
  const selected: string[] = [];
  const maxFrames = 45;
  const step = Math.max(1, thumbs.length / maxFrames);
  for (let i = 0; i < thumbs.length && selected.length < maxFrames; i += step) {
    selected.push(path.join(thumbsDir, thumbs[Math.floor(i)]));
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-tl-'));
  try {
    const listFile = path.join(tmpDir, 'frames.txt');
    const lines = selected.map((p) => `file '${p.replace(/'/g, "'\\''")}'\nduration 0.33`).join('\n');
    fs.writeFileSync(listFile, `${lines}\nfile '${selected[selected.length - 1].replace(/'/g, "'\\''")}'\n`);

    const now = new Date();
    const pad = (n: number) => String(n).padStart(2, '0');
    const filename = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}_${pad(now.getHours())}-${pad(now.getMinutes())}-${pad(now.getSeconds())}_timelapse.mp4`;
    const outPath = path.join(recordingsDir, filename);

    await new Promise<void>((resolve, reject) => {
      const p = spawn(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-f',
          'concat',
          '-safe',
          '0',
          '-i',
          listFile,
          '-vf',
          'scale=640:-2,format=yuv420p',
          '-c:v',
          'libx264',
          '-preset',
          'veryfast',
          '-movflags',
          '+faststart',
          outPath,
        ],
        { stdio: ['ignore', 'ignore', 'pipe'] },
      );
      let err = '';
      p.stderr.on('data', (c: Buffer) => (err += c.toString()));
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(err.trim() || `ffmpeg ${code}`))));
    });

    await storageRecorder.generateMissingThumbnails().catch(() => {});
    return {
      id: `vid__${filename}`,
      filename,
      mediaUrl: `/api/media/video/${encodeURIComponent(filename)}`,
      frameCount: selected.length,
    };
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

// 6. Daily Diary (Diário da Casa — horário local de Brasília)
export function buildDailyDiary() {
  const now = new Date();
  const today = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
  const all = storageRecorder.listTimeline(1500, today);
  const todayItems = all.filter((i) => i.date === today);
  const videos = todayItems.filter((i) => i.type === 'video').length;
  const snapshots = todayItems.filter((i) => i.type === 'snapshot').length;

  const hourCounts = new Map<number, number>();
  for (const item of todayItems) {
    const h = new Date(item.timestamp).getHours();
    hourCounts.set(h, (hourCounts.get(h) ?? 0) + 1);
  }
  let peakHour = -1;
  let peakCount = 0;
  for (const [h, c] of hourCounts.entries()) {
    if (c > peakCount) {
      peakHour = h;
      peakCount = c;
    }
  }

  const aiHighlights = todayItems
    .filter((i) => i.aiSummary)
    .slice(0, 3)
    .map((i) => i.aiSummary!.title);

  const cam = getCameraById();
  return {
    date: today,
    cameraName: cam.name,
    totalEvents: todayItems.length,
    videos,
    snapshots,
    peakHourLabel: peakHour >= 0 ? `${String(peakHour).padStart(2, '0')}h (${peakCount}x)` : '--',
    aiHighlights,
    mood: todayItems.length === 0 ? 'quiet' : todayItems.length > 25 ? 'busy' : 'normal',
  };
}
