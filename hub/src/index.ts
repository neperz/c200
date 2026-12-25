import fs from 'node:fs';
import path from 'node:path';
import express from 'express';
import cors from 'cors';
import {
  detectStorageDestinations,
  getLanIp,
  getPublicSettings,
  getStorageDirs,
  HUB_ROOT,
  loadSettings,
  saveSettings,
} from './config.js';
import {
  ptzContinuousMove,
  ptzGetPresets,
  ptzGotoHome,
  ptzGotoPreset,
  ptzSetPreset,
  ptzStop,
  testOnvifConnection,
} from './onvif.js';
import { liveStreamHub } from './stream.js';
import { storageRecorder } from './recorder.js';
import { summarizeTimelineItem } from './ai.js';
import { buildWhatsAppLink, sendEmailShare } from './share.js';

const PORT = Number(process.env.PORT || 8787);
const app = express();

app.use(cors({ origin: '*' }));
app.use(express.json({ limit: '5mb' }));

// Health & Status
app.get('/api/status', async (_req, res) => {
  const settings = getPublicSettings();
  const stream = liveStreamHub.getStatus();
  const storage = storageRecorder.getStatus();
  res.json({
    ok: true,
    hubVersion: '1.0.0',
    lanIp: getLanIp(),
    port: PORT,
    camera: {
      name: settings.cameraName,
      ip: settings.cameraIp,
      streamPath: settings.streamPath,
      hasCreds: settings.hasCameraCreds,
    },
    stream,
    storage,
    ai: {
      provider: settings.hasGeminiKey ? 'gemini' : 'demo',
      model: settings.geminiModel,
    },
  });
});

app.get('/api/camera/test', async (_req, res) => {
  const onvif = await testOnvifConnection();
  let snapshotOk = false;
  let snapshotError: string | undefined;
  try {
    const buf = await liveStreamHub.getSnapshotBuffer();
    snapshotOk = buf.length > 100;
  } catch (err) {
    snapshotError = err instanceof Error ? err.message : String(err);
  }
  res.json({ ok: onvif.ok && snapshotOk, onvif, snapshot: { ok: snapshotOk, error: snapshotError } });
});

// Live MJPEG stream
app.get('/api/live/mjpeg', (_req, res) => {
  liveStreamHub.addClient(res);
});

// Instant snapshot (raw JPEG)
app.get('/api/snapshot', async (_req, res) => {
  try {
    const buf = await liveStreamHub.getSnapshotBuffer();
    res.setHeader('Content-Type', 'image/jpeg');
    res.setHeader('Cache-Control', 'no-store');
    res.send(buf);
  } catch (err) {
    res.status(502).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Capture and persist snapshot to Timeline
app.post('/api/snapshots', async (_req, res) => {
  try {
    const saved = await liveStreamHub.captureAndSaveSnapshot();
    res.json({
      ok: true,
      item: {
        id: saved.id,
        type: 'snapshot',
        date: saved.timestamp.slice(0, 10),
        timestamp: saved.timestamp,
        filename: saved.filename,
        sizeBytes: saved.sizeBytes,
        mediaUrl: `/api/media/snapshot/${encodeURIComponent(saved.timestamp.slice(0, 10))}/${encodeURIComponent(saved.filename)}`,
        thumbUrl: `/api/media/snapshot/${encodeURIComponent(saved.timestamp.slice(0, 10))}/${encodeURIComponent(saved.filename)}`,
      },
    });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// PTZ Controls
app.post('/api/ptz/move', async (req, res) => {
  try {
    const pan = Number(req.body?.pan ?? 0);
    const tilt = Number(req.body?.tilt ?? 0);
    const durationMs = Number(req.body?.durationMs ?? 450);
    await ptzContinuousMove(pan, tilt, durationMs);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/stop', async (_req, res) => {
  try {
    await ptzStop();
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/home', async (_req, res) => {
  try {
    await ptzGotoHome();
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.get('/api/ptz/presets', async (_req, res) => {
  try {
    const presets = await ptzGetPresets();
    res.json({ ok: true, presets });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/presets', async (req, res) => {
  try {
    const name = String(req.body?.name || `Ponto ${Date.now().toString().slice(-3)}`);
    const token = await ptzSetPreset(name);
    res.json({ ok: true, token, name });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/presets/:token/goto', async (req, res) => {
  try {
    await ptzGotoPreset(req.params.token);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Storage & Timeline (Google Photos style)
app.get('/api/timeline', async (req, res) => {
  await storageRecorder.generateMissingThumbnails().catch(() => {});
  const limit = Math.min(500, Math.max(10, Number(req.query.limit || 200)));
  const items = storageRecorder.listTimeline(limit);
  res.json({ ok: true, items, storage: storageRecorder.getStatus() });
});

app.post('/api/recording/toggle', (req, res) => {
  const enable = Boolean(req.body?.enabled);
  saveSettings({ recordingEnabled: enable });
  if (enable) {
    storageRecorder.start();
  } else {
    storageRecorder.stop();
  }
  res.json({ ok: true, recording: enable });
});

app.delete('/api/timeline/:id', (req, res) => {
  const ok = storageRecorder.deleteItem(req.params.id);
  res.status(ok ? 200 : 404).json({ ok });
});

// Media streaming with Range support
app.get('/api/media/video/:filename', (req, res) => {
  const filename = path.basename(req.params.filename);
  const { recordingsDir } = getStorageDirs();
  const filePath = path.join(recordingsDir, filename);
  if (!fs.existsSync(filePath)) return res.status(404).end();

  const stat = fs.statSync(filePath);
  const range = req.headers.range;
  if (range) {
    const parts = range.replace(/bytes=/, '').split('-');
    const start = parseInt(parts[0], 10);
    const end = parts[1] ? parseInt(parts[1], 10) : stat.size - 1;
    res.writeHead(206, {
      'Content-Range': `bytes ${start}-${end}/${stat.size}`,
      'Accept-Ranges': 'bytes',
      'Content-Length': end - start + 1,
      'Content-Type': 'video/mp4',
    });
    fs.createReadStream(filePath, { start, end }).pipe(res);
  } else {
    res.writeHead(200, {
      'Content-Length': stat.size,
      'Content-Type': 'video/mp4',
    });
    fs.createReadStream(filePath).pipe(res);
  }
});

app.get('/api/media/thumb/:filename', (req, res) => {
  const filename = path.basename(req.params.filename);
  const { thumbsDir } = getStorageDirs();
  const filePath = path.join(thumbsDir, filename);
  if (!fs.existsSync(filePath)) return res.status(404).end();
  res.sendFile(filePath);
});

app.get('/api/media/snapshot/:day/:filename', (req, res) => {
  const day = path.basename(req.params.day);
  const filename = path.basename(req.params.filename);
  const { snapshotsDir } = getStorageDirs();
  const filePath = path.join(snapshotsDir, day, filename);
  if (!fs.existsSync(filePath)) return res.status(404).end();
  res.sendFile(filePath);
});

app.get('/api/storage/destinations', (_req, res) => {
  res.json({
    ok: true,
    destinations: detectStorageDestinations(),
    activeBaseDir: getStorageDirs().baseDir,
  });
});

// AI Video Summary
app.post('/api/ai/summarize', async (req, res) => {
  try {
    const itemId = String(req.body?.itemId || '');
    const customPrompt = req.body?.prompt ? String(req.body.prompt) : undefined;
    if (!itemId) return res.status(400).json({ ok: false, error: 'itemId obrigatório.' });
    const summary = await summarizeTimelineItem(itemId, customPrompt);
    res.json({ ok: true, summary });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Share via Email / WhatsApp
app.post('/api/share/email', async (req, res) => {
  try {
    const result = await sendEmailShare({
      to: req.body?.to,
      subject: req.body?.subject,
      message: req.body?.message,
      itemId: req.body?.itemId,
      attachLiveSnapshot: Boolean(req.body?.attachLiveSnapshot),
    });
    res.json(result);
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/share/whatsapp-link', (req, res) => {
  const settings = loadSettings();
  const phone = String(req.body?.phone || settings.whatsappDefaultNumber || '');
  const text = String(req.body?.text || `Registro da câmera ${settings.cameraName}`);
  res.json({ ok: true, url: buildWhatsAppLink(phone, text) });
});

// Settings
app.get('/api/settings', (_req, res) => {
  res.json({ ok: true, settings: getPublicSettings() });
});

app.put('/api/settings', (req, res) => {
  const body = req.body ?? {};
  const patch: Record<string, unknown> = {};
  const allowedKeys = [
    'cameraName',
    'cameraIp',
    'rtspPort',
    'onvifPort',
    'streamPath',
    'keyFilePath',
    'cameraUser',
    'cameraPass',
    'recordingEnabled',
    'recordingMode',
    'motionSensitivity',
    'segmentSeconds',
    'retentionDays',
    'maxStorageGb',
    'storageMode',
    'storagePath',
    'geminiApiKey',
    'geminiModel',
    'whatsappDefaultNumber',
    'smtpHost',
    'smtpPort',
    'smtpSecure',
    'smtpUser',
    'smtpPass',
    'emailDefaultTo',
  ];

  for (const key of allowedKeys) {
    if (key === 'storagePath' && typeof body[key] === 'string') {
      patch[key] = body[key];
    } else if (body[key] !== undefined && body[key] !== '') {
      patch[key] = body[key];
    } else if (typeof body[key] === 'boolean' || typeof body[key] === 'number') {
      patch[key] = body[key];
    }
  }

  const prev = loadSettings();
  const next = saveSettings(patch);

  if (
    prev.cameraIp !== next.cameraIp ||
    prev.streamPath !== next.streamPath ||
    prev.cameraUser !== next.cameraUser ||
    prev.cameraPass !== next.cameraPass ||
    prev.storagePath !== next.storagePath ||
    prev.recordingMode !== next.recordingMode ||
    prev.motionSensitivity !== next.motionSensitivity
  ) {
    liveStreamHub.restart();
    storageRecorder.restart();
  } else if (prev.recordingEnabled !== next.recordingEnabled) {
    if (next.recordingEnabled) storageRecorder.start();
    else storageRecorder.stop();
  }

  res.json({ ok: true, settings: getPublicSettings() });
});

// Serve built Web SPA locally (avoids HTTPS mixed-content when using on LAN)
const WEB_DIR = path.resolve(HUB_ROOT, '..', 'docs');
if (fs.existsSync(WEB_DIR)) {
  app.get('/', (_req, res) => {
    const indexPath = path.join(WEB_DIR, 'index.html');
    if (!fs.existsSync(indexPath)) return res.status(404).end();
    const html = fs.readFileSync(indexPath, 'utf-8').replace(/<base href="[^"]*">/, '<base href="/">');
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.send(html);
  });
  app.use(express.static(WEB_DIR, { index: false }));
}

app.listen(PORT, '0.0.0.0', () => {
  const lanIp = getLanIp();
  console.log(`C200 Hub rodando em:`);
  console.log(`  Local: http://localhost:${PORT}`);
  console.log(`  Rede:  http://${lanIp}:${PORT}`);
  if (loadSettings().recordingEnabled) {
    storageRecorder.start();
  }
});
