import crypto from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { getCameraById, loadSettings, resolveCameraCredentials } from './config.js';

const BOUNDARY = '--client-stream-boundary--';

function md5(str: string): string {
  return crypto.createHash('md5').update(str).digest('hex');
}

function sha256(str: string): string {
  return crypto.createHash('sha256').update(str).digest('hex');
}

let activeTalkSocket: net.Socket | null = null;

export function stopActiveAudio(): void {
  if (activeTalkSocket && !activeTalkSocket.destroyed) {
    activeTalkSocket.destroy();
  }
  activeTalkSocket = null;
}

export async function convertAudioToPcma8k(
  inputBuf: Buffer,
  ext = 'm4a',
  volumePercent?: number,
): Promise<Buffer> {
  const settings = loadSettings();
  const volPct = Math.max(20, Math.min(250, volumePercent ?? settings.speakerVolume ?? 100));
  const volGain = (volPct / 100).toFixed(2);
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-talk-'));
  const inFile = path.join(tmpDir, `in.${ext.replace(/[^a-z0-9]/gi, '') || 'm4a'}`);
  const outFile = path.join(tmpDir, 'out.alaw');
  try {
    fs.writeFileSync(inFile, inputBuf);
    await new Promise<void>((resolve, reject) => {
      const p = spawn(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-i',
          inFile,
          '-af',
          `adelay=350:all=1,apad=pad_dur=0.8,loudnorm=I=-14:TP=-1.5:LRA=11,volume=${volGain},alimiter=limit=0.95`,
          '-ar',
          '8000',
          '-ac',
          '1',
          '-f',
          'alaw',
          '-acodec',
          'pcm_alaw',
          outFile,
        ],
        { stdio: ['ignore', 'ignore', 'pipe'] },
      );
      let err = '';
      p.stderr.on('data', (c: Buffer) => (err += c.toString()));
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(err.trim() || `ffmpeg ${code}`))));
    });
    return fs.readFileSync(outFile);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

export async function generateSirenPcma(durationSeconds = 5, volumePercent?: number): Promise<Buffer> {
  const dur = Math.max(2, Math.min(20, durationSeconds));
  const settings = loadSettings();
  const volPct = Math.max(20, Math.min(250, volumePercent ?? settings.speakerVolume ?? 150));
  const volGain = (volPct / 100).toFixed(2);
  const sampleRate = 8000;
  const totalSamples = Math.floor(sampleRate * dur);
  const pcm = Buffer.alloc(totalSamples * 2);

  // Clean dual-tone security siren (880 Hz / 1320 Hz alternating every 0.35s)
  let phase = 0;
  for (let i = 0; i < totalSamples; i++) {
    const t = i / sampleRate;
    const freq = t % 0.7 < 0.35 ? 880 : 1320;
    phase += (2 * Math.PI * freq) / sampleRate;
    const sample = Math.round(Math.sin(phase) * 26000);
    pcm.writeInt16LE(sample, i * 2);
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-siren-'));
  const inRaw = path.join(tmpDir, 'siren.raw');
  const outFile = path.join(tmpDir, 'siren.alaw');
  try {
    fs.writeFileSync(inRaw, pcm);
    await new Promise<void>((resolve, reject) => {
      const p = spawn(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-f',
          's16le',
          '-ar',
          '8000',
          '-ac',
          '1',
          '-i',
          inRaw,
          '-af',
          `volume=${volGain},alimiter=limit=0.95`,
          '-f',
          'alaw',
          '-acodec',
          'pcm_alaw',
          outFile,
        ],
        { stdio: ['ignore', 'ignore', 'pipe'] },
      );
      let err = '';
      p.stderr.on('data', (c: Buffer) => (err += c.toString()));
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(err.trim() || `ffmpeg ${code}`))));
    });
    return fs.readFileSync(outFile);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

export async function generateFunSoundPcma(
  sound: 'siren' | 'dog' | 'whistle' | 'chime' | 'voice',
  durationSeconds = 5,
  volumePercent?: number,
): Promise<Buffer> {
  if (sound === 'voice') {
    return synthesizePortugueseTts('Olá! Já estou descendo para atender, só um instante por favor.');
  }
  if (sound === 'siren') {
    return generateSirenPcma(durationSeconds, volumePercent);
  }

  const settings = loadSettings();
  const volPct = Math.max(20, Math.min(250, volumePercent ?? settings.speakerVolume ?? 150));
  const volGain = (volPct / 100).toFixed(2);
  const sr = 8000;
  const dur = sound === 'dog' ? 3.2 : sound === 'whistle' ? 2.4 : 2.6;
  const totalSamples = Math.floor(sr * dur);
  const pcm = Buffer.alloc(totalSamples * 2);

  let phase = 0;
  for (let i = 0; i < totalSamples; i++) {
    const t = i / sr;
    let val = 0;

    if (sound === 'dog') {
      // Three realistic guard-dog barks (bursts at 0.3s, 1.1s, 2.0s)
      const bursts = [0.35, 1.15, 2.0];
      for (const b of bursts) {
        const dt = t - b;
        if (dt >= 0 && dt < 0.28) {
          const env = Math.sin((dt / 0.28) * Math.PI) * Math.exp(-dt * 4);
          const f = 260 - 110 * (dt / 0.28) + 45 * Math.sin(2 * Math.PI * 38 * dt);
          phase += (2 * Math.PI * f) / sr;
          const bark = Math.sin(phase) * 0.7 + Math.sin(phase * 2.1) * 0.35 + (Math.random() - 0.5) * 0.25;
          val += bark * env * 28000;
        }
      }
    } else if (sound === 'whistle') {
      // Playful ascending-descending pet whistle
      const seg = t % 1.1;
      if (t > 0.25 && seg < 0.75) {
        const p = seg / 0.75;
        const f = 1400 + 950 * Math.sin(p * Math.PI);
        phase += (2 * Math.PI * f) / sr;
        const env = Math.sin(p * Math.PI);
        val = Math.sin(phase) * env * 25000;
      }
    } else if (sound === 'chime') {
      // Pleasant 3-note chime (C5, E5, G5)
      const notes: Array<[number, number]> = [
        [0.3, 523.25],
        [0.8, 659.25],
        [1.3, 783.99],
      ];
      for (const [start, freq] of notes) {
        const dt = t - start;
        if (dt >= 0 && dt < 0.9) {
          val += Math.sin(2 * Math.PI * freq * dt) * Math.exp(-dt * 4.5) * 18000;
        }
      }
    }

    const clamped = Math.max(-32767, Math.min(32767, Math.round(val)));
    pcm.writeInt16LE(clamped, i * 2);
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-fun-'));
  const inRaw = path.join(tmpDir, 'sound.raw');
  const outFile = path.join(tmpDir, 'sound.alaw');
  try {
    fs.writeFileSync(inRaw, pcm);
    await new Promise<void>((resolve, reject) => {
      const p = spawn(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-f',
          's16le',
          '-ar',
          '8000',
          '-ac',
          '1',
          '-i',
          inRaw,
          '-af',
          `adelay=300:all=1,apad=pad_dur=0.6,volume=${volGain},alimiter=limit=0.95`,
          '-f',
          'alaw',
          '-acodec',
          'pcm_alaw',
          outFile,
        ],
        { stdio: ['ignore', 'ignore', 'pipe'] },
      );
      let err = '';
      p.stderr.on('data', (c: Buffer) => (err += c.toString()));
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(err.trim() || `ffmpeg ${code}`))));
    });
    return fs.readFileSync(outFile);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

export async function triggerCameraSiren(
  cameraId?: string,
  durationSeconds = 5,
  soundOverride?: 'siren' | 'dog' | 'whistle' | 'chime' | 'voice',
): Promise<void> {
  const sound = soundOverride ?? loadSettings().alarmSound ?? 'siren';
  const pcma = await generateFunSoundPcma(sound, durationSeconds);
  await playPcmaOnCamera(pcma, cameraId);
}

export async function synthesizePortugueseTts(text: string): Promise<Buffer> {
  const clean = text.trim().slice(0, 260);
  if (!clean) throw new Error('Texto vazio.');
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-tts-'));
  const aiffFile = path.join(tmpDir, 'tts.aiff');
  try {
    await new Promise<void>((resolve, reject) => {
      const p = spawn('say', ['-v', 'Luciana', '-o', aiffFile, '--', clean], {
        stdio: ['ignore', 'ignore', 'pipe'],
      });
      let err = '';
      p.stderr.on('data', (c: Buffer) => (err += c.toString()));
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(err.trim() || `say ${code}`))));
    });
    const aiffBuf = fs.readFileSync(aiffFile);
    return await convertAudioToPcma8k(aiffBuf, 'aiff');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

// Minimal MPEG-TS muxer for Tapo StreamTypePCMATapo (0x90) matching go2rtc/pkg/mpegts
function crc32Mpeg(data: Buffer): number {
  let crc = 0xffffffff;
  for (const byte of data) {
    crc ^= byte << 24;
    for (let i = 0; i < 8; i++) {
      crc = (crc & 0x80000000) !== 0 ? ((crc << 1) ^ 0x04c11db7) >>> 0 : (crc << 1) >>> 0;
    }
  }
  return crc >>> 0;
}

function buildTsPacket(pid: number, payloadUnitStart: boolean, cc: number, payload: Buffer): Buffer {
  const pkt = Buffer.alloc(188, 0xff);
  pkt[0] = 0x47;
  pkt[1] = (payloadUnitStart ? 0x40 : 0x00) | ((pid >> 8) & 0x1f);
  pkt[2] = pid & 0xff;
  const maxData = 184;
  if (payload.length >= maxData) {
    pkt[3] = 0x10 | (cc & 0x0f);
    payload.copy(pkt, 4, 0, maxData);
  } else {
    const padLen = maxData - payload.length;
    if (padLen === 1) {
      pkt[3] = 0x30 | (cc & 0x0f);
      pkt[4] = 0x00;
      payload.copy(pkt, 5);
    } else {
      pkt[3] = 0x30 | (cc & 0x0f);
      pkt[4] = padLen - 1;
      pkt[5] = 0x00;
      payload.copy(pkt, 4 + padLen);
    }
  }
  return pkt;
}

function buildTapoPatPmt(): Buffer {
  // PAT (PID 0x0000) -> PMT PID 0x1000
  const patSec = Buffer.from([
    0x00, 0xb0, 0x0d, 0x00, 0x01, 0xc1, 0x00, 0x00, 0x00, 0x01, 0xf0, 0x00,
  ]);
  const patCrc = Buffer.alloc(4);
  patCrc.writeUInt32BE(crc32Mpeg(patSec), 0);
  const patPkt = buildTsPacket(0x0000, true, 0, Buffer.concat([Buffer.from([0x00]), patSec, patCrc]));

  // PMT (PID 0x1000) -> StreamType 0x90 (Tapo PCMA) on PID 0x0100
  const pmtSec = Buffer.from([
    0x02, 0xb0, 0x12, 0x00, 0x01, 0xc1, 0x00, 0x00, 0xe1, 0x00, 0xf0, 0x00,
    0x90, 0xe1, 0x00, 0xf0, 0x00,
  ]);
  const pmtCrc = Buffer.alloc(4);
  pmtCrc.writeUInt32BE(crc32Mpeg(pmtSec), 0);
  const pmtPkt = buildTsPacket(0x1000, true, 0, Buffer.concat([Buffer.from([0x00]), pmtSec, pmtCrc]));

  return Buffer.concat([patPkt, pmtPkt]);
}

function buildTapoPesTs(pcmaChunk: Buffer, pts90k: number, ccRef: { cc: number }): Buffer {
  const pesLen = 3 + 5 + pcmaChunk.length;
  const pes = Buffer.alloc(14 + pcmaChunk.length);
  pes[0] = 0x00;
  pes[1] = 0x00;
  pes[2] = 0x01;
  pes[3] = 0xc0; // audio stream ID
  pes.writeUInt16BE(pesLen, 4);
  pes[6] = 0x80;
  pes[7] = 0x80; // PTS present
  pes[8] = 0x05;
  const pts = BigInt(pts90k) & 0x1ffffffffn;
  pes[9] = Number(0x21n | ((pts >> 29n) & 0x0en));
  pes[10] = Number((pts >> 22n) & 0xffn);
  pes[11] = Number(0x01n | ((pts >> 14n) & 0xfen));
  pes[12] = Number((pts >> 7n) & 0xffn);
  pes[13] = Number(0x01n | ((pts << 1n) & 0xfen));
  pcmaChunk.copy(pes, 14);

  const packets: Buffer[] = [];
  for (let off = 0; off < pes.length; off += 184) {
    const slice = pes.subarray(off, Math.min(off + 184, pes.length));
    packets.push(buildTsPacket(0x0100, off === 0, ccRef.cc, slice));
    ccRef.cc = (ccRef.cc + 1) & 0x0f;
  }
  return Buffer.concat(packets);
}

interface DigestChallenge {
  realm: string;
  nonce: string;
  opaque?: string;
  qop?: string;
  encryptType?: string;
}

function parseChallenge(header: string): DigestChallenge | null {
  const realm = /realm="([^"]+)"/.exec(header)?.[1];
  const nonce = /nonce="([^"]+)"/.exec(header)?.[1];
  if (!realm || !nonce) return null;
  return {
    realm,
    nonce,
    opaque: /opaque="([^"]+)"/.exec(header)?.[1],
    qop: /qop="([^"]+)"/.exec(header)?.[1],
    encryptType: /encrypt_type="([^"]+)"/.exec(header)?.[1],
  };
}

async function fetchChallenge(ip: string, port = 8800): Promise<DigestChallenge> {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host: ip, port }, () => {
      sock.write(
        `POST /stream HTTP/1.1\r\nHost: ${ip}:${port}\r\nContent-Type: multipart/mixed; boundary=${BOUNDARY}\r\nContent-Length: 0\r\n\r\n`,
      );
    });
    sock.setTimeout(6000);
    let data = '';
    sock.on('data', (chunk) => {
      data += chunk.toString('latin1');
      if (data.includes('\r\n\r\n')) {
        sock.destroy();
        const ch = parseChallenge(data);
        if (ch) resolve(ch);
        else reject(new Error('A câmera não retornou desafio de autenticação na porta 8800.'));
      }
    });
    sock.on('timeout', () => {
      sock.destroy();
      reject(
        new Error(
          'Timeout na porta 8800 (a Tapo C200 pode estar com bloqueio temporário por tentativas 401 — aguarde ~5 min ou reinicie a câmera no app Tapo).',
        ),
      );
    });
    sock.on('error', (err) => reject(err));
  });
}

function buildDigestHeader(challenge: DigestChallenge, username: string, hashedPassword: string): string {
  const cnonce = crypto.randomBytes(16).toString('hex');
  const nc = '00000001';
  const uri = '/stream';
  const qop = challenge.qop || 'auth';
  const ha1 = md5(`${username}:${challenge.realm}:${hashedPassword}`);
  const ha2 = md5(`POST:${uri}`);
  const response = md5(`${ha1}:${challenge.nonce}:${nc}:${cnonce}:${qop}:${ha2}`);

  const parts = [
    `username="${username}"`,
    `realm="${challenge.realm}"`,
    `nonce="${challenge.nonce}"`,
    `uri="${uri}"`,
    `qop=${qop}`,
    `nc=${nc}`,
    `cnonce="${cnonce}"`,
    `response="${response}"`,
  ];
  if (challenge.opaque) parts.push(`opaque="${challenge.opaque}"`);
  return `Digest ${parts.join(', ')}`;
}

export async function playPcmaOnCamera(pcma: Buffer, cameraId?: string): Promise<void> {
  const settings = loadSettings();
  const cam = getCameraById(cameraId, settings);
  const cloudPass = settings.tapoCloudPass?.trim() || resolveCameraCredentials(settings, cam).pass;
  if (!cloudPass) {
    throw new Error('Configure a senha da conta TP-Link/Tapo em Ajustes → Passo 2.');
  }

  const challenge = await fetchChallenge(cam.ip, 8800);
  // Single exact attempt matching go2rtc encrypt_type="3" -> SHA256 uppercase, else MD5 uppercase
  const hashedPass =
    challenge.encryptType === '3'
      ? sha256(cloudPass).toUpperCase()
      : md5(cloudPass).toUpperCase();

  const auth = buildDigestHeader(challenge, 'admin', hashedPass);

  await new Promise<void>((resolve, reject) => {
    stopActiveAudio();
    const sock = net.createConnection({ host: cam.ip, port: 8800 }, () => {
      activeTalkSocket = sock;
      sock.write(
        `POST /stream HTTP/1.1\r\n` +
          `Host: ${cam.ip}:8800\r\n` +
          `Authorization: ${auth}\r\n` +
          `Content-Type: multipart/mixed; boundary=${BOUNDARY}\r\n\r\n`,
      );
    });

    sock.setTimeout(12000);
    let phase: 'http' | 'session' | 'streaming' = 'http';
    let buf = '';
    let done = false;

    const fail = (msg: string) => {
      if (done) return;
      done = true;
      sock.destroy();
      reject(new Error(msg));
    };

    sock.on('data', async (chunk) => {
      if (phase === 'streaming') return;
      buf += chunk.toString('latin1');

      if (phase === 'http') {
        if (!buf.includes('\r\n\r\n')) return;
        const statusLine = buf.split('\r\n')[0] || '';
        if (!statusLine.includes('200')) {
          fail(`Câmera recusou autenticação do alto-falante (${statusLine}). Verifique a senha da conta Tapo.`);
          return;
        }
        phase = 'session';
        buf = buf.slice(buf.indexOf('\r\n\r\n') + 4);

        const reqBody = '{"params":{"talk":{"mode":"aec"},"method":"get"},"seq":3,"type":"request"}';
        const part =
          `--${BOUNDARY}\r\n` +
          `Content-Type: application/json\r\n` +
          `Content-Length: ${Buffer.byteLength(reqBody)}\r\n\r\n` +
          `${reqBody}\r\n`;
        sock.write(part);
      }

      if (phase === 'session') {
        const m = /"session_id"\s*:\s*"([^"]+)"/.exec(buf);
        if (!m) return;
        phase = 'streaming';
        const sessionId = m[1];

        const writePart = (tsData: Buffer) => {
          const head =
            `--${BOUNDARY}\r\n` +
            `Content-Type: audio/mp2t\r\n` +
            `X-If-Encrypt: 0\r\n` +
            `X-Session-Id: ${sessionId}\r\n` +
            `Content-Length: ${tsData.length}\r\n\r\n`;
          sock.write(head);
          sock.write(tsData);
        };

        // 1. PAT + PMT header
        writePart(buildTapoPatPmt());

        // 2. Audio chunks (320 bytes = 40ms @ 8000 Hz -> 3600 ticks @ 90kHz)
        const ccRef = { cc: 0 };
        let pts = 0;
        const chunkSize = 320;
        for (let off = 0; off < pcma.length; off += chunkSize) {
          if (sock.destroyed) break;
          const slice = pcma.subarray(off, Math.min(off + chunkSize, pcma.length));
          writePart(buildTapoPesTs(slice, pts, ccRef));
          pts += Math.round((slice.length * 90000) / 8000);
          await new Promise((r) => setTimeout(r, 38));
        }

        await new Promise((r) => setTimeout(r, 700));
        if (!done) {
          done = true;
          sock.destroy();
          resolve();
        }
      }
    });

    sock.on('timeout', () => fail('Timeout aguardando resposta da porta 8800 da câmera.'));
    sock.on('error', (err) => fail(err.message));
  });
}
