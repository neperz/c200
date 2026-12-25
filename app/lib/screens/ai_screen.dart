import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/hub_models.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';

class AiScreen extends StatefulWidget {
  final HubApi api;
  final VoidCallback onOpenSettings;

  const AiScreen({super.key, required this.api, required this.onOpenSettings});

  @override
  State<AiScreen> createState() => _AiScreenState();
}

class _AiScreenState extends State<AiScreen> {
  final TextEditingController _promptCtrl = TextEditingController();
  bool _running = false;

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _summarizeLatest() async {
    final items = widget.api.timeline;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nenhum vídeo ou foto na Linha do Tempo ainda.')),
      );
      return;
    }
    setState(() => _running = true);
    try {
      final target = items.firstWhere((e) => e.isVideo, orElse: () => items.first);
      final res = await widget.api.summarizeItem(target.id, prompt: _promptCtrl.text.trim());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('✨ Resumo gerado: ${res.title}')),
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
    final summarized = widget.api.timeline.where((e) => e.aiSummary != null).toList();
    final isGemini = widget.api.status.aiProvider == 'gemini';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        // Hero AI Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1F1B4D), Color(0xFF0E2944)],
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
                        const Text(
                          'Resumo Inteligente com IA',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          isGemini
                              ? 'Gemini ativo (${widget.api.status.aiModel})'
                              : 'Modo Demo • Adicione sua chave Gemini nas Configurações',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _promptCtrl,
                decoration: const InputDecoration(
                  hintText: 'Pergunta opcional (ex: "Alguém entrou pela porta?")',
                  prefixIcon: Icon(Icons.psychology_alt_rounded, color: AppTheme.cyan),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _running ? null : _summarizeLatest,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.violet,
                        foregroundColor: Colors.white,
                      ),
                      icon: _running
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.bolt_rounded),
                      label: const Text('Resumir Último Registro'),
                    ),
                  ),
                  if (!isGemini) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: widget.onOpenSettings,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppTheme.violet),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      ),
                      child: const Text('Chave IA'),
                    ),
                  ],
                ],
              ),
            ],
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
                  const Text(
                    'Nenhum resumo gerado ainda',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Toque em "Resumir Último Registro" ou abra qualquer vídeo na Linha do Tempo.',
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
                      subject: '[Tapo C200 IA] ${s.title}',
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
