import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import {
  getRtspUrl,
  getStorageDirs,
  loadSettings,
  SUMMARIES_FILE,
} from './config.js';
import { triggerCameraSiren } from './talk.js';
import { sendEmailShare } from './share.js';

function formatLocalDate(d: Date): string {
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

export interface AiSummaryRecord {
  id: string;
  title: string;
  summary: string;
  alertLevel: 'calm' | 'activity' | 'alert';
  tags: string[];
  events: Array<{ time: string; icon: string; description: string }>;
  generatedAt: string;
  provider: 'gemini' | 'demo';
}

export interface TimelineItem {
  id: string;
  type: 'video' | 'snapshot';
  date: string; // YYYY-MM-DD
  timestamp: string; // ISO
  filename: string;
  sizeBytes: number;
  durationSeconds?: number;
  mediaUrl: string;
  thumbUrl: string;
  aiSummary?: AiSummaryRecord;
}

class StorageRecorder {
  private proc: ChildProcess | null = null;
  private motionWatcher: ChildProcess | null = null;
  private motionCooldownTimer: NodeJS.Timeout | null = null;
  private motionMaxTimer: NodeJS.Timeout | null = null;
  private motionWatchdogInterval: NodeJS.Timeout | null = null;
  private lastMotionFrameAt = 0;
  private lastMotionAt = 0;
  private lastAlarmAt = 0;
  private isStopping = false;
  private thumbScanInterval: NodeJS.Timeout | null = null;
  private cleanupInterval: NodeJS.Timeout | null = null;

  public getStatus() {
    const stats = this.getStorageStats();
    const settings = loadSettings();
    return {
      recording: settings.recordingEnabled && (this.proc !== null || this.motionWatcher !== null),
      activelyWriting: this.proc !== null,
      recordingMode: settings.recordingMode,
      motionDetected: Date.now() - this.lastMotionAt < 15000,
      alarmArmed: settings.alarmArmed,
      lastAlarmAt: this.lastAlarmAt ? new Date(this.lastAlarmAt).toISOString() : null,
      ...stats,
    };
  }

  public start() {
    const settings = loadSettings();
    if (!settings.recordingEnabled) return;
    this.isStopping = false;

    if (settings.recordingMode === 'motion') {
      this.startMotionWatcher();
    } else {
      this.startContinuous();
    }

    if (!this.thumbScanInterval) {
      this.thumbScanInterval = setInterval(() => {
        this.generateMissingThumbnails().catch(() => {});
      }, 15000);
    }
    if (!this.cleanupInterval) {
      this.cleanupInterval = setInterval(() => {
        this.enforceRetention();
      }, 5 * 60 * 1000);
    }
  }

  private startContinuous() {
    if (this.proc) return;
    const settings = loadSettings();
    const { recordingsDir } = getStorageDirs(settings);
    const rtspUrl = getRtspUrl(settings);
    const outPattern = path.join(recordingsDir, '%Y-%m-%d_%H-%M-%S.mp4');

    const args = [
      '-hide_banner',
      '-loglevel',
      'error',
      '-rtsp_transport',
      'tcp',
      '-rw_timeout',
      '10000000',
      '-i',
      rtspUrl,
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-ar',
      '16000',
      '-f',
      'segment',
      '-segment_time',
      String(Math.max(15, settings.segmentSeconds)),
      '-segment_format',
      'mp4',
      '-segment_format_options',
      'movflags=+faststart',
      '-reset_timestamps',
      '1',
      '-strftime',
      '1',
      outPattern,
    ];

    const proc = spawn('ffmpeg', args, { stdio: ['ignore', 'ignore', 'pipe'] });
    this.proc = proc;

    proc.on('exit', () => {
      if (this.proc === proc) {
        this.proc = null;
        const cur = loadSettings();
        if (!this.isStopping && cur.recordingEnabled && cur.recordingMode === 'continuous') {
          setTimeout(() => this.startContinuous(), 5000);
        }
      }
    });
  }

  private startMotionWatcher() {
    if (this.motionWatcher) return;
    const settings = loadSettings();
    const rtspUrl = getRtspUrl(settings, 'stream2');
    const W = 64;
    const H = 36;
    const frameBytes = W * H;
    // Percentage of changed pixels (luma delta > 18) required to trigger motion
    const pctThreshold =
      settings.motionSensitivity === 'high'
        ? 0.8
        : settings.motionSensitivity === 'low'
          ? 5.0
          : 2.0;

    const args = [
      '-hide_banner',
      '-loglevel',
      'error',
      '-rtsp_transport',
      'tcp',
      '-rw_timeout',
      '10000000',
      '-i',
      rtspUrl,
      '-vf',
      `fps=2,scale=${W}:${H},format=gray`,
      '-an',
      '-f',
      'rawvideo',
      'pipe:1',
    ];

    const watcher = spawn('ffmpeg', args, { stdio: ['ignore', 'pipe', 'pipe'] });
    this.motionWatcher = watcher;
    this.lastMotionFrameAt = Date.now();

    if (!this.motionWatchdogInterval) {
      this.motionWatchdogInterval = setInterval(() => {
        if (this.motionWatcher && Date.now() - this.lastMotionFrameAt > 30_000) {
          console.error('[motion] watchdog: no frames for >30s, killing frozen ffmpeg watcher');
          this.motionWatcher.kill('SIGKILL');
        }
      }, 15_000);
    }

    let buf = Buffer.alloc(0);
    let prevFrame: Buffer | null = null;
    let consecutiveHits = 0;

    watcher.stdout.on('data', (chunk: Buffer) => {
      this.lastMotionFrameAt = Date.now();
      buf = Buffer.concat([buf, chunk]);
      while (buf.length >= frameBytes) {
        const frame = buf.subarray(0, frameBytes);
        buf = buf.subarray(frameBytes);

        if (prevFrame) {
          let changed = 0;
          for (let i = 0; i < frameBytes; i++) {
            if (Math.abs(frame[i] - prevFrame[i]) > 18) changed++;
          }
          const changedPct = (changed / frameBytes) * 100;
          if (changedPct >= pctThreshold) {
            consecutiveHits++;
            // Require 2 consecutive frames (~1s) or strong burst (>= 2x threshold) to avoid single-frame noise
            if (consecutiveHits >= 2 || changedPct >= pctThreshold * 2.2) {
              console.log(`[motion] detected changedPct=${changedPct.toFixed(2)}% (threshold=${pctThreshold}%)`);
              this.onMotionDetected();
            }
          } else {
            consecutiveHits = 0;
          }
        }
        prevFrame = Buffer.from(frame);
      }
    });

    watcher.on('exit', () => {
      if (this.motionWatcher === watcher) {
        this.motionWatcher = null;
        const cur = loadSettings();
        if (!this.isStopping && cur.recordingEnabled && cur.recordingMode === 'motion') {
          setTimeout(() => this.startMotionWatcher(), 5000);
        }
      }
    });
  }

  private onMotionDetected() {
    const now = Date.now();
    this.lastMotionAt = now;
    if (!this.proc) {
      this.startMotionClip();
    }
    if (this.motionCooldownTimer) clearTimeout(this.motionCooldownTimer);
    this.motionCooldownTimer = setTimeout(() => {
      this.stopMotionClip();
    }, 15000);

    // Alarm Mode: auto-trigger camera siren + optional email alert (60s cooldown)
    const settings = loadSettings();
    if (settings.alarmArmed && now - this.lastAlarmAt > 60_000) {
      this.lastAlarmAt = now;
      if (settings.alarmAutoSiren) {
        triggerCameraSiren(undefined, 5).catch(() => {});
      }
      if (settings.smtpUser && settings.smtpPass && settings.emailDefaultTo) {
        sendEmailShare({
          subject: `🚨 [${settings.cameraName}] ALARME DE MOVIMENTO`,
          message: `Movimento detectado em ${new Date(now).toLocaleString('pt-BR')} com o Modo Alarme armado!`,
          attachLiveSnapshot: true,
        }).catch(() => {});
      }
    }
  }

  private startMotionClip() {
    if (this.proc) return;
    const settings = loadSettings();
    const { recordingsDir } = getStorageDirs(settings);
    const now = new Date();
    const pad = (n: number) => String(n).padStart(2, '0');
    const filename = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}_${pad(now.getHours())}-${pad(now.getMinutes())}-${pad(now.getSeconds())}.mp4`;
    const outPath = path.join(recordingsDir, filename);
    const rtspUrl = getRtspUrl(settings);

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
        '-c:v',
        'copy',
        '-c:a',
        'aac',
        '-ar',
        '16000',
        '-movflags',
        '+faststart',
        '-y',
        outPath,
      ],
      { stdio: ['ignore', 'ignore', 'pipe'] },
    );

    this.proc = proc;
    if (this.motionMaxTimer) clearTimeout(this.motionMaxTimer);
    const maxMs = Math.max(20, settings.segmentSeconds) * 2000;
    this.motionMaxTimer = setTimeout(() => {
      this.stopMotionClip();
    }, maxMs);

    proc.on('exit', () => {
      if (this.proc === proc) {
        this.proc = null;
        try {
          if (fs.existsSync(outPath) && fs.statSync(outPath).size < 10_000) {
            fs.unlinkSync(outPath);
          }
        } catch {
          // ignore
        }
        this.generateMissingThumbnails().catch(() => {});
      }
    });
  }

  private stopMotionClip() {
    if (this.motionCooldownTimer) {
      clearTimeout(this.motionCooldownTimer);
      this.motionCooldownTimer = null;
    }
    if (this.motionMaxTimer) {
      clearTimeout(this.motionMaxTimer);
      this.motionMaxTimer = null;
    }
    if (this.proc) {
      const target = this.proc;
      target.kill('SIGINT');
      setTimeout(() => {
        if (this.proc === target && !target.killed) {
          console.error('[recorder] clip ffmpeg ignored SIGINT, forcing SIGKILL');
          target.kill('SIGKILL');
          this.proc = null;
        }
      }, 4000);
    }
  }

  public stop() {
    this.isStopping = true;
    this.stopMotionClip();
    if (this.motionWatchdogInterval) {
      clearInterval(this.motionWatchdogInterval);
      this.motionWatchdogInterval = null;
    }
    if (this.motionWatcher) {
      this.motionWatcher.kill('SIGKILL');
      this.motionWatcher = null;
    }
    if (this.proc) {
      this.proc.kill('SIGKILL');
      this.proc = null;
    }
  }

  public restart() {
    this.stop();
    setTimeout(() => this.start(), 800);
  }

  private todayFolder(): string {
    return new Date().toISOString().slice(0, 10);
  }

  public async generateMissingThumbnails(): Promise<void> {
    const { recordingsDir, thumbsDir } = getStorageDirs();
    if (!fs.existsSync(recordingsDir)) return;
    const files = fs
      .readdirSync(recordingsDir)
      .filter((f) => f.endsWith('.mp4'))
      .sort()
      .reverse();

    // Skip the most recent file if currently being written (mtime < 5s)
    const now = Date.now();
    let generated = 0;
    for (const file of files.slice(0, 120)) {
      if (generated >= 10) break;
      const fullPath = path.join(recordingsDir, file);
      const stat = fs.statSync(fullPath);
      if (now - stat.mtimeMs < 5000 || stat.size < 10_000) continue;

      const thumbPath = path.join(thumbsDir, file.replace(/\.mp4$/, '.jpg'));
      if (fs.existsSync(thumbPath)) continue;
      generated++;

      await new Promise<void>((resolve) => {
        const p = spawn(
          'ffmpeg',
          [
            '-hide_banner',
            '-loglevel',
            'error',
            '-y',
            '-ss',
            '00:00:01',
            '-i',
            fullPath,
            '-frames:v',
            '1',
            '-vf',
            'scale=480:-1',
            '-q:v',
            '5',
            thumbPath,
          ],
          { stdio: 'ignore' },
        );
        p.on('exit', () => resolve());
      });
    }
  }

  public enforceRetention(): void {
    const settings = loadSettings();
    const { recordingsDir, thumbsDir } = getStorageDirs(settings);
    const maxBytes = settings.maxStorageGb * 1024 * 1024 * 1024;
    const cutoffMs = Date.now() - settings.retentionDays * 24 * 60 * 60 * 1000;

    if (!fs.existsSync(recordingsDir)) return;
    const entries = fs
      .readdirSync(recordingsDir)
      .filter((f) => f.endsWith('.mp4'))
      .map((f) => {
        const p = path.join(recordingsDir, f);
        const st = fs.statSync(p);
        return { name: f, path: p, size: st.size, mtimeMs: st.mtimeMs };
      })
      .sort((a, b) => a.mtimeMs - b.mtimeMs);

    let total = entries.reduce((sum, e) => sum + e.size, 0);
    for (const entry of entries) {
      if (entry.mtimeMs < cutoffMs || total > maxBytes) {
        try {
          fs.unlinkSync(entry.path);
          const thumb = path.join(thumbsDir, entry.name.replace(/\.mp4$/, '.jpg'));
          if (fs.existsSync(thumb)) fs.unlinkSync(thumb);
          total -= entry.size;
        } catch {
          // ignore
        }
      }
    }
  }

  public getStorageStats() {
    let totalBytes = 0;
    let videoCount = 0;
    let snapshotCount = 0;
    const settings = loadSettings();
    const { recordingsDir, snapshotsDir } = getStorageDirs(settings);

    if (fs.existsSync(recordingsDir)) {
      for (const f of fs.readdirSync(recordingsDir)) {
        if (!f.endsWith('.mp4')) continue;
        try {
          totalBytes += fs.statSync(path.join(recordingsDir, f)).size;
          videoCount++;
        } catch {
          // ignore
        }
      }
    }

    if (fs.existsSync(snapshotsDir)) {
      for (const day of fs.readdirSync(snapshotsDir)) {
        const dayPath = path.join(snapshotsDir, day);
        if (!fs.statSync(dayPath).isDirectory()) continue;
        for (const f of fs.readdirSync(dayPath)) {
          if (!f.endsWith('.jpg')) continue;
          try {
            totalBytes += fs.statSync(path.join(dayPath, f)).size;
            snapshotCount++;
          } catch {
            // ignore
          }
        }
      }
    }

    return {
      totalBytes,
      maxBytes: settings.maxStorageGb * 1024 * 1024 * 1024,
      videoCount,
      snapshotCount,
    };
  }

  public loadSummaries(): Record<string, AiSummaryRecord> {
    try {
      if (fs.existsSync(SUMMARIES_FILE)) {
        return JSON.parse(fs.readFileSync(SUMMARIES_FILE, 'utf-8')) as Record<string, AiSummaryRecord>;
      }
    } catch {
      // ignore
    }
    return {};
  }

  public saveSummary(record: AiSummaryRecord): void {
    const all = this.loadSummaries();
    all[record.id] = record;
    fs.writeFileSync(SUMMARIES_FILE, JSON.stringify(all, null, 2), 'utf-8');
  }

  public listTimelinePage(
    limit = 120,
    offset = 0,
    dateFilter?: string,
  ): {
    items: TimelineItem[];
    total: number;
    hasMore: boolean;
    availableDates: Array<{ date: string; count: number }>;
  } {
    const all = this.listTimeline(100_000);
    const dateCounts = new Map<string, number>();
    for (const item of all) {
      dateCounts.set(item.date, (dateCounts.get(item.date) ?? 0) + 1);
    }
    const availableDates = Array.from(dateCounts.entries())
      .sort((a, b) => (a[0] < b[0] ? 1 : -1))
      .map(([date, count]) => ({ date, count }));

    const filtered = dateFilter ? all.filter((i) => i.date === dateFilter) : all;
    const slice = filtered.slice(offset, offset + limit);
    return {
      items: slice,
      total: filtered.length,
      hasMore: offset + slice.length < filtered.length,
      availableDates,
    };
  }

  public listTimeline(limit = 1500, dateFilter?: string): TimelineItem[] {
    const summaries = this.loadSummaries();
    const settings = loadSettings();
    const { recordingsDir, snapshotsDir, thumbsDir } = getStorageDirs(settings);
    const items: TimelineItem[] = [];
    const now = Date.now();

    // Videos
    if (fs.existsSync(recordingsDir)) {
      for (const f of fs.readdirSync(recordingsDir)) {
        if (!f.endsWith('.mp4')) continue;
        const fullPath = path.join(recordingsDir, f);
        const st = fs.statSync(fullPath);
        // Skip actively-written file if too small or modified in last 2s
        if (st.size < 10_000 || now - st.mtimeMs < 2000) continue;

        const m = /^(\d{4}-\d{2}-\d{2})_(\d{2})-(\d{2})-(\d{2})/.exec(f);
        const date = m ? m[1] : formatLocalDate(st.mtime);
        if (dateFilter && date !== dateFilter) continue;
        // Parse filename in local Brasilia timezone (America/Sao_Paulo = -03:00)
        const timestamp = m
          ? new Date(`${m[1]}T${m[2]}:${m[3]}:${m[4]}-03:00`).toISOString()
          : st.mtime.toISOString();

        const id = `vid__${f}`;
        const thumbName = f.replace(/\.mp4$/, '.jpg');
        const hasThumb = fs.existsSync(path.join(thumbsDir, thumbName));

        items.push({
          id,
          type: 'video',
          date,
          timestamp,
          filename: f,
          sizeBytes: st.size,
          durationSeconds: settings.segmentSeconds,
          mediaUrl: `/api/media/video/${encodeURIComponent(f)}`,
          thumbUrl: hasThumb ? `/api/media/thumb/${encodeURIComponent(thumbName)}` : '/api/snapshot',
          aiSummary: summaries[id],
        });
      }
    }

    // Snapshots
    if (fs.existsSync(snapshotsDir)) {
      for (const day of fs.readdirSync(snapshotsDir)) {
        const dayPath = path.join(snapshotsDir, day);
        if (!fs.statSync(dayPath).isDirectory()) continue;
        for (const f of fs.readdirSync(dayPath)) {
          if (!f.endsWith('.jpg')) continue;
          const fullPath = path.join(dayPath, f);
          const st = fs.statSync(fullPath);
          const id = `snap__${day}__${f}`;
          items.push({
            id,
            type: 'snapshot',
            date: day,
            timestamp: st.mtime.toISOString(),
            filename: f,
            sizeBytes: st.size,
            mediaUrl: `/api/media/snapshot/${encodeURIComponent(day)}/${encodeURIComponent(f)}`,
            thumbUrl: `/api/media/snapshot/${encodeURIComponent(day)}/${encodeURIComponent(f)}`,
            aiSummary: summaries[id],
          });
        }
      }
    }

    items.sort((a, b) => (a.timestamp < b.timestamp ? 1 : -1));
    return items.slice(0, limit);
  }

  public resolveItemFilePath(id: string): { type: 'video' | 'snapshot'; filePath: string } | null {
    const { recordingsDir, snapshotsDir } = getStorageDirs();
    if (id.startsWith('vid__')) {
      const filename = path.basename(id.slice(5));
      const p = path.join(recordingsDir, filename);
      return fs.existsSync(p) ? { type: 'video', filePath: p } : null;
    }
    if (id.startsWith('snap__')) {
      const parts = id.split('__');
      if (parts.length !== 3) return null;
      const day = path.basename(parts[1]);
      const filename = path.basename(parts[2]);
      const p = path.join(snapshotsDir, day, filename);
      return fs.existsSync(p) ? { type: 'snapshot', filePath: p } : null;
    }
    return null;
  }

  public deleteItem(id: string): boolean {
    const resolved = this.resolveItemFilePath(id);
    if (!resolved) return false;
    const { thumbsDir } = getStorageDirs();
    try {
      fs.unlinkSync(resolved.filePath);
      if (resolved.type === 'video') {
        const thumb = path.join(thumbsDir, path.basename(resolved.filePath).replace(/\.mp4$/, '.jpg'));
        if (fs.existsSync(thumb)) fs.unlinkSync(thumb);
      }
      return true;
    } catch {
      return false;
    }
  }
}

export const storageRecorder = new StorageRecorder();
