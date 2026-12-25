import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_i18n.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;

  const SettingsScreen({super.key, required this.api, required this.prefs});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _hubUrlCtrl;
  late final TextEditingController _remoteUrlCtrl;
  late final TextEditingController _hubTokenCtrl;
  late final TextEditingController _camNameCtrl;
  late final TextEditingController _camIpCtrl;
  late final TextEditingController _tapoCloudPassCtrl;
  late final TextEditingController _geminiKeyCtrl;
  late final TextEditingController _whatsappCtrl;
  late final TextEditingController _emailToCtrl;
  late final TextEditingController _smtpHostCtrl;
  late final TextEditingController _smtpUserCtrl;
  late final TextEditingController _smtpPassCtrl;
  late final TextEditingController _storagePathCtrl;

  String _streamPath = 'stream2';
  String _storageMode = 'network';
  String _recordingMode = 'motion';
  String _motionSensitivity = 'medium';
  int _segmentSeconds = 30;
  int _retentionDays = 7;
  int _maxStorageGb = 10;
  bool _saving = false;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    final s = widget.api.settings;
    _hubUrlCtrl = TextEditingController(text: widget.api.hubUrl);
    _remoteUrlCtrl = TextEditingController(
      text: widget.api.remoteHubUrl.isNotEmpty
          ? widget.api.remoteHubUrl
          : (widget.api.detectedTunnelUrl ?? ''),
    );
    _hubTokenCtrl = TextEditingController(text: widget.api.hubToken);
    _camNameCtrl = TextEditingController(text: s.cameraName);
    _camIpCtrl = TextEditingController(text: s.cameraIp);
    _tapoCloudPassCtrl = TextEditingController();
    _geminiKeyCtrl = TextEditingController();
    _whatsappCtrl = TextEditingController(text: s.whatsappDefaultNumber);
    _emailToCtrl = TextEditingController(text: s.emailDefaultTo);
    _smtpHostCtrl = TextEditingController(text: s.smtpHost);
    _smtpUserCtrl = TextEditingController(text: s.smtpUser);
    _smtpPassCtrl = TextEditingController();
    _storagePathCtrl = TextEditingController(text: s.storagePath);
    _streamPath = s.streamPath;
    _storageMode = s.storageMode;
    _recordingMode = s.recordingMode;
    _motionSensitivity = s.motionSensitivity;
    _segmentSeconds = s.segmentSeconds;
    _retentionDays = s.retentionDays;
    _maxStorageGb = s.maxStorageGb;
  }

  @override
  void dispose() {
    _hubUrlCtrl.dispose();
    _remoteUrlCtrl.dispose();
    _hubTokenCtrl.dispose();
    _camNameCtrl.dispose();
    _camIpCtrl.dispose();
    _tapoCloudPassCtrl.dispose();
    _geminiKeyCtrl.dispose();
    _whatsappCtrl.dispose();
    _emailToCtrl.dispose();
    _smtpHostCtrl.dispose();
    _smtpUserCtrl.dispose();
    _smtpPassCtrl.dispose();
    _storagePathCtrl.dispose();
    super.dispose();
  }

  Future<void> _connectHub() async {
    setState(() => _saving = true);
    await widget.api.setForceDemo(false);
    await widget.api.setRemoteConfig(
      remoteUrl: _remoteUrlCtrl.text,
      token: _hubTokenCtrl.text,
    );
    await widget.api.setHubUrl(_hubUrlCtrl.text);
    final ok = widget.api.status.online;
    if (mounted) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? '✅ Conectado ao Hub em ${widget.api.hubUrl}!'
              : '⚠️ Hub não respondeu. Verifique URL e Token de acesso externo.'),
        ),
      );
    }
  }

  Future<void> _testCamera() async {
    setState(() => _testResult = 'Testando RTSP e ONVIF...');
    try {
      final res = await widget.api.testCamera();
      final ok = res['ok'] == true;
      setState(() {
        _testResult = ok
            ? '✅ Câmera C200 respondendo perfeitamente (RTSP + ONVIF PTZ)!'
            : '⚠️ Falha parcial: ${res['error'] ?? res.toString()}';
      });
    } catch (e) {
      setState(() => _testResult = '❌ Erro: $e');
    }
  }

  Future<void> _saveHubSettings() async {
    if (widget.api.isDemoMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conecte ao Hub local primeiro (Passo 1) para salvar.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final patch = <String, dynamic>{
        'cameraName': _camNameCtrl.text.trim(),
        'cameraIp': _camIpCtrl.text.trim(),
        'streamPath': _streamPath,
        'recordingMode': _recordingMode,
        'motionSensitivity': _motionSensitivity,
        'segmentSeconds': _segmentSeconds,
        'retentionDays': _retentionDays,
        'maxStorageGb': _maxStorageGb,
        'storageMode': _storageMode,
        'storagePath': _storageMode == 'local' ? '' : _storagePathCtrl.text.trim(),
        'whatsappDefaultNumber': _whatsappCtrl.text.trim(),
        'emailDefaultTo': _emailToCtrl.text.trim(),
        'smtpHost': _smtpHostCtrl.text.trim(),
        'smtpUser': _smtpUserCtrl.text.trim(),
      };
      if (_tapoCloudPassCtrl.text.trim().isNotEmpty) {
        patch['tapoCloudPass'] = _tapoCloudPassCtrl.text.trim();
      }
      if (_geminiKeyCtrl.text.trim().isNotEmpty) {
        patch['geminiApiKey'] = _geminiKeyCtrl.text.trim();
      }
      if (_smtpPassCtrl.text.trim().isNotEmpty) {
        patch['smtpPass'] = _smtpPassCtrl.text.trim();
      }
      final ok = await widget.api.saveSettings(patch);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '💾 Configurações salvas no Hub!' : 'Erro ao salvar.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.api.settings;
    final online = widget.api.status.online;

    final stepsDone = [
      online,
      s.hasCameraCreds,
      widget.api.status.recording,
      s.hasGeminiKey,
      s.whatsappDefaultNumber.isNotEmpty || s.emailDefaultTo.isNotEmpty,
    ].where((b) => b).length;

    final t = widget.prefs.t;
    final isDark = AppTheme.isDark(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
      children: [
        // Appearance & Language Selector Card
        Card(
          margin: const EdgeInsets.only(bottom: 14),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.palette_rounded, color: isDark ? AppTheme.cyan : AppTheme.lightCyan),
                    const SizedBox(width: 8),
                    Text(
                      t('settings_appearance'),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  t('settings_lang'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('🇧🇷 Português'),
                      selected: widget.prefs.lang == 'pt',
                      onSelected: (_) => widget.prefs.setLang('pt'),
                    ),
                    ChoiceChip(
                      label: const Text('🇺🇸 English'),
                      selected: widget.prefs.lang == 'en',
                      onSelected: (_) => widget.prefs.setLang('en'),
                    ),
                    ChoiceChip(
                      label: const Text('🇪🇸 Español'),
                      selected: widget.prefs.lang == 'es',
                      onSelected: (_) => widget.prefs.setLang('es'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  t('settings_theme'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(t('theme_dark')),
                      selected: widget.prefs.themeMode == ThemeMode.dark,
                      onSelected: (_) => widget.prefs.setThemeMode(ThemeMode.dark),
                    ),
                    ChoiceChip(
                      label: Text(t('theme_light')),
                      selected: widget.prefs.themeMode == ThemeMode.light,
                      onSelected: (_) => widget.prefs.setThemeMode(ThemeMode.light),
                    ),
                    ChoiceChip(
                      label: Text(t('theme_auto')),
                      selected: widget.prefs.themeMode == ThemeMode.system,
                      onSelected: (_) => widget.prefs.setThemeMode(ThemeMode.system),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Guided Setup Progress Header
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              colors: isDark
                  ? const [Color(0xFF102A43), Color(0xFF1E1B4B)]
                  : const [Color(0xFFE0F2FE), Color(0xFFEDE9FE)],
            ),
            border: Border.all(
              color: (isDark ? AppTheme.cyan : AppTheme.lightCyan).withValues(alpha: 0.35),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.rocket_launch_rounded, color: isDark ? AppTheme.cyan : AppTheme.lightCyan),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t('settings_guide_title'),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    '$stepsDone / 5',
                    style: TextStyle(
                      color: isDark ? AppTheme.cyan : AppTheme.lightCyan,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: stepsDone / 5,
                  minHeight: 8,
                  backgroundColor: isDark ? Colors.white12 : Colors.black12,
                  color: isDark ? AppTheme.cyan : AppTheme.lightCyan,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                t('settings_guide_sub'),
                style: TextStyle(fontSize: 12.5, color: AppTheme.mutedText(context)),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // STEP 1: Hub Local & GitHub Pages
        _GuidedCard(
          stepNumber: 1,
          title: t('settings_step1'),
          subtitle: 'URL local / Cloudflare Tunnel HTTPS',
          doneLabel: t('settings_configured'),
          done: online,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _hubUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Endereço do Hub (Wi-Fi ou HTTPS)',
                  hintText: 'http://192.168.0.37:8787 ou https://...trycloudflare.com',
                  prefixIcon: Icon(Icons.dns_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _remoteUrlCtrl,
                decoration: InputDecoration(
                  labelText: 'URL Cloudflare Tunnel (acesso fora de casa)',
                  hintText: 'https://xxxx.trycloudflare.com',
                  prefixIcon: const Icon(Icons.public_rounded),
                  suffixIcon: widget.api.detectedTunnelUrl != null
                      ? IconButton(
                          tooltip: 'Usar túnel detectado',
                          icon: const Icon(Icons.auto_fix_high_rounded, color: AppTheme.cyan),
                          onPressed: () {
                            setState(() {
                              _remoteUrlCtrl.text = widget.api.detectedTunnelUrl!;
                            });
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _hubTokenCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Token de Acesso Externo (obrigatório fora do Wi-Fi)',
                  hintText: 'Cole seu token do Hub',
                  prefixIcon: Icon(Icons.lock_rounded),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _connectHub,
                      icon: const Icon(Icons.link_rounded),
                      label: Text(t('settings_connect')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: () => widget.api.setForceDemo(!widget.api.forceDemo),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    ),
                    child: Text(widget.api.forceDemo ? t('settings_exit_demo') : t('settings_demo_mode')),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                widget.api.detectedTunnelUrl != null
                    ? '🌐 Túnel Cloudflare ativo: ${widget.api.detectedTunnelUrl} (salvo automaticamente como fallback para 4G/5G!).'
                    : '💡 Na rua (4G/5G) ou no GitHub Pages, o app usa a URL Cloudflare HTTPS protegida pelo seu Token.',
                style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted, height: 1.35),
              ),
            ],
          ),
        ),

        // STEP 2: Camera Tapo C200
        _GuidedCard(
          stepNumber: 2,
          title: t('settings_step2'),
          subtitle: 'RTSP, ONVIF PTZ & Speaker (c200.key)',
          doneLabel: t('settings_configured'),
          done: s.hasCameraCreds,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _camNameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nome amigável',
                  prefixIcon: Icon(Icons.videocam_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _camIpCtrl,
                decoration: const InputDecoration(
                  labelText: 'IP da câmera na rede',
                  hintText: '192.168.15.113',
                  prefixIcon: Icon(Icons.router_rounded),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _streamPath,
                decoration: const InputDecoration(labelText: 'Qualidade do Stream'),
                items: const [
                  DropdownMenuItem(value: 'stream2', child: Text('HD Leve (720p • Mais rápido)')),
                  DropdownMenuItem(value: 'stream1', child: Text('Full HD (1080p • Mais nítido)')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _streamPath = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tapoCloudPassCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: s.hasTapoCloudPass
                      ? 'Alterar senha da conta Tapo (alto-falante ativo ✓)'
                      : 'Senha da conta TP-Link / Tapo (para falar na câmera)',
                  hintText: 'Mesma senha que você usa no app Tapo',
                  prefixIcon: const Icon(Icons.volume_up_rounded),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _testCamera,
                icon: const Icon(Icons.wifi_tethering_rounded),
                label: const Text('Testar RTSP + Controle PTZ'),
              ),
              if (_testResult != null) ...[
                const SizedBox(height: 8),
                Text(_testResult!, style: const TextStyle(fontSize: 12.5)),
              ],
            ],
          ),
        ),

        // STEP 3: Storage & Cloud / Network Folder
        _GuidedCard(
          stepNumber: 3,
          title: t('settings_step3'),
          subtitle: 'Local, Google Drive, OneDrive, SMB / Volumes',
          doneLabel: t('settings_configured'),
          done: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('💻 Local'),
                    selected: _storageMode == 'local',
                    onSelected: (_) => setState(() {
                      _storageMode = 'local';
                      _storagePathCtrl.text = '';
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('☁️ Google Drive'),
                    selected: _storageMode == 'gdrive',
                    onSelected: (_) => setState(() => _storageMode = 'gdrive'),
                  ),
                  ChoiceChip(
                    label: const Text('☁️ OneDrive'),
                    selected: _storageMode == 'onedrive',
                    onSelected: (_) => setState(() => _storageMode = 'onedrive'),
                  ),
                  ChoiceChip(
                    label: const Text('🌐 Pasta de Rede'),
                    selected: _storageMode == 'network',
                    onSelected: (_) => setState(() => _storageMode = 'network'),
                  ),
                ],
              ),
              if (widget.api.storageDestinations.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Pastas detectadas automaticamente no Mac:',
                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: widget.api.storageDestinations
                      .map(
                        (d) => ActionChip(
                          avatar: Icon(
                            d.mode == 'local'
                                ? Icons.folder_rounded
                                : d.mode == 'network'
                                    ? Icons.storage_rounded
                                    : Icons.cloud_done_rounded,
                            size: 16,
                            color: AppTheme.cyan,
                          ),
                          label: Text(d.label, style: const TextStyle(fontSize: 12)),
                          onPressed: () => setState(() {
                            _storageMode = d.mode;
                            _storagePathCtrl.text = d.mode == 'local' ? '' : d.path;
                          }),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (_storageMode != 'local') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _storagePathCtrl,
                  decoration: InputDecoration(
                    labelText: _storageMode == 'gdrive'
                        ? 'Pasta do Google Drive no Mac'
                        : _storageMode == 'onedrive'
                            ? 'Pasta do OneDrive no Mac'
                            : 'Caminho da Pasta de Rede / Volume',
                    hintText: _storageMode == 'gdrive'
                        ? '~/Library/CloudStorage/GoogleDrive-seuemail/My Drive'
                        : _storageMode == 'onedrive'
                            ? '~/Library/CloudStorage/OneDrive-Personal'
                            : '/Volumes/MinhaPastaDeRede',
                    prefixIcon: const Icon(Icons.folder_open_rounded),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _storageMode == 'gdrive'
                      ? '💡 Instale o Google Drive para Desktop no Mac: o Hub salva em C200-Vision/ e a nuvem sincroniza sozinha.'
                      : _storageMode == 'onedrive'
                          ? '💡 Instale o OneDrive no Mac: o Hub grava na pasta sincronizada e sobe automaticamente.'
                          : '💡 No Finder do Mac aperte Cmd+K, conecte smb://ip-do-servidor/pasta e selecione o volume montado em /Volumes/...',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted, height: 1.35),
                ),
              ],
              if (widget.api.activeStorageBaseDir.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Pasta ativa: ${widget.api.activeStorageBaseDir}',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _recordingMode,
                decoration: const InputDecoration(labelText: 'Modo de gravação'),
                items: const [
                  DropdownMenuItem(value: 'motion', child: Text('🎯 Somente Movimento (economiza espaço)')),
                  DropdownMenuItem(value: 'continuous', child: Text('🔴 Contínuo 24/7')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _recordingMode = v);
                },
              ),
              if (_recordingMode == 'motion') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _motionSensitivity,
                  decoration: const InputDecoration(labelText: 'Sensibilidade do movimento'),
                  items: const [
                    DropdownMenuItem(value: 'low', child: Text('Baixa (só movimentos grandes)')),
                    DropdownMenuItem(value: 'medium', child: Text('Média (recomendado)')),
                    DropdownMenuItem(value: 'high', child: Text('Alta (detecta pequenos movimentos)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _motionSensitivity = v);
                  },
                ),
              ],
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: _segmentSeconds,
                decoration: const InputDecoration(labelText: 'Duração de cada clipe'),
                items: const [
                  DropdownMenuItem(value: 15, child: Text('15 segundos (ultra ágil)')),
                  DropdownMenuItem(value: 30, child: Text('30 segundos (recomendado)')),
                  DropdownMenuItem(value: 60, child: Text('60 segundos')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _segmentSeconds = v);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _retentionDays,
                      decoration: const InputDecoration(labelText: 'Guardar por'),
                      items: const [
                        DropdownMenuItem(value: 3, child: Text('3 dias')),
                        DropdownMenuItem(value: 7, child: Text('7 dias')),
                        DropdownMenuItem(value: 15, child: Text('15 dias')),
                        DropdownMenuItem(value: 30, child: Text('30 dias')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _retentionDays = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _maxStorageGb,
                      decoration: const InputDecoration(labelText: 'Limite de disco'),
                      items: const [
                        DropdownMenuItem(value: 5, child: Text('5 GB')),
                        DropdownMenuItem(value: 10, child: Text('10 GB')),
                        DropdownMenuItem(value: 25, child: Text('25 GB')),
                        DropdownMenuItem(value: 50, child: Text('50 GB')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _maxStorageGb = v);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // STEP 4: AI Gemini
        _GuidedCard(
          stepNumber: 4,
          title: t('settings_step4'),
          subtitle: 'Gemini API Key (Google AI Studio)',
          doneLabel: t('settings_configured'),
          done: s.hasGeminiKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _geminiKeyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: s.hasGeminiKey ? 'Substituir Gemini API Key' : 'Gemini API Key',
                  hintText: 'AIza...',
                  prefixIcon: const Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse('https://aistudio.google.com/apikey'),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Obter chave gratuita no Google AI Studio'),
              ),
            ],
          ),
        ),

        // STEP 5: WhatsApp & Email
        _GuidedCard(
          stepNumber: 5,
          title: t('settings_step5'),
          subtitle: 'WhatsApp & Email / SMTP',
          doneLabel: t('settings_configured'),
          done: s.whatsappDefaultNumber.isNotEmpty || s.emailDefaultTo.isNotEmpty,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _whatsappCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'WhatsApp padrão (com DDI + DDD)',
                  hintText: '5511999999999',
                  prefixIcon: Icon(Icons.chat_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _emailToCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'E-mail de destino padrão',
                  hintText: 'voce@gmail.com',
                  prefixIcon: Icon(Icons.mail_rounded),
                ),
              ),
              const SizedBox(height: 10),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  'Envio automático com anexo (SMTP opcional)',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Sem SMTP o app abre seu app de e-mail nativo automaticamente.',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                ),
                children: [
                  const SizedBox(height: 8),
                  TextField(
                    controller: _smtpHostCtrl,
                    decoration: const InputDecoration(labelText: 'Servidor SMTP (ex: smtp.gmail.com)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _smtpUserCtrl,
                    decoration: const InputDecoration(labelText: 'Usuário SMTP (seu e-mail)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _smtpPassCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: s.hasSmtpPass ? 'Nova Senha de App SMTP' : 'Senha de App SMTP',
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _saving ? null : _saveHubSettings,
          icon: const Icon(Icons.save_rounded),
          label: Text(t('settings_save_all')),
        ),
        const SizedBox(height: 18),

        // Support / Donation Card (Pix + PayPal)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.favorite_rounded, color: AppTheme.coral, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      t('support_title'),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('support_sub'),
                  style: TextStyle(fontSize: 12.5, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.highSurface(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const SelectableText(
                    '08614fb4-af0c-4026-b220-3829a9655013',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF32BCAD),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          await Clipboard.setData(
                            const ClipboardData(text: '08614fb4-af0c-4026-b220-3829a9655013'),
                          );
                          if (mounted) {
                            messenger.showSnackBar(SnackBar(content: Text('💚 ${t('support_pix_copied')}')));
                          }
                        },
                        icon: const Icon(Icons.copy_rounded, size: 17),
                        label: Text(t('support_copy_pix')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00457C),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => launchUrl(
                          Uri.parse('https://www.paypal.com/donate/?business=neperz@gmail.com&currency_code=USD'),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.volunteer_activism_rounded, size: 17),
                        label: Text(t('support_paypal')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _GuidedCard extends StatelessWidget {
  final int stepNumber;
  final String title;
  final String subtitle;
  final String doneLabel;
  final bool done;
  final Widget child;

  const _GuidedCard({
    required this.stepNumber,
    required this.title,
    required this.subtitle,
    required this.doneLabel,
    required this.done,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: !done,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          leading: CircleAvatar(
            radius: 15,
            backgroundColor: done ? AppTheme.mint : AppTheme.highSurface(context),
            child: done
              ? const Icon(Icons.check_rounded, size: 17, color: Colors.black)
              : Text(
                  '$stepNumber',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? AppTheme.cyan : AppTheme.lightCyan,
                  ),
                ),
          ),
          title: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          subtitle: Text(
            done ? doneLabel : subtitle,
            style: TextStyle(
              fontSize: 12,
              color: done
                  ? (isDark ? AppTheme.mint : const Color(0xFF047857))
                  : AppTheme.mutedText(context),
            ),
          ),
          children: [
            const SizedBox(height: 6),
            child,
          ],
        ),
      ),
    );
  }
}
