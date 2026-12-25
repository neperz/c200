import fs from 'node:fs';
import path from 'node:path';
import nodemailer from 'nodemailer';
import { loadSettings } from './config.js';
import { storageRecorder } from './recorder.js';
import { liveStreamHub } from './stream.js';

export async function sendEmailShare(opts: {
  to?: string;
  subject?: string;
  message?: string;
  itemId?: string;
  attachLiveSnapshot?: boolean;
}): Promise<{ ok: boolean; messageId?: string }> {
  const settings = loadSettings();
  const to = (opts.to || settings.emailDefaultTo || '').trim();
  if (!to) {
    throw new Error('Informe o e-mail de destino (ou salve um padrão nas Configurações).');
  }
  if (!settings.smtpHost || !settings.smtpUser || !settings.smtpPass) {
    throw new Error('Configure o servidor SMTP (e-mail e senha de app) nas Configurações.');
  }

  const transporter = nodemailer.createTransport({
    host: settings.smtpHost,
    port: settings.smtpPort,
    secure: settings.smtpSecure,
    auth: {
      user: settings.smtpUser,
      pass: settings.smtpPass,
    },
  });

  const attachments: Array<{ filename: string; content?: Buffer; path?: string }> = [];

  if (opts.itemId) {
    const resolved = storageRecorder.resolveItemFilePath(opts.itemId);
    if (resolved && fs.existsSync(resolved.filePath)) {
      attachments.push({
        filename: path.basename(resolved.filePath),
        path: resolved.filePath,
      });
    }
  } else if (opts.attachLiveSnapshot) {
    const snap = await liveStreamHub.getSnapshotBuffer();
    attachments.push({
      filename: `c200_${Date.now()}.jpg`,
      content: snap,
    });
  }

  const info = await transporter.sendMail({
    from: `"${settings.cameraName} Hub" <${settings.smtpUser}>`,
    to,
    subject: opts.subject || `[${settings.cameraName}] Alerta / Registro da Câmera`,
    text: opts.message || `Registro enviado pela central ${settings.cameraName}.`,
    attachments,
  });

  return { ok: true, messageId: info.messageId };
}

export function buildWhatsAppLink(phone: string, text: string): string {
  const digits = phone.replace(/\D/g, '');
  const encoded = encodeURIComponent(text);
  return digits ? `https://wa.me/${digits}?text=${encoded}` : `https://wa.me/?text=${encoded}`;
}
