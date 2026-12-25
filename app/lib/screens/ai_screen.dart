import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../l10n/app_i18n.dart';
import '../models/hub_models.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';

class AiScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;
  final VoidCallback onOpenSettings;

  const AiScreen({
    super.key,
    required this.api,
    required this.prefs,
    required this.onOpenSettings,
  });

  @override
  State<AiScreen> createState() => _AiScreenState();
}

class _AiScreenState extends State<AiScreen> {
  final TextEditingController _promptCtrl = TextEditingController();
  bool _running = false;

  static const _quickPrompts = [
    ('👀 O que está acontecendo?', 'Descreva de forma divertida e objetiva o que está acontecendo agora.'),
    ('🚪 Alguém chegou?', 'Verifique se alguma pessoa entrou, saiu ou passou pelo local.'),
    ('🐾 Como está o pet?', 'Verifique se há algum pet visível e o que ele está fazendo.'),
    ('📦 Chegou entrega?', 'Verifique se há encomendas, caixas ou entregas visíveis.'),
  ];

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _summarize({required bool liveNow, String? customPrompt}) async {
    setState(() => _running = true);
    try {
      String? targetId;
      if (liveNow) {
        final snap = await widget.api.captureSnapshot();
        targetId = snap?.id;
      } else {
        final items = widget.api.timeline;
        if (items.isNotEmpty) {
          targetId = items.firstWhere((e) => e.isVideo, orElse: () => items.first).id;
        }
      }
      if (targetId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Nenhum registro encontrado ainda.')),
          );
        }
        return;
      }
      final prompt = customPrompt ?? _promptCtrl.text.trim();
      final res = await widget.api.summarizeItem(targetId, prompt: prompt);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('✨ ${res.title}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('IA: $e')));
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.prefs.t;
    final isDark = AppTheme.isDark(context);
    final diary = widget.api.dailyDiary;
    final summarized = widget.api.timeline.where((e) => e.aiSummary != null).toList();
    final isGemini = widget.api.status.aiProvider == 'gemini';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        if (diary != null)
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_stories_rounded, color: AppTheme.cyan, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t('diary_title'),
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'WhatsApp',
                        icon: const Icon(Icons.chat_rounded, color: AppTheme.mint, size: 19),
                        onPressed: () {
                          widget.api.shareViaWhatsApp(
                            text:
                                '📖 ${t('diary_title')} (${diary.cameraName}): ${diary.totalEvents} ${t('diary_events')} (${diary.videos} vídeos, ${diary.snapshots} fotos). ${t('diary_peak')}: ${diary.peakHourLabel}.',
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('📊 ${diary.totalEvents} ${t('diary_events')}'),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('🎬 ${diary.videos} • 📸 ${diary.snapshots}'),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('⏰ ${t('diary_peak')}: ${diary.peakHourLabel}'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

        // Hero AI Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xFF1F1B4D), Color(0xFF0E2944)]
                  : const [Color(0xFFEDE9FE), Color(0xFFE0F2FE)],
            ),
            border: Border.all(color: AppTheme.violet.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.violet.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.auto_awesome_rounded, color: AppTheme.violet),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('ai_assistant_title'),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          isGemini
                              ? 'Gemini pronto para analisar seus vídeos'
                              : 'Modo Demo • Adicione sua chave Gemini em Ajustes',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // One-tap question chips
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  (t('ai_q1'), _quickPrompts[0].$2),
                  (t('ai_q2'), _quickPrompts[1].$2),
                  (t('ai_q3'), _quickPrompts[2].$2),
                  (t('ai_q4'), _quickPrompts[3].$2),
                ]
                    .map(
                      (q) => ActionChip(
                        label: Text(q.$1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        backgroundColor: AppTheme.cardSurface(context).withValues(alpha: 0.7),
                        side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.35)),
                        onPressed: _running ? null : () => _summarize(liveNow: true, customPrompt: q.$2),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _promptCtrl,
                decoration: InputDecoration(
                  hintText: t('ai_prompt_hint'),
                  prefixIcon: const Icon(Icons.psychology_alt_rounded, color: AppTheme.cyan),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _running ? null : () => _summarize(liveNow: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.cyan,
                        foregroundColor: const Color(0xFF04101B),
                      ),
                      icon: _running
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                            )
                          : const Icon(Icons.camera_enhance_rounded),
                      label: Text(t('ai_see_now')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _running ? null : () => _summarize(liveNow: false),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.violet,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.movie_filter_rounded),
                      label: Text(t('ai_last_video')),
                    ),
                  ),
                ],
              ),
              if (!isGemini) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.key_rounded, size: 16),
                    label: const Text('Configurar chave Gemini grátis (opcional)'),
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Zero-Key Card: Use Gemini / ChatGPT / Claude already installed on phone!
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.phone_iphone_rounded, color: AppTheme.mint, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('ai_phone_title'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('ai_phone_sub'),
                  style: TextStyle(fontSize: 12.5, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await widget.api.shareToExternalAiApp(
                        customPrompt: _promptCtrl.text.trim(),
                      );
                      if (mounted) {
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text('📋 Prompt copiado! Escolha Gemini, ChatGPT ou Claude na lista.'),
                          ),
                        );
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.mint,
                      foregroundColor: const Color(0xFF04101B),
                    ),
                    icon: const Icon(Icons.ios_share_rounded),
                    label: Text(t('ai_phone_btn')),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.cyan),
                      label: const Text('Abrir Gemini'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await widget.api.shareToExternalAiApp(
                          customPrompt: _promptCtrl.text.trim(),
                          openWebUrl: 'https://gemini.google.com/app',
                        );
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(content: Text('📋 Prompt copiado! Cole no Gemini.')),
                          );
                        }
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.chat_bubble_rounded, size: 16, color: AppTheme.mint),
                      label: const Text('Abrir ChatGPT'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await widget.api.shareToExternalAiApp(
                          customPrompt: _promptCtrl.text.trim(),
                          openWebUrl: 'https://chatgpt.com',
                        );
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(content: Text('📋 Prompt copiado! Cole no ChatGPT.')),
                          );
                        }
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.psychology_rounded, size: 16, color: AppTheme.amber),
                      label: const Text('Abrir Claude'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await widget.api.shareToExternalAiApp(
                          customPrompt: _promptCtrl.text.trim(),
                          openWebUrl: 'https://claude.ai/new',
                        );
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(content: Text('📋 Prompt copiado! Cole no Claude.')),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 18),
        Row(
          children: [
            const Text(
              'Histórico de Resumos',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            Text(
              '${summarized.length} gerados',
              style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (summarized.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.auto_stories_rounded, size: 40, color: AppTheme.textMuted),
                  const SizedBox(height: 10),
                  const Text('Toque em qualquer pergunta acima!', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  const Text(
                    'A IA analisa o vídeo ou a imagem ao vivo e resume tudo em segundos.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
          )
        else
          for (final item in summarized) _AiSummaryCard(item: item, api: widget.api),
      ],
    );
  }
}

class _AiSummaryCard extends StatelessWidget {
  final TimelineItem item;
  final HubApi api;

  const _AiSummaryCard({required this.item, required this.api});

  @override
  Widget build(BuildContext context) {
    final s = item.aiSummary!;
    final dateStr = DateFormat('dd/MM • HH:mm').format(item.timestamp);
    final color = switch (s.alertLevel) {
      'alert' => AppTheme.coral,
      'activity' => AppTheme.amber,
      _ => AppTheme.mint,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.title,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
                Text(dateStr, style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
              ],
            ),
            const SizedBox(height: 8),
            Text(s.summary, style: const TextStyle(fontSize: 13.5, height: 1.4)),
            if (s.events.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final ev in s.events)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Text('${ev.icon} '),
                      Text(
                        '${ev.time} ',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.cyan,
                        ),
                      ),
                      Expanded(
                        child: Text(ev.description, style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: s.tags
                        .map(
                          (t) => Text(
                            '#$t',
                            style: const TextStyle(fontSize: 11.5, color: AppTheme.violet),
                          ),
                        )
                        .toList(),
                  ),
                ),
                IconButton(
                  tooltip: 'Enviar no WhatsApp',
                  icon: const Icon(Icons.chat_rounded, size: 20, color: AppTheme.mint),
                  onPressed: () {
                    api.shareViaWhatsApp(
                      text: '✨ ${s.title}\n${s.summary}\n📅 $dateStr',
                    );
                  },
                ),
                IconButton(
                  tooltip: 'Enviar por E-mail',
                  icon: const Icon(Icons.mail_rounded, size: 20, color: AppTheme.cyan),
                  onPressed: () {
                    api.shareViaEmail(
                      subject: '[C200 Vision IA] ${s.title}',
                      message: '${s.title}\n\n${s.summary}\n\nData: $dateStr',
                      itemId: item.id,
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
