import dgram from 'node:dgram';
import os from 'node:os';
import WebSocket from 'ws';
import { loadSettings, saveSettings } from './config.js';

const APP_NAME_B64 = Buffer.from('C200 Vision').toString('base64');

export interface TvStatus {
  online: boolean;
  powerState: string;
  name: string;
  model: string;
  ip: string;
  mac: string;
  paired: boolean;
}

function getTvConfig() {
  const s = loadSettings();
  return s.tv ?? { name: 'tv julu', ip: '192.168.0.4', mac: 'CC:20:AC:FA:C0:40', token: '' };
}

export async function getTvStatus(): Promise<TvStatus> {
  const tv = getTvConfig();
  try {
    const resp = await fetch(`http://${tv.ip}:8001/api/v2/`, {
      signal: AbortSignal.timeout(2500),
    });
    if (resp.ok) {
      const data = (await resp.json()) as {
        device?: { name?: string; modelName?: string; PowerState?: string; wifiMac?: string };
      };
      const dev = data.device ?? {};
      return {
        online: true,
        powerState: dev.PowerState || 'on',
        name: dev.name || tv.name,
        model: dev.modelName || 'Samsung Tizen',
        ip: tv.ip,
        mac: dev.wifiMac || tv.mac,
        paired: Boolean(tv.token?.trim()),
      };
    }
  } catch {
    // TV is off/standby or unreachable
  }
  return {
    online: false,
    powerState: 'standby',
    name: tv.name,
    model: 'UN58U8000HGXZD',
    ip: tv.ip,
    mac: tv.mac,
    paired: Boolean(tv.token?.trim()),
  };
}

export async function wakeTv(): Promise<void> {
  const tv = getTvConfig();
  const hex = tv.mac.replace(/[^a-fA-F0-9]/g, '');
  if (hex.length !== 12) {
    throw new Error('Endereço MAC da TV inválido.');
  }
  const macBytes = Buffer.from(hex, 'hex');
  const magic = Buffer.concat([Buffer.alloc(6, 0xff), ...Array.from({ length: 16 }, () => macBytes)]);

  const subnetBroadcast = tv.ip.split('.').slice(0, 3).join('.') + '.255';
  const targets = [subnetBroadcast, '255.255.255.255'];

  await new Promise<void>((resolve, reject) => {
    const sock = dgram.createSocket('udp4');
    sock.on('error', (err) => {
      sock.close();
      reject(err);
    });
    sock.bind(() => {
      sock.setBroadcast(true);
      let pending = targets.length * 2;
      for (const target of targets) {
        for (const port of [9, 7]) {
          sock.send(magic, 0, magic.length, port, target, () => {
            pending--;
            if (pending <= 0) {
              sock.close();
              resolve();
            }
          });
        }
      }
    });
  });
}

async function openTvWs(timeoutMs = 20000): Promise<{ ws: WebSocket; token?: string }> {
  const tv = getTvConfig();
  const tokenParam = tv.token ? `&token=${encodeURIComponent(tv.token)}` : '';
  const url = `wss://${tv.ip}:8002/api/v2/channels/samsung.remote.control?name=${APP_NAME_B64}${tokenParam}`;

  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url, { rejectUnauthorized: false, handshakeTimeout: 6000 });
    let settled = false;

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        ws.terminate();
        reject(new Error('Tempo esgotado aguardando aceitar "Permitir C200 Vision" na tela da TV.'));
      }
    }, timeoutMs);

    ws.on('message', (raw) => {
      try {
        const msg = JSON.parse(raw.toString()) as {
          event?: string;
          data?: { token?: string };
        };
        if (msg.event === 'ms.channel.connect') {
          const newToken = msg.data?.token;
          if (newToken && newToken !== tv.token) {
            saveSettings({ tv: { ...tv, token: newToken } });
          }
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            resolve({ ws, token: newToken || tv.token });
          }
        } else if (msg.event === 'ms.channel.unauthorized') {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            ws.close();
            reject(new Error('TV recusou conexão. Clique em "Parear TV" e aceite na tela da TV.'));
          }
        }
      } catch {
        // ignore non-json
      }
    });

    ws.on('error', (err) => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error(`Erro conectando na TV (${tv.ip}): ${err.message}`));
      }
    });
  });
}

export async function pairTv(): Promise<{ paired: boolean; tokenSaved: boolean }> {
  const { ws, token } = await openTvWs(25000);
  ws.close();
  return { paired: true, tokenSaved: Boolean(token) };
}

export async function sendTvKey(key: string): Promise<void> {
  const cleanKey = key.trim().toUpperCase();
  if (!cleanKey.startsWith('KEY_')) {
    throw new Error('Tecla inválida.');
  }
  const { ws } = await openTvWs(15000);
  const payload = JSON.stringify({
    method: 'ms.remote.control',
    params: {
      Cmd: 'Click',
      DataOfCmd: cleanKey,
      Option: 'false',
      TypeOfRemote: 'SendRemoteKey',
    },
  });
  ws.send(payload);
  await new Promise((r) => setTimeout(r, 200));
  ws.close();
}

export async function launchTvApp(appId: string, metaUrl?: string): Promise<void> {
  const { ws } = await openTvWs(15000);
  const data: Record<string, string> = {
    action_type: metaUrl ? 'NATIVE_LAUNCH' : 'DEEP_LINK',
    appId,
  };
  if (metaUrl) {
    data.metaTag = metaUrl;
  }
  const payload = JSON.stringify({
    method: 'ms.channel.emit',
    params: {
      event: 'ed.apps.launch',
      to: 'host',
      data,
    },
  });
  ws.send(payload);
  await new Promise((r) => setTimeout(r, 1200));
  ws.close();
}

export function getWifiIpForTv(): string {
  const tv = getTvConfig();
  const tvPrefix = tv.ip.split('.').slice(0, 3).join('.') + '.';
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] ?? []) {
      if (net.family === 'IPv4' && !net.internal && net.address.startsWith(tvPrefix)) {
        return net.address;
      }
    }
  }
  return '192.168.0.37';
}

export async function openCameraOnTv(port = 8787): Promise<string> {
  const hostIp = getWifiIpForTv();
  const url = `http://${hostIp}:${port}/tv`;
  await launchTvApp('org.tizen.browser', url);
  return url;
}
