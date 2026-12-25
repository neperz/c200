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

export async function convertAudioToPcma8k(inputBuf: Buffer, ext = 'm4a'): Promise<Buffer> {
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
  const opaque = /opaque="([^"]+)"/.exec(header)?.[1];
  const qop = /qop="([^"]+)"/.exec(header)?.[1];
  const encryptType = /encrypt_type="([^"]+)"/.exec(header)?.[1];
  return { realm, nonce, opaque, qop, encryptType };
}

async function fetchChallenge(ip: string, port = 8800): Promise<DigestChallenge> {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host: ip, port }, () => {
      sock.write(
        `POST /stream HTTP/1.1\r\nHost: ${ip}:${port}\r\nContent-Type: multipart/mixed; boundary=${BOUNDARY}\r\nContent-Length: 0\r\n\r\n`,
      );
    });
    sock.setTimeout(5000);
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
      reject(new Error('Timeout conectando ao alto-falante da câmera (porta 8800).'));
    });
    sock.on('error', (err) => reject(err));
  });
}

function buildDigestHeader(
  challenge: DigestChallenge,
  username: string,
  hashedPassword: string,
): string {
  const cnonce = crypto.randomBytes(6).toString('hex');
  const nc = '00000001';
  const uri = '/stream';
  const ha1 = md5(`${username}:${challenge.realm}:${hashedPassword}`);
  const ha2 = md5(`POST:${uri}`);
  const response = challenge.qop
    ? md5(`${ha1}:${challenge.nonce}:${nc}:${cnonce}:auth:${ha2}`)
    : md5(`${ha1}:${challenge.nonce}:${ha2}`);

  const parts = [
    `username="${username}"`,
    `realm="${challenge.realm}"`,
    `nonce="${challenge.nonce}"`,
    `uri="${uri}"`,
    `response="${response}"`,
  ];
  if (challenge.qop) parts.push(`qop=auth`, `nc=${nc}`, `cnonce="${cnonce}"`);
  if (challenge.opaque) parts.push(`opaque="${challenge.opaque}"`);
  return `Digest ${parts.join(', ')}`;
}

async function tryStreamPcma(
  ip: string,
  port: number,
  challenge: DigestChallenge,
  username: string,
  hashedPassword: string,
  pcma: Buffer,
): Promise<{ ok: boolean; statusLine: string }> {
  return new Promise((resolve, reject) => {
    const auth = buildDigestHeader(challenge, username, hashedPassword);
    const sock = net.createConnection({ host: ip, port }, () => {
      const initPayload = JSON.stringify({
        type: 'request',
        seq: 1,
        params: {
          talk: { mode: 'half_duplex' },
          method: 'get',
        },
      });
      const initPart =
        `--${BOUNDARY}\r\n` +
        `Content-Type: application/json\r\n` +
        `Content-Length: ${Buffer.byteLength(initPayload)}\r\n\r\n` +
        `${initPayload}\r\n`;

      const headers =
        `POST /stream HTTP/1.1\r\n` +
        `Host: ${ip}:${port}\r\n` +
        `Authorization: ${auth}\r\n` +
        `Content-Type: multipart/mixed; boundary=${BOUNDARY}\r\n` +
        `Connection: keep-alive\r\n\r\n`;

      sock.write(headers + initPart);
    });

    sock.setTimeout(15000);
    let headBuf = '';
    let resolved = false;
    let streaming = false;

    const finish = (ok: boolean, statusLine: string) => {
      if (resolved) return;
      resolved = true;
      sock.destroy();
      resolve({ ok, statusLine });
    };

    sock.on('data', async (chunk) => {
      if (streaming) return;
      headBuf += chunk.toString('latin1');
      if (!headBuf.includes('\r\n\r\n')) return;
      const statusLine = headBuf.split('\r\n')[0] || '';
      if (!statusLine.includes('200')) {
        finish(false, statusLine);
        return;
      }

      streaming = true;
      const sessionMatch = /"session_id"\s*:\s*"([^"]+)"/.exec(headBuf);
      const sessionId = sessionMatch?.[1] ?? '1';

      // Stream 320-byte PCMA chunks (40ms each at 8000 Hz)
      const chunkSize = 320;
      for (let offset = 0; offset < pcma.length; offset += chunkSize) {
        if (sock.destroyed) break;
        const slice = pcma.subarray(offset, Math.min(offset + chunkSize, pcma.length));
        const partHead =
          `--${BOUNDARY}\r\n` +
          `Content-Type: audio/G711\r\n` +
          `X-Session-Id: ${sessionId}\r\n` +
          `X-If-Encrypt: 0\r\n` +
          `Content-Length: ${slice.length}\r\n\r\n`;
        sock.write(partHead);
        sock.write(slice);
        sock.write('\r\n');
        await new Promise((r) => setTimeout(r, 38));
      }

      // Give speaker a brief tail to flush final buffer
      await new Promise((r) => setTimeout(r, 250));
      finish(true, statusLine);
    });

    sock.on('timeout', () => finish(false, 'TIMEOUT'));
    sock.on('error', (err) => {
      if (!resolved) {
        resolved = true;
        reject(err);
      }
    });
  });
}

export async function playPcmaOnCamera(pcma: Buffer, cameraId?: string): Promise<void> {
  const settings = loadSettings();
  const cam = getCameraById(cameraId, settings);
  const cloudPass = settings.tapoCloudPass?.trim();
  const localCreds = resolveCameraCredentials(settings, cam);

  const candidates: Array<{ user: string; hash: string }> = [];
  if (cloudPass) {
    // Tapo Streamd encrypt_type=3 uses SHA256 uppercase (newer firmware) or MD5 uppercase (older firmware)
    candidates.push({ user: 'admin', hash: sha256(cloudPass).toUpperCase() });
    candidates.push({ user: 'admin', hash: md5(cloudPass).toUpperCase() });
    candidates.push({ user: 'admin', hash: cloudPass });
  }
  if (localCreds.user && localCreds.pass) {
    candidates.push({ user: 'admin', hash: sha256(localCreds.pass).toUpperCase() });
    candidates.push({ user: 'admin', hash: md5(localCreds.pass).toUpperCase() });
    candidates.push({ user: localCreds.user, hash: localCreds.pass });
  }

  let lastStatus = 'Sem credenciais';
  for (const cand of candidates) {
    const challenge = await fetchChallenge(cam.ip, 8800);
    const res = await tryStreamPcma(cam.ip, 8800, challenge, cand.user, cand.hash, pcma);
    if (res.ok) return;
    lastStatus = res.statusLine;
  }

  throw new Error(
    cloudPass
      ? `A câmera recusou a autenticação do alto-falante (${lastStatus}). Verifique a senha da conta TP-Link/Tapo em Ajustes.`
      : 'Configure a "Senha da conta Tapo (alto-falante)" em Ajustes → Passo 2 (a mesma senha usada para entrar no app Tapo) para liberar o alto-falante da C200.',
  );
}
