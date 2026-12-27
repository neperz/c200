import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import express from 'express';
import cors from 'cors';
import {
  type CameraConfig,
  detectStorageDestinations,
  getCameraById,
  getLanIp,
  getPublicCameras,
  getPublicSettings,
  getStorageDirs,
  HUB_ROOT,
  listCameras,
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
import {
  convertAudioToPcma8k,
  playPcmaOnCamera,
  stopActiveAudio,
  synthesizePortugueseTts,
  triggerCameraSiren,
} from './talk.js';
import {
  buildDailyDiary,
  generateDailyTimelapse,
  patrolManager,
  setPrivacyMode,
  soundDetector,
  streamLiveAudioMp3,
} from './smart.js';
import { getTvStatus, launchTvApp, openCameraOnTv, pairTv, sendTvKey, wakeTv } from './tv.js';

const PORT = Number(process.env.PORT || 8787);
const app = express();

app.use(cors({ origin: '*' }));
app.use(express.json({ limit: '15mb' }));

function isPrivateLanRequest(req: express.Request): boolean {
  if (req.headers['cf-connecting-ip'] || req.headers['cf-ray'] || req.headers['x-forwarded-for']) {
    return false;
  }
  const ip = (req.socket.remoteAddress || '').replace(/^::ffff:/, '');
  return (
    ip === '127.0.0.1' ||
    ip === '::1' ||
    ip.startsWith('192.168.') ||
    ip.startsWith('10.') ||
    /^172\.(1[6-9]|2\d|3[0-1])\./.test(ip)
  );
}

// Protect all /api/* routes when accessed externally (e.g. via Cloudflare Tunnel)
app.use('/api', (req, res, next) => {
  if (req.method === 'OPTIONS') return next();
  if (isPrivateLanRequest(req)) return next();

  const expected = loadSettings().accessToken.trim();
  if (!expected) return next();

  const bearer = req.headers.authorization?.replace(/^Bearer\s+/i, '').trim() || '';
  const headerToken = String(req.headers['x-hub-token'] || '').trim();
  const queryToken = typeof req.query.token === 'string' ? req.query.token.trim() : '';
  const provided = bearer || headerToken || queryToken;

  if (provided === expected) return next();
  return res.status(401).json({
    ok: false,
    authRequired: true,
    error: 'Token de acesso externo obrigatório. Informe o token em Ajustes → Passo 1.',
  });
});

function readActiveTunnelUrl(): string | null {
  const candidates = [
    path.join(os.homedir(), 'Library', 'Logs', 'c200-tunnel.err.log'),
    path.join(os.homedir(), 'Library', 'Logs', 'c200-tunnel.log'),
  ];
  for (const file of candidates) {
    try {
      if (!fs.existsSync(file)) continue;
      const content = fs.readFileSync(file, 'utf-8');
      const matches = content.match(/https:\/\/[a-z0-9-]+\.trycloudflare\.com/gi);
      if (matches && matches.length > 0) {
        return matches[matches.length - 1];
      }
    } catch {
      // ignore
    }
  }
  return null;
}

app.get('/api/tunnel', (_req, res) => {
  res.json({
    ok: true,
    tunnelUrl: readActiveTunnelUrl(),
    tokenConfigured: Boolean(loadSettings().accessToken.trim()),
  });
});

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
    audio: {
      speakerVolume: settings.speakerVolume,
    },
    alarm: {
      armed: settings.alarmArmed,
      autoSiren: settings.alarmAutoSiren,
      sound: settings.alarmSound,
      lastAlarmAt: storage.lastAlarmAt,
    },
    smart: {
      privacyMode: settings.privacyMode,
      patrolEnabled: settings.patrolEnabled,
      soundDetection: soundDetector.getStatus(),
    },
  });
});

// Multi-camera CRUD & Live Monitor endpoints
app.get('/api/cameras', (_req, res) => {
  const cams = getPublicCameras().map((c) => ({
    ...c,
    stream: liveStreamHub.getStatus(c.id),
    mjpegUrl: `/api/cameras/${encodeURIComponent(c.id)}/mjpeg`,
    mosaicUrl: `/api/cameras/${encodeURIComponent(c.id)}/mjpeg?quality=mosaic`,
    snapshotUrl: `/api/cameras/${encodeURIComponent(c.id)}/snapshot`,
  }));
  res.json({ ok: true, cameras: cams });
});

app.post('/api/cameras', (req, res) => {
  const body = req.body ?? {};
  const name = String(body.name || '').trim();
  const ip = String(body.ip || '').trim();
  if (!name || !ip) {
    return res.status(400).json({ ok: false, error: 'Nome e IP da câmera são obrigatórios.' });
  }
  const settings = loadSettings();
  const id = `cam-${Date.now().toString(36)}`;
  const nextCam: CameraConfig = {
    id,
    name,
    ip,
    rtspPort: Number(body.rtspPort || 554),
    onvifPort: Number(body.onvifPort || 2020),
    streamPath: body.streamPath === 'stream1' ? 'stream1' : 'stream2',
    user: body.user ? String(body.user).trim() : undefined,
    pass: body.pass ? String(body.pass).trim() : undefined,
    enabled: true,
  };
  saveSettings({ cameras: [...listCameras(settings), nextCam] });
  res.json({ ok: true, camera: getPublicCameras().find((c) => c.id === id) });
});

app.put('/api/cameras/:id', (req, res) => {
  const id = req.params.id;
  const body = req.body ?? {};
  const settings = loadSettings();
  const cams = listCameras(settings);
  const idx = cams.findIndex((c) => c.id === id);
  if (idx === -1) return res.status(404).json({ ok: false, error: 'Câmera não encontrada.' });
  const prev = cams[idx];
  const updated: CameraConfig = {
    ...prev,
    name: body.name ? String(body.name).trim() : prev.name,
    ip: body.ip ? String(body.ip).trim() : prev.ip,
    rtspPort: body.rtspPort ? Number(body.rtspPort) : prev.rtspPort,
    onvifPort: body.onvifPort ? Number(body.onvifPort) : prev.onvifPort,
    streamPath: body.streamPath === 'stream1' || body.streamPath === 'stream2' ? body.streamPath : prev.streamPath,
    user: body.user !== undefined ? String(body.user).trim() || undefined : prev.user,
    pass: body.pass !== undefined && String(body.pass).trim() !== '' ? String(body.pass).trim() : prev.pass,
    enabled: typeof body.enabled === 'boolean' ? body.enabled : prev.enabled,
  };
  cams[idx] = updated;
  saveSettings({ cameras: cams });
  liveStreamHub.restart(id);
  res.json({ ok: true, camera: getPublicCameras().find((c) => c.id === id) });
});

app.delete('/api/cameras/:id', (req, res) => {
  const id = req.params.id;
  const settings = loadSettings();
  const cams = listCameras(settings);
  if (cams.length <= 1) {
    return res.status(400).json({ ok: false, error: 'Mantenha pelo menos 1 câmera configurada.' });
  }
  const filtered = cams.filter((c) => c.id !== id);
  if (filtered.length === cams.length) {
    return res.status(404).json({ ok: false, error: 'Câmera não encontrada.' });
  }
  liveStreamHub.stopCamera(id);
  saveSettings({ cameras: filtered });
  res.json({ ok: true });
});

app.get('/api/cameras/:id/mjpeg', (req, res) => {
  const quality = req.query.quality === 'mosaic' ? 'mosaic' : 'full';
  liveStreamHub.addClient(res, req.params.id, quality);
});

app.get('/api/cameras/:id/audio', (req, res) => {
  streamLiveAudioMp3(res, req.params.id);
});

app.get('/api/live/audio', (req, res) => {
  const cameraId = req.query.cameraId ? String(req.query.cameraId) : undefined;
  streamLiveAudioMp3(res, cameraId);
});

app.get('/api/cameras/:id/snapshot', async (req, res) => {
  try {
    const buf = await liveStreamHub.getSnapshotBuffer(req.params.id);
    res.setHeader('Content-Type', 'image/jpeg');
    res.setHeader('Cache-Control', 'no-store');
    res.send(buf);
  } catch (err) {
    res.status(502).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/cameras/:id/snapshots', async (req, res) => {
  try {
    const saved = await liveStreamHub.captureAndSaveSnapshot(req.params.id);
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

app.get('/api/cameras/:id/test', async (req, res) => {
  const cam = getCameraById(req.params.id);
  const onvif = await testOnvifConnection(cam.id);
  let snapshotOk = false;
  let snapshotError: string | undefined;
  try {
    const buf = await liveStreamHub.getSnapshotBuffer(cam.id);
    snapshotOk = buf.length > 100;
  } catch (err) {
    snapshotError = err instanceof Error ? err.message : String(err);
  }
  res.json({ ok: onvif.ok && snapshotOk, onvif, snapshot: { ok: snapshotOk, error: snapshotError } });
});

app.get('/api/camera/test', async (req, res) => {
  const cameraId = req.query.cameraId ? String(req.query.cameraId) : undefined;
  const onvif = await testOnvifConnection(cameraId);
  let snapshotOk = false;
  let snapshotError: string | undefined;
  try {
    const buf = await liveStreamHub.getSnapshotBuffer(cameraId);
    snapshotOk = buf.length > 100;
  } catch (err) {
    snapshotError = err instanceof Error ? err.message : String(err);
  }
  res.json({ ok: onvif.ok && snapshotOk, onvif, snapshot: { ok: snapshotOk, error: snapshotError } });
});

// Live MJPEG stream (default camera or ?cameraId=)
app.get('/api/live/mjpeg', (req, res) => {
  const cameraId = req.query.cameraId ? String(req.query.cameraId) : undefined;
  const quality = req.query.quality === 'mosaic' ? 'mosaic' : 'full';
  liveStreamHub.addClient(res, cameraId, quality);
});

// Instant snapshot (raw JPEG)
app.get('/api/snapshot', async (req, res) => {
  try {
    const cameraId = req.query.cameraId ? String(req.query.cameraId) : undefined;
    const buf = await liveStreamHub.getSnapshotBuffer(cameraId);
    res.setHeader('Content-Type', 'image/jpeg');
    res.setHeader('Cache-Control', 'no-store');
    res.send(buf);
  } catch (err) {
    res.status(502).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Capture and persist snapshot to Timeline
app.post('/api/snapshots', async (req, res) => {
  try {
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    const saved = await liveStreamHub.captureAndSaveSnapshot(cameraId);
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

// PTZ Controls (supports optional cameraId in body or query)
app.post('/api/ptz/move', async (req, res) => {
  try {
    const pan = Number(req.body?.pan ?? 0);
    const tilt = Number(req.body?.tilt ?? 0);
    const durationMs = Number(req.body?.durationMs ?? 450);
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    await ptzContinuousMove(pan, tilt, durationMs, cameraId);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/stop', async (req, res) => {
  try {
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    await ptzStop(cameraId);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/home', async (req, res) => {
  try {
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    await ptzGotoHome(cameraId);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.get('/api/ptz/presets', async (req, res) => {
  try {
    const cameraId = req.query.cameraId ? String(req.query.cameraId) : undefined;
    const presets = await ptzGetPresets(cameraId);
    res.json({ ok: true, presets });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/presets', async (req, res) => {
  try {
    const name = String(req.body?.name || `Ponto ${Date.now().toString().slice(-3)}`);
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    const token = await ptzSetPreset(name, cameraId);
    res.json({ ok: true, token, name });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/ptz/presets/:token/goto', async (req, res) => {
  try {
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    await ptzGotoPreset(req.params.token, cameraId);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Storage & Timeline (Google Photos infinite scroll + day filter)
app.get('/api/timeline', async (req, res) => {
  storageRecorder.generateMissingThumbnails().catch(() => {});
  const limit = Math.min(500, Math.max(20, Number(req.query.limit || 120)));
  const offset = Math.max(0, Number(req.query.offset || 0));
  const dateFilter = typeof req.query.date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(req.query.date)
    ? req.query.date
    : undefined;
  const page = storageRecorder.listTimelinePage(limit, offset, dateFilter);
  res.json({
    ok: true,
    items: page.items,
    total: page.total,
    hasMore: page.hasMore,
    availableDates: page.availableDates,
    storage: storageRecorder.getStatus(),
  });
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

// Two-way audio (Talk to Camera Speaker)
app.post('/api/talk/audio', async (req, res) => {
  try {
    const audioBase64 = String(req.body?.audioBase64 || '');
    const ext = String(req.body?.ext || 'wav');
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    if (!audioBase64) return res.status(400).json({ ok: false, error: 'Áudio vazio.' });
    const raw = Buffer.from(audioBase64, 'base64');
    console.log(`[talk/audio] received ext=${ext} rawBytes=${raw.length}`);
    const pcma = await convertAudioToPcma8k(raw, ext);
    console.log(`[talk/audio] converted pcmaBytes=${pcma.length}, streaming to camera...`);
    await playPcmaOnCamera(pcma, cameraId);
    console.log(`[talk/audio] done`);
    res.json({ ok: true, bytesSent: pcma.length });
  } catch (err) {
    console.error('[talk/audio] error:', err);
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/talk/tts', async (req, res) => {
  try {
    const text = String(req.body?.text || '').trim();
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    if (!text) return res.status(400).json({ ok: false, error: 'Informe o texto para falar.' });
    const pcma = await synthesizePortugueseTts(text);
    await playPcmaOnCamera(pcma, cameraId);
    res.json({ ok: true, bytesSent: pcma.length });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

// Alarm Mode, Fun Sounds, Privacy, Patrol, Sound Detector, Timelapse & Daily Diary
app.post('/api/alarm/arm', (req, res) => {
  const armed = Boolean(req.body?.armed);
  const autoSiren = req.body?.autoSiren !== undefined ? Boolean(req.body.autoSiren) : undefined;
  const alarmSound = req.body?.alarmSound;
  const patch: Record<string, unknown> = { alarmArmed: armed };
  if (autoSiren !== undefined) patch.alarmAutoSiren = autoSiren;
  if (alarmSound === 'siren' || alarmSound === 'dog' || alarmSound === 'voice') {
    patch.alarmSound = alarmSound;
  }
  const next = saveSettings(patch);
  if (armed && !next.recordingEnabled && !next.privacyMode) {
    saveSettings({ recordingEnabled: true });
    storageRecorder.start();
  }
  res.json({ ok: true, armed: next.alarmArmed, autoSiren: next.alarmAutoSiren, sound: next.alarmSound });
});

app.post('/api/alarm/siren', async (req, res) => {
  try {
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    const durationSeconds = Number(req.body?.durationSeconds || 5);
    const sound = req.body?.sound as 'siren' | 'dog' | 'whistle' | 'chime' | 'voice' | undefined;
    await triggerCameraSiren(cameraId, durationSeconds, sound);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/alarm/siren/stop', (_req, res) => {
  stopActiveAudio();
  res.json({ ok: true });
});

app.post('/api/privacy/toggle', async (req, res) => {
  try {
    const enabled = Boolean(req.body?.enabled);
    const cameraId = req.body?.cameraId ? String(req.body.cameraId) : undefined;
    await setPrivacyMode(enabled, cameraId);
    res.json({ ok: true, privacyMode: enabled });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/patrol/toggle', (req, res) => {
  const enabled = Boolean(req.body?.enabled);
  saveSettings({ patrolEnabled: enabled });
  if (enabled) patrolManager.start();
  else patrolManager.stop();
  res.json({ ok: true, patrolEnabled: enabled });
});

app.post('/api/sound-detect/toggle', (req, res) => {
  const enabled = Boolean(req.body?.enabled);
  saveSettings({ soundDetectionEnabled: enabled });
  if (enabled) soundDetector.start();
  else soundDetector.stop();
  res.json({ ok: true, soundDetectionEnabled: enabled });
});

app.post('/api/timelapse/generate', async (_req, res) => {
  try {
    const result = await generateDailyTimelapse();
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.get('/api/ai/daily-diary', (_req, res) => {
  res.json({ ok: true, diary: buildDailyDiary() });
});

// Samsung Tizen Smart TV Control (tv julu)
app.get('/api/tv/status', async (_req, res) => {
  const tv = await getTvStatus();
  res.json({ ok: true, tv });
});

app.post('/api/tv/pair', async (_req, res) => {
  try {
    const result = await pairTv();
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/tv/wake', async (_req, res) => {
  try {
    await wakeTv();
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/tv/key', async (req, res) => {
  try {
    const key = String(req.body?.key || '');
    await sendTvKey(key);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/tv/app', async (req, res) => {
  try {
    const appId = String(req.body?.appId || '');
    const url = req.body?.url ? String(req.body.url) : undefined;
    if (!appId) return res.status(400).json({ ok: false, error: 'appId obrigatório.' });
    await launchTvApp(appId, url);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.post('/api/tv/open-camera', async (_req, res) => {
  try {
    const url = await openCameraOnTv(PORT);
    res.json({ ok: true, url });
  } catch (err) {
    res.status(500).json({ ok: false, error: err instanceof Error ? err.message : String(err) });
  }
});

app.put('/api/tv/config', (req, res) => {
  const s = loadSettings();
  const prev = s.tv ?? { name: 'tv julu', ip: '192.168.0.4', mac: 'CC:20:AC:FA:C0:40', token: '' };
  const next = {
    name: req.body?.name ? String(req.body.name).trim() : prev.name,
    ip: req.body?.ip ? String(req.body.ip).trim() : prev.ip,
    mac: req.body?.mac ? String(req.body.mac).trim() : prev.mac,
    token: req.body?.resetToken ? '' : prev.token,
  };
  saveSettings({ tv: next });
  res.json({ ok: true, tv: { name: next.name, ip: next.ip, mac: next.mac, paired: Boolean(next.token) } });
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
    'tapoCloudPass',
    'speakerVolume',
    'alarmArmed',
    'alarmAutoSiren',
    'alarmSound',
    'privacyMode',
    'patrolEnabled',
    'soundDetectionEnabled',
    'accessToken',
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

// Ultra-light pure-HTML TV Monitor Wall (for Samsung Tizen Browser — zero WASM, instant load!)
app.get('/tv', (_req, res) => {
  const cams = getPublicCameras();
  const cols = cams.length <= 1 ? 1 : cams.length <= 4 ? 2 : 3;
  const tiles = cams
    .map(
      (c) => `
    <div class="tile">
      <img src="/api/cameras/${encodeURIComponent(c.id)}/mjpeg${cams.length > 1 ? '?quality=mosaic' : ''}" alt="${c.name}" />
      <div class="hud"><span class="dot"></span> <b>${c.name}</b> <span class="ip">${c.ip}</span></div>
    </div>`,
    )
    .join('');

  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.send(`<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>C200 Vision — Monitor TV</title>
<style>
  *{box-sizing:border-box;margin:0;padding:0}
  body{background:#060a14;color:#f8fafc;font-family:-apple-system,system-ui,sans-serif;overflow:hidden}
  .grid{display:grid;grid-template-columns:repeat(${cols},1fr);gap:8px;width:100vw;height:100vh;padding:8px}
  .tile{position:relative;background:#0e1529;border-radius:16px;overflow:hidden;border:1px solid rgba(34,211,238,.25);display:flex;align-items:center;justify-content:center}
  .tile img{width:100%;height:100%;object-fit:contain;background:#000}
  .hud{position:absolute;top:14px;left:14px;background:rgba(0,0,0,.68);padding:8px 14px;border-radius:999px;font-size:18px;display:flex;align-items:center;gap:8px;border:1px solid rgba(255,255,255,.15)}
  .dot{width:10px;height:10px;border-radius:50%;background:#fb7185;display:inline-block}
  .ip{opacity:.65;font-size:14px}
  .clock{position:fixed;top:16px;right:20px;background:rgba(0,0,0,.68);padding:8px 16px;border-radius:999px;font-size:20px;font-weight:700;color:#22d3ee;border:1px solid rgba(34,211,238,.4)}
</style>
</head>
<body>
  <div class="grid">${tiles}</div>
  <div class="clock" id="clk">--:--:--</div>
  <script>
    setInterval(()=>{const d=new Date();document.getElementById('clk').textContent=d.toLocaleTimeString('pt-BR');},1000);
  </script>
</body>
</html>`);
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

const shutdown = () => {
  storageRecorder.stop();
  patrolManager.stop();
  soundDetector.stop();
  stopActiveAudio();
  process.exit(0);
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);

app.listen(PORT, '0.0.0.0', () => {
  const lanIp = getLanIp();
  console.log(`C200 Hub rodando em:`);
  console.log(`  Local: http://localhost:${PORT}`);
  console.log(`  Rede:  http://${lanIp}:${PORT}`);
  const s = loadSettings();
  if (s.recordingEnabled && !s.privacyMode) {
    storageRecorder.start();
  }
  if (s.patrolEnabled && !s.privacyMode) {
    patrolManager.start();
  }
  if (s.soundDetectionEnabled && !s.privacyMode) {
    soundDetector.start();
  }
});
