import crypto from 'node:crypto';
import { getCameraById, loadSettings, resolveCameraCredentials } from './config.js';

const PROFILE_TOKEN = 'profile_1';

function buildSecurityHeader(user: string, pass: string): string {
  const nonceRaw = crypto.randomBytes(16);
  const nonceB64 = nonceRaw.toString('base64');
  const created = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
  const sha1 = crypto.createHash('sha1');
  sha1.update(Buffer.concat([nonceRaw, Buffer.from(created, 'utf-8'), Buffer.from(pass, 'utf-8')]));
  const digest = sha1.digest('base64');

  return `<Security s:mustUnderstand="1" xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd">
    <UsernameToken>
      <Username>${escapeXml(user)}</Username>
      <Password Type="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest">${digest}</Password>
      <Nonce EncodingType="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary">${nonceB64}</Nonce>
      <Created xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd">${created}</Created>
    </UsernameToken>
  </Security>`;
}

function escapeXml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

async function soapRequest(bodyXml: string, cameraId?: string): Promise<string> {
  const settings = loadSettings();
  const cam = getCameraById(cameraId, settings);
  const { user, pass } = resolveCameraCredentials(settings, cam);
  if (!user || !pass) {
    throw new Error('Credenciais da câmera não encontradas (verifique c200.key ou Configurações).');
  }

  const envelope = `<?xml version="1.0" encoding="UTF-8"?>
<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope">
  <s:Header>${buildSecurityHeader(user, pass)}</s:Header>
  <s:Body>${bodyXml}</s:Body>
</s:Envelope>`;

  const url = `http://${cam.ip}:${cam.onvifPort}/onvif/service`;
  const resp = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/soap+xml; charset=utf-8' },
    body: envelope,
    signal: AbortSignal.timeout(6000),
  });

  const text = await resp.text();
  if (!resp.ok) {
    throw new Error(`ONVIF HTTP ${resp.status}: ${text.slice(0, 240)}`);
  }
  return text;
}

export async function ptzContinuousMove(
  pan: number,
  tilt: number,
  durationMs = 450,
  cameraId?: string,
): Promise<void> {
  const clampedPan = Math.max(-1, Math.min(1, pan));
  const clampedTilt = Math.max(-1, Math.min(1, tilt));

  const body = `<ContinuousMove xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
    <Velocity>
      <PanTilt x="${clampedPan.toFixed(2)}" y="${clampedTilt.toFixed(2)}" xmlns="http://www.onvif.org/ver10/schema"/>
    </Velocity>
  </ContinuousMove>`;

  await soapRequest(body, cameraId);

  if (durationMs > 0) {
    setTimeout(() => {
      ptzStop(cameraId).catch(() => {});
    }, durationMs);
  }
}

export async function ptzStop(cameraId?: string): Promise<void> {
  const body = `<Stop xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
    <PanTilt>true</PanTilt>
    <Zoom>true</Zoom>
  </Stop>`;
  await soapRequest(body, cameraId);
}

export async function ptzGotoHome(cameraId?: string): Promise<void> {
  const body = `<GotoHomePosition xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
  </GotoHomePosition>`;
  await soapRequest(body, cameraId);
}

export interface PtzPreset {
  token: string;
  name: string;
}

export async function ptzGetPresets(cameraId?: string): Promise<PtzPreset[]> {
  const body = `<GetPresets xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
  </GetPresets>`;
  const xml = await soapRequest(body, cameraId);
  const presets: PtzPreset[] = [];
  const regex = /<[^:>]*:?Preset[^>]*token="([^"]+)"[^>]*>([\s\S]*?)<\/[^:>]*:?Preset>/g;
  let match: RegExpExecArray | null;
  while ((match = regex.exec(xml)) !== null) {
    const token = match[1];
    const inner = match[2];
    const nameMatch = /<[^:>]*:?Name[^>]*>([^<]*)<\/[^:>]*:?Name>/.exec(inner);
    presets.push({ token, name: nameMatch?.[1]?.trim() || `Preset ${token}` });
  }
  return presets;
}

export async function ptzGotoPreset(token: string, cameraId?: string): Promise<void> {
  const body = `<GotoPreset xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
    <PresetToken>${escapeXml(token)}</PresetToken>
  </GotoPreset>`;
  await soapRequest(body, cameraId);
}

export async function ptzSetPreset(name: string, cameraId?: string): Promise<string> {
  const body = `<SetPreset xmlns="http://www.onvif.org/ver20/ptz/wsdl">
    <ProfileToken>${PROFILE_TOKEN}</ProfileToken>
    <PresetName>${escapeXml(name)}</PresetName>
  </SetPreset>`;
  const xml = await soapRequest(body, cameraId);
  const match = /<[^:>]*:?PresetToken[^>]*>([^<]+)<\/[^:>]*:?PresetToken>/.exec(xml);
  return match?.[1] ?? 'ok';
}

export async function testOnvifConnection(
  cameraId?: string,
): Promise<{ ok: boolean; profilesCount: number; error?: string }> {
  try {
    const xml = await soapRequest('<GetProfiles xmlns="http://www.onvif.org/ver10/media/wsdl"/>', cameraId);
    const matches = xml.match(/token="profile_\d+"/g) ?? [];
    return { ok: true, profilesCount: matches.length || 1 };
  } catch (err) {
    return { ok: false, profilesCount: 0, error: err instanceof Error ? err.message : String(err) };
  }
}
