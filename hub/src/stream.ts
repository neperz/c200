import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import type { Response } from 'express';
import { getRtspUrl, getStorageDirs } from './config.js';

const SOI = Buffer.from([0xff, 0xd8]);
const EOI = Buffer.from([0xff, 0xd9]);

class LiveStreamHub {
  private proc: ChildProcess | null = null;
  private clients = new Set<Response>();
  private lastFrame: Buffer | null = null;
  private lastFrameAt = 0;
  private idleTimer: NodeJS.Timeout | null = null;
  private buffer = Buffer.alloc(0);

  public getStatus() {
    return {
      streaming: this.proc !== null,
      viewers: this.clients.size,
      hasFrame: this.lastFrame !== null,
      lastFrameAgeMs: this.lastFrameAt ? Date.now() - this.lastFrameAt : null,
    };
  }

  public addClient(res: Response) {
    res.writeHead(200, {
      'Content-Type': 'multipart/x-mixed-replace; boundary=frame',
      'Cache-Control': 'no-cache, no-store, must-revalidate',
      Pragma: 'no-cache',
      Connection: 'keep-alive',
      'Access-Control-Allow-Origin': '*',
    });

    this.clients.add(res);
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }

    if (this.lastFrame) {
      this.writeFrame(res, this.lastFrame);
    }

    this.ensureRunning();

    res.on('close', () => {
      this.clients.delete(res);
      if (this.clients.size === 0) {
        this.scheduleStop();
      }
    });
  }

  private writeFrame(res: Response, frame: Buffer) {
    try {
      res.write(`--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame.length}\r\n\r\n`);
      res.write(frame);
      res.write('\r\n');
    } catch {
      this.clients.delete(res);
    }
  }

  public ensureRunning() {
    if (this.proc) return;
    const rtspUrl = getRtspUrl();
    const args = [
      '-hide_banner',
      '-loglevel',
      'error',
      '-rtsp_transport',
      'tcp',
      '-fflags',
      'nobuffer',
      '-flags',
      'low_delay',
      '-i',
      rtspUrl,
      '-vf',
      'fps=12,scale=960:-1',
      '-q:v',
      '6',
      '-f',
      'image2pipe',
      '-vcodec',
      'mjpeg',
      'pipe:1',
    ];

    const proc = spawn('ffmpeg', args, { stdio: ['ignore', 'pipe', 'pipe'] });
    this.proc = proc;
    this.buffer = Buffer.alloc(0);

    proc.stdout.on('data', (chunk: Buffer) => {
      this.buffer = Buffer.concat([this.buffer, chunk]);
      // Prevent runaway buffer
      if (this.buffer.length > 2 * 1024 * 1024) {
        this.buffer = this.buffer.subarray(this.buffer.length - 512 * 1024);
      }

      while (true) {
        const start = this.buffer.indexOf(SOI);
        if (start === -1) break;
        const end = this.buffer.indexOf(EOI, start + 2);
        if (end === -1) break;

        const frame = this.buffer.subarray(start, end + 2);
        this.buffer = this.buffer.subarray(end + 2);
        this.lastFrame = Buffer.from(frame);
        this.lastFrameAt = Date.now();

        for (const client of this.clients) {
          this.writeFrame(client, this.lastFrame);
        }
      }
    });

    proc.on('exit', () => {
      if (this.proc === proc) {
        this.proc = null;
        if (this.clients.size > 0) {
          setTimeout(() => this.ensureRunning(), 1500);
        }
      }
    });
  }

  public restart() {
    if (this.proc) {
      this.proc.kill('SIGTERM');
      this.proc = null;
    }
    if (this.clients.size > 0) {
      this.ensureRunning();
    }
  }

  private scheduleStop() {
    if (this.idleTimer) clearTimeout(this.idleTimer);
    this.idleTimer = setTimeout(() => {
      if (this.clients.size === 0 && this.proc) {
        this.proc.kill('SIGTERM');
        this.proc = null;
      }
    }, 20000);
  }

  public async getSnapshotBuffer(): Promise<Buffer> {
    if (this.lastFrame && Date.now() - this.lastFrameAt < 3000) {
      return this.lastFrame;
    }
    const rtspUrl = getRtspUrl();
    return new Promise<Buffer>((resolve, reject) => {
      const chunks: Buffer[] = [];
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
          '-frames:v',
          '1',
          '-q:v',
          '3',
          '-f',
          'image2pipe',
          '-vcodec',
          'mjpeg',
          'pipe:1',
        ],
        { stdio: ['ignore', 'pipe', 'pipe'] },
      );

      let errMsg = '';
      proc.stdout.on('data', (c: Buffer) => chunks.push(c));
      proc.stderr.on('data', (c: Buffer) => {
        errMsg += c.toString();
      });

      const timer = setTimeout(() => {
        proc.kill('SIGKILL');
        reject(new Error('Timeout ao capturar instantâneo da câmera.'));
      }, 12000);

      proc.on('exit', (code) => {
        clearTimeout(timer);
        const buf = Buffer.concat(chunks);
        if (code === 0 && buf.length > 100) {
          this.lastFrame = buf;
          this.lastFrameAt = Date.now();
          resolve(buf);
        } else {
          reject(new Error(errMsg.trim() || 'Falha ao capturar snapshot'));
        }
      });
    });
  }

  public async captureAndSaveSnapshot(): Promise<{
    id: string;
    filename: string;
    filePath: string;
    timestamp: string;
    sizeBytes: number;
  }> {
    const buf = await this.getSnapshotBuffer();
    const now = new Date();
    const dateStr = now.toISOString().slice(0, 10);
    const timeStr = now
      .toTimeString()
      .slice(0, 8)
      .replace(/:/g, '-');
    const { snapshotsDir } = getStorageDirs();
    const dayDir = path.join(snapshotsDir, dateStr);
    fs.mkdirSync(dayDir, { recursive: true });
    const filename = `snap_${timeStr}_${now.getMilliseconds().toString().padStart(3, '0')}.jpg`;
    const filePath = path.join(dayDir, filename);
    fs.writeFileSync(filePath, buf);
    const id = `snap__${dateStr}__${filename}`;
    return {
      id,
      filename,
      filePath,
      timestamp: now.toISOString(),
      sizeBytes: buf.length,
    };
  }
}

export const liveStreamHub = new LiveStreamHub();
