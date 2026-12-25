import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { loadSettings } from './config.js';
import { type AiSummaryRecord, storageRecorder } from './recorder.js';

async function extractFramesAsBase64(filePath: string, type: 'video' | 'snapshot'): Promise<string[]> {
  if (type === 'snapshot') {
    const buf = fs.readFileSync(filePath);
    return [buf.toString('base64')];
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'c200-frames-'));
  try {
    await new Promise<void>((resolve, reject) => {
      const p = spawn(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-i',
          filePath,
          '-vf',
          'fps=1/5,scale=640:-1',
          '-frames:v',
          '6',
          '-q:v',
          '5',
          path.join(tmpDir, 'frame_%02d.jpg'),
        ],
        { stdio: 'ignore' },
      );
      p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg exit ${code}`))));
    });

    const frames = fs
      .readdirSync(tmpDir)
      .filter((f) => f.endsWith('.jpg'))
      .sort()
      .map((f) => fs.readFileSync(path.join(tmpDir, f)).toString('base64'));
    return frames;
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

export async function summarizeTimelineItem(itemId: string, customPrompt?: string): Promise<AiSummaryRecord> {
  const resolved = storageRecorder.resolveItemFilePath(itemId);
  if (!resolved) {
    throw new Error('Mídia não encontrada no armazenamento.');
  }

  const settings = loadSettings();
  const apiKey = settings.geminiApiKey.trim();

  if (!apiKey) {
    const demo: AiSummaryRecord = {
      id: itemId,
      title: 'Resumo Demonstração (Configure a chave Gemini)',
      summary:
        'Ambiente estável observado pela câmera Tapo C200. Nenhuma anomalia crítica detectada no trecho analisado. Adicione sua chave Gemini nas Configurações para análise visual real dos frames.',
      alertLevel: 'calm',
      tags: ['demo', 'tapo-c200', 'ambiente'],
      events: [
        { time: '00:00', icon: '🎥', description: 'Início da captura verificada pelo Hub local.' },
        { time: '00:15', icon: '✨', description: 'Iluminação e enquadramento estáveis (modo demonstração).' },
      ],
      generatedAt: new Date().toISOString(),
      provider: 'demo',
    };
    storageRecorder.saveSummary(demo);
    return demo;
  }

  const frames = await extractFramesAsBase64(resolved.filePath, resolved.type);
  if (frames.length === 0) {
    throw new Error('Não foi possível extrair frames desta mídia.');
  }

  const prompt =
    customPrompt?.trim() ||
    `Você é o assistente de vigilância inteligente de uma câmera residencial Tapo C200.
Analise os frames em ordem cronológica e responda SOMENTE em JSON válido (sem markdown) no formato:
{
  "title": "Título curto e divertido em português (máx 45 chars)",
  "summary": "Resumo claro e direto do que aconteceu em português (2-3 frases)",
  "alertLevel": "calm" | "activity" | "alert",
  "tags": ["tag1", "tag2", "tag3"],
  "events": [
    { "time": "00:00", "icon": "emoji", "description": "evento curto" }
  ]
}`;

  const parts: Array<Record<string, unknown>> = [{ text: prompt }];
  for (const b64 of frames) {
    parts.push({
      inline_data: {
        mime_type: 'image/jpeg',
        data: b64,
      },
    });
  }

  const model = settings.geminiModel || 'gemini-2.5-flash';
  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(apiKey)}`;

  const resp = await fetch(endpoint, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      contents: [{ parts }],
      generationConfig: {
        temperature: 0.3,
        responseMimeType: 'application/json',
      },
    }),
    signal: AbortSignal.timeout(30000),
  });

  if (!resp.ok) {
    const errText = await resp.text();
    throw new Error(`Gemini API HTTP ${resp.status}: ${errText.slice(0, 260)}`);
  }

  const data = (await resp.json()) as {
    candidates?: Array<{ content?: { parts?: Array<{ text?: string }> } }>;
  };
  const rawText = data.candidates?.[0]?.content?.parts?.[0]?.text ?? '{}';
  const cleaned = rawText.replace(/^```json\s*/i, '').replace(/```\s*$/i, '').trim();

  let parsed: Partial<AiSummaryRecord> = {};
  try {
    parsed = JSON.parse(cleaned) as Partial<AiSummaryRecord>;
  } catch {
    parsed = {
      title: 'Resumo da Câmera',
      summary: rawText.slice(0, 400),
      alertLevel: 'activity',
      tags: ['ia', 'c200'],
      events: [],
    };
  }

  const record: AiSummaryRecord = {
    id: itemId,
    title: parsed.title || 'Resumo da Câmera',
    summary: parsed.summary || 'Análise concluída.',
    alertLevel:
      parsed.alertLevel === 'alert' || parsed.alertLevel === 'activity' ? parsed.alertLevel : 'calm',
    tags: Array.isArray(parsed.tags) ? parsed.tags.slice(0, 6).map(String) : ['c200'],
    events: Array.isArray(parsed.events) ? parsed.events.slice(0, 6) : [],
    generatedAt: new Date().toISOString(),
    provider: 'gemini',
  };

  storageRecorder.saveSummary(record);
  return record;
}
