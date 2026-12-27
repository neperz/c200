import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:video_player/video_player.dart';
import '../l10n/app_i18n.dart';
import '../models/hub_models.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';

class TimelineScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;

  const TimelineScreen({super.key, required this.api, required this.prefs});

  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  String _filter = 'all'; // all | video | snapshot | ai
  bool _isScrubbing = false;
  double _scrubFraction = 0.0;
  String _scrubLabel = '';
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};
  String? _lastSelectedId;
  bool _busyBatch = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  List<TimelineItem> get _filteredItems {
    return widget.api.timeline.where((item) {
      if (_filter == 'video') return item.isVideo;
      if (_filter == 'snapshot') return !item.isVideo;
      if (_filter == 'ai') return item.aiSummary != null;
      return true;
    }).toList();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final max = _scrollCtrl.position.maxScrollExtent;
    // Infinite scroll: auto-load next page when approaching bottom
    if (max > 0 && _scrollCtrl.offset >= max - 700 && widget.api.hasMoreTimeline) {
      widget.api.fetchMoreTimeline();
    }
    if (_isScrubbing || max <= 0) return;
    final frac = (_scrollCtrl.offset / max).clamp(0.0, 1.0);
    if ((frac - _scrubFraction).abs() > 0.01) {
      setState(() => _scrubFraction = frac);
    }
  }

  void _handleScrub(double localY, double trackHeight, List<TimelineItem> items) {
    if (items.isEmpty || trackHeight <= 0) return;
    final frac = (localY / trackHeight).clamp(0.0, 1.0);
    final idx = (frac * (items.length - 1)).round().clamp(0, items.length - 1);
    final ts = items[idx].timestamp;
    final label = '${_friendlyDay(ts)} • ${DateFormat('HH:mm').format(ts)}';

    setState(() {
      _isScrubbing = true;
      _scrubFraction = frac;
      _scrubLabel = label;
    });

    if (_scrollCtrl.hasClients && _scrollCtrl.position.maxScrollExtent > 0) {
      _scrollCtrl.jumpTo(frac * _scrollCtrl.position.maxScrollExtent);
    }
  }

  String _friendlyDateKey(String ymd) {
    final dt = DateTime.tryParse('${ymd}T12:00:00');
    if (dt == null) return ymd;
    return _friendlyDay(dt);
  }

  String _friendlyDay(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return widget.prefs.t('today');
    if (diff == 1) return widget.prefs.t('yesterday');
    return DateFormat('dd MMM', widget.prefs.intlLocale).format(dt);
  }

  Map<String, List<TimelineItem>> _groupByDay(List<TimelineItem> items) {
    final map = <String, List<TimelineItem>>{};
    for (final item in items) {
      final key = _friendlyDay(item.timestamp);
      map.putIfAbsent(key, () => []).add(item);
    }
    return map;
  }

  void _toggleSelect(String id, List<TimelineItem> visible) {
    HapticFeedback.selectionClick();
    final shiftHeld = HardwareKeyboard.instance.isShiftPressed;
    setState(() {
      if (shiftHeld && _lastSelectedId != null) {
        final a = visible.indexWhere((e) => e.id == _lastSelectedId);
        final b = visible.indexWhere((e) => e.id == id);
        if (a != -1 && b != -1) {
          final start = a < b ? a : b;
          final end = a < b ? b : a;
          _selectionMode = true;
          for (var i = start; i <= end; i++) {
            _selectedIds.add(visible[i].id);
          }
          _lastSelectedId = id;
          return;
        }
      }

      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) {
          _selectionMode = false;
          _lastSelectedId = null;
        }
      } else {
        _selectionMode = true;
        _selectedIds.add(id);
        _lastSelectedId = id;
      }
    });
  }

  void _selectRangeBetweenSelected(List<TimelineItem> visible) {
    final indices = <int>[];
    for (var i = 0; i < visible.length; i++) {
      if (_selectedIds.contains(visible[i].id)) indices.add(i);
    }
    if (indices.length < 2) return;
    HapticFeedback.mediumImpact();
    setState(() {
      for (var i = indices.first; i <= indices.last; i++) {
        _selectedIds.add(visible[i].id);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
      _lastSelectedId = null;
    });
  }

  List<TimelineItem> _selectedItems(List<TimelineItem> visible) =>
      visible.where((e) => _selectedIds.contains(e.id)).toList();

  Future<void> _confirmBatchDelete(List<TimelineItem> selected) async {
    if (selected.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('Excluir ${selected.length} ${selected.length == 1 ? 'item' : 'itens'}?'),
        content: const Text(
          'Os arquivos selecionados serão removidos permanentemente do armazenamento.',
          style: TextStyle(color: AppTheme.textMuted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.coral, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busyBatch = true);
    try {
      await widget.api.deleteItems(selected.map((e) => e.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('🗑️ ${selected.length} ${selected.length == 1 ? 'item excluído' : 'itens excluídos'}!')),
        );
      }
      _exitSelection();
    } finally {
      if (mounted) setState(() => _busyBatch = false);
    }
  }

  Future<void> _batchShareNative(List<TimelineItem> selected) async {
    if (selected.isEmpty) return;
    setState(() => _busyBatch = true);
    try {
      await widget.api.nativeShareItems(selected);
    } finally {
      if (mounted) setState(() => _busyBatch = false);
    }
  }

  Future<void> _batchShareWhatsApp(List<TimelineItem> selected) async {
    if (selected.isEmpty) return;
    final lines = selected.map((e) {
      final dt = DateFormat('dd/MM HH:mm').format(e.timestamp);
      final kind = e.isVideo ? '🎬 Vídeo' : '📸 Foto';
      final ai = e.aiSummary != null ? ' — ${e.aiSummary!.title}' : '';
      return '• $kind ($dt)$ai';
    }).join('\n');
    await widget.api.shareViaWhatsApp(
      text: '📹 ${widget.api.activeCamera.name} (${selected.length} registros):\n$lines',
    );
  }

  Future<void> _batchShareEmail(List<TimelineItem> selected) async {
    if (selected.isEmpty) return;
    final lines = selected.map((e) {
      final dt = DateFormat('dd/MM/yyyy HH:mm').format(e.timestamp);
      final kind = e.isVideo ? 'Vídeo' : 'Foto';
      final ai = e.aiSummary != null ? ' — ${e.aiSummary!.summary}' : '';
      return '- $kind ($dt)$ai';
    }).join('\n');
    await widget.api.shareViaEmail(
      subject: '[${widget.api.activeCamera.name}] ${selected.length} registros selecionados',
      message: 'Registros selecionados na Linha do Tempo:\n\n$lines',
      itemId: selected.length == 1 ? selected.first.id : null,
    );
  }

  void _openItemModal(TimelineItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _MediaDetailSheet(api: widget.api, initialItem: item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredItems;
    final grouped = _groupByDay(items);
    final isWide = MediaQuery.of(context).size.width > 720;
    final cols = isWide ? 5 : 3;

    final selected = _selectedItems(items);

    return Column(
      children: [
        // Top bar: Selection mode bar OR Filter pills + Select button
        if (_selectionMode)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: _exitSelection,
                  icon: const Icon(Icons.close_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${selected.length} selecionado${selected.length == 1 ? '' : 's'}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                ),
                if (selected.length >= 2)
                  TextButton(
                    onPressed: () => _selectRangeBetweenSelected(items),
                    child: const Text('Intervalo'),
                  ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      if (selected.length == items.length) {
                        _selectedIds.clear();
                      } else {
                        _selectedIds
                          ..clear()
                          ..addAll(items.map((e) => e.id));
                      }
                    });
                  },
                  child: Text(selected.length == items.length ? 'Desmarcar' : 'Todos'),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _FilterPill(
                          label: '${widget.prefs.t('filter_all')} (${widget.api.timelineTotal > 0 ? widget.api.timelineTotal : widget.api.timeline.length})',
                          selected: _filter == 'all',
                          onTap: () => setState(() => _filter = 'all'),
                        ),
                        const SizedBox(width: 8),
                        _FilterPill(
                          label: widget.prefs.t('filter_videos'),
                          selected: _filter == 'video',
                          onTap: () => setState(() => _filter = 'video'),
                        ),
                        const SizedBox(width: 8),
                        _FilterPill(
                          label: widget.prefs.t('filter_photos'),
                          selected: _filter == 'snapshot',
                          onTap: () => setState(() => _filter = 'snapshot'),
                        ),
                        const SizedBox(width: 8),
                        _FilterPill(
                          label: widget.prefs.t('filter_ai'),
                          selected: _filter == 'ai',
                          onTap: () => setState(() => _filter = 'ai'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (items.isNotEmpty) ...[
                  IconButton(
                    tooltip: widget.prefs.t('timelapse_btn'),
                    onPressed: _busyBatch
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _busyBatch = true);
                            try {
                              final info = await widget.api.generateTimelapse();
                              if (mounted) {
                                messenger.showSnackBar(
                                  SnackBar(content: Text('⏱️ Timelapse pronto ($info)!')),
                                );
                              }
                            } catch (e) {
                              if (mounted) {
                                messenger.showSnackBar(SnackBar(content: Text('$e')));
                              }
                            } finally {
                              if (mounted) setState(() => _busyBatch = false);
                            }
                          },
                    icon: const Icon(Icons.timelapse_rounded, color: AppTheme.violet),
                  ),
                  IconButton(
                    tooltip: 'Selecionar vários',
                    onPressed: () => setState(() => _selectionMode = true),
                    icon: const Icon(Icons.checklist_rounded, color: AppTheme.cyan),
                  ),
                ],
              ],
            ),
          ),

        // Day jump chips (Hoje / Ontem / 25 dez...) for instant jump across days
        if (!_selectionMode && widget.api.timelineDates.length > 1)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      '📅 ${widget.prefs.t('filter_all')}',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                    selected: widget.api.timelineDateFilter == null,
                    onSelected: (_) {
                      widget.api.fetchTimeline(dateFilter: null);
                      if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
                    },
                  ),
                ),
                for (final d in widget.api.timelineDates)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${_friendlyDateKey(d['date'].toString())} (${d['count']})',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                      selected: widget.api.timelineDateFilter == d['date'].toString(),
                      onSelected: (_) {
                        widget.api.fetchTimeline(dateFilter: d['date'].toString());
                        if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
                      },
                    ),
                  ),
              ],
            ),
          ),

        // Google Photos-style scrollable timeline + right-edge draggable Time Scrubber
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.photo_library_outlined, size: 52, color: AppTheme.textMuted),
                      const SizedBox(height: 12),
                      const Text(
                        'Nenhum registro encontrado neste filtro',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: widget.api.fetchTimeline,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Atualizar'),
                      ),
                    ],
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final trackH = (constraints.maxHeight - 40).clamp(120.0, 2000.0);
                    return Stack(
                      children: [
                        RefreshIndicator(
                          color: AppTheme.cyan,
                          onRefresh: widget.api.fetchTimeline,
                          child: CustomScrollView(
                            controller: _scrollCtrl,
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              for (final entry in grouped.entries) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 14, 40, 8),
                                    child: Row(
                                      children: [
                                        Text(
                                          entry.key,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.surfaceHigh,
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                          child: Text(
                                            '${entry.value.length}',
                                            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(12, 0, 28, 8),
                                  sliver: SliverGrid(
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: cols,
                                      crossAxisSpacing: 6,
                                      mainAxisSpacing: 6,
                                      childAspectRatio: 1.0,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (ctx, index) {
                                        final item = entry.value[index];
                                        final isSelected = _selectedIds.contains(item.id);
                                        return _TimelineTile(
                                          item: item,
                                          api: widget.api,
                                          selectionMode: _selectionMode,
                                          selected: isSelected,
                                          onTap: () {
                                            if (_selectionMode || HardwareKeyboard.instance.isShiftPressed) {
                                              _toggleSelect(item.id, items);
                                            } else {
                                              _lastSelectedId = item.id;
                                              _openItemModal(item);
                                            }
                                          },
                                          onLongPress: () => _toggleSelect(item.id, items),
                                        );
                                      },
                                      childCount: entry.value.length,
                                    ),
                                  ),
                                ),
                              ],
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 24),
                                  child: Center(
                                    child: widget.api.loadingMoreTimeline
                                        ? const SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5,
                                              color: AppTheme.cyan,
                                            ),
                                          )
                                        : widget.api.hasMoreTimeline
                                            ? OutlinedButton.icon(
                                                onPressed: widget.api.fetchMoreTimeline,
                                                icon: const Icon(Icons.expand_more_rounded),
                                                label: Text(
                                                  '${widget.api.timeline.length} / ${widget.api.timelineTotal}',
                                                ),
                                              )
                                            : const SizedBox(height: 24),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Google Photos-style right-edge Time Scrubber!
                        Positioned(
                          right: 4,
                          top: 16,
                          bottom: 16,
                          width: 32,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onVerticalDragStart: (d) {
                              HapticFeedback.selectionClick();
                              _handleScrub(d.localPosition.dy, trackH, items);
                            },
                            onVerticalDragUpdate: (d) =>
                                _handleScrub(d.localPosition.dy, trackH, items),
                            onVerticalDragEnd: (_) => setState(() => _isScrubbing = false),
                            onTapDown: (d) => _handleScrub(d.localPosition.dy, trackH, items),
                            onTapUp: (_) => setState(() => _isScrubbing = false),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                // Subtle track line
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Container(
                                    width: 3,
                                    margin: const EdgeInsets.only(right: 5),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  ),
                                ),
                                // Draggable handle
                                Positioned(
                                  right: 0,
                                  top: (_scrubFraction * (trackH - 42)).clamp(0.0, trackH - 42),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 120),
                                    width: _isScrubbing ? 24 : 18,
                                    height: 42,
                                    decoration: BoxDecoration(
                                      color: _isScrubbing ? AppTheme.cyan : AppTheme.surfaceHigh,
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(color: AppTheme.cyan, width: 1.5),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.cyan.withValues(alpha: 0.35),
                                          blurRadius: 10,
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      Icons.unfold_more_rounded,
                                      size: 14,
                                      color: _isScrubbing ? Colors.black : AppTheme.cyan,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Floating Date/Time Bubble while scrubbing
                        if (_isScrubbing && _scrubLabel.isNotEmpty)
                          Positioned(
                            right: 44,
                            top: (_scrubFraction * (trackH - 42) + 16).clamp(16.0, trackH - 12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: AppTheme.cyan,
                                borderRadius: BorderRadius.circular(99),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    blurRadius: 14,
                                  ),
                                ],
                              ),
                              child: Text(
                                _scrubLabel,
                                style: const TextStyle(
                                  color: Color(0xFF04101B),
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),

        // Bottom Multi-Select Action Bar
        if (_selectionMode && selected.isNotEmpty)
          SafeArea(
            top: false,
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 16),
                ],
              ),
              child: _busyBatch
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.cyan),
                        ),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _BatchActionBtn(
                          icon: Icons.chat_rounded,
                          label: 'WhatsApp',
                          color: AppTheme.mint,
                          onTap: () => _batchShareWhatsApp(selected),
                        ),
                        _BatchActionBtn(
                          icon: Icons.mail_rounded,
                          label: 'E-mail',
                          color: AppTheme.violet,
                          onTap: () => _batchShareEmail(selected),
                        ),
                        _BatchActionBtn(
                          icon: Icons.ios_share_rounded,
                          label: 'Enviar',
                          color: AppTheme.cyan,
                          onTap: () => _batchShareNative(selected),
                        ),
                        _BatchActionBtn(
                          icon: Icons.delete_rounded,
                          label: 'Excluir',
                          color: AppTheme.coral,
                          onTap: () => _confirmBatchDelete(selected),
                        ),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}

class _BatchActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _BatchActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppTheme.cyan.withValues(alpha: 0.22),
      backgroundColor: AppTheme.cardSurface(context),
      labelStyle: TextStyle(
        color: selected
            ? (AppTheme.isDark(context) ? AppTheme.cyan : AppTheme.lightCyan)
            : AppTheme.primaryText(context),
        fontWeight: FontWeight.w700,
        fontSize: 12.5,
      ),
      side: BorderSide(color: selected ? AppTheme.cyan : AppTheme.borderSubtle(context)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
    );
  }
}

class _TimelineTile extends StatelessWidget {
  final TimelineItem item;
  final HubApi api;
  final bool selectionMode;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _TimelineTile({
    required this.item,
    required this.api,
    required this.selectionMode,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm').format(item.timestamp);
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.cyan : Colors.transparent,
            width: selected ? 2.5 : 0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.isDemo || item.thumbUrl.isEmpty)
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: item.isVideo
                          ? const [Color(0xFF1A294B), Color(0xFF2B1C4E)]
                          : const [Color(0xFF123548), Color(0xFF1D2744)],
                    ),
                  ),
                  child: Icon(
                    item.isVideo ? Icons.play_circle_fill_rounded : Icons.photo_camera_rounded,
                    color: Colors.white24,
                    size: 36,
                  ),
                )
              else
                Image.network(
                  api.resolveUrl(item.thumbUrl),
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Container(
                    color: AppTheme.surfaceHigh,
                    child: const Icon(Icons.broken_image_outlined, color: AppTheme.textMuted),
                  ),
                ),

              if (selected)
                Container(color: AppTheme.cyan.withValues(alpha: 0.22)),

              // Selection circle indicator
              if (selectionMode)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? AppTheme.cyan : Colors.black54,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: selected
                        ? const Icon(Icons.check_rounded, size: 15, color: Colors.black)
                        : null,
                  ),
                ),

              // Bottom gradient + time
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        timeStr,
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      if (item.isVideo)
                        Text(
                          '${item.durationSeconds ?? 30}s',
                          style: const TextStyle(fontSize: 10, color: Colors.white70),
                        ),
                    ],
                  ),
                ),
              ),

              // AI badge
              if (item.aiSummary != null)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppTheme.violet.withValues(alpha: 0.9),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.auto_awesome_rounded, size: 11, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaDetailSheet extends StatefulWidget {
  final HubApi api;
  final TimelineItem initialItem;

  const _MediaDetailSheet({required this.api, required this.initialItem});

  @override
  State<_MediaDetailSheet> createState() => _MediaDetailSheetState();
}

class _MediaDetailSheetState extends State<_MediaDetailSheet> {
  late TimelineItem _item;
  VideoPlayerController? _videoCtrl;
  bool _videoReady = false;
  bool _summarizing = false;

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem;
    if (_item.isVideo && !_item.isDemo && _item.mediaUrl.isNotEmpty) {
      _videoCtrl = VideoPlayerController.networkUrl(Uri.parse(widget.api.resolveUrl(_item.mediaUrl)))
        ..initialize().then((_) {
          if (mounted) {
            setState(() => _videoReady = true);
            _videoCtrl?.play();
          }
        });
    }
  }

  @override
  void dispose() {
    _videoCtrl?.dispose();
    super.dispose();
  }

  Future<void> _runAiSummary() async {
    setState(() => _summarizing = true);
    try {
      final summary = await widget.api.summarizeItem(_item.id);
      if (mounted) {
        setState(() => _item = _item.copyWith(aiSummary: summary));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('IA: $e')));
      }
    } finally {
      if (mounted) setState(() => _summarizing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _item.aiSummary;
    final formattedDate = DateFormat('dd/MM/yyyy • HH:mm:ss').format(_item.timestamp);

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      expand: false,
      builder: (_, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(99)),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(_item.isVideo ? Icons.movie_rounded : Icons.photo_rounded, color: AppTheme.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _item.isVideo ? 'Gravação C200' : 'Instantâneo C200',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    Text(formattedDate, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.coral),
                onPressed: () async {
                  await widget.api.deleteItem(_item.id);
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Media viewer
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: _item.isDemo
                  ? Container(
                      color: AppTheme.surfaceHigh,
                      alignment: Alignment.center,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.smart_display_rounded, size: 48, color: AppTheme.cyan),
                          SizedBox(height: 8),
                          Text('Clipe de Demonstração', style: TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                    )
                  : _item.isVideo
                      ? (_videoReady && _videoCtrl != null
                          ? GestureDetector(
                              onTap: () {
                                setState(() {
                                  if (_videoCtrl!.value.isPlaying) {
                                    _videoCtrl!.pause();
                                  } else {
                                    _videoCtrl!.play();
                                  }
                                });
                              },
                              child: Stack(
                                alignment: Alignment.bottomCenter,
                                children: [
                                  VideoPlayer(_videoCtrl!),
                                  if (!_videoCtrl!.value.isPlaying)
                                    Center(
                                      child: Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: const BoxDecoration(
                                          color: Colors.black54,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.play_arrow_rounded,
                                          size: 40,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  VideoProgressIndicator(
                                    _videoCtrl!,
                                    allowScrubbing: true,
                                    colors: const VideoProgressColors(playedColor: AppTheme.cyan),
                                  ),
                                ],
                              ),
                            )
                          : const ColoredBox(
                              color: Colors.black,
                              child: Center(child: CircularProgressIndicator(color: AppTheme.cyan)),
                            ))
                      : InteractiveViewer(
                          child: Image.network(
                            widget.api.resolveUrl(_item.mediaUrl),
                            fit: BoxFit.contain,
                          ),
                        ),
            ),
          ),

          const SizedBox(height: 14),

          // Action buttons: AI Summary + WhatsApp + Email + Share
          Row(
            children: [
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _summarizing ? null : _runAiSummary,
                  style: FilledButton.styleFrom(backgroundColor: AppTheme.violet, foregroundColor: Colors.white),
                  icon: _summarizing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.auto_awesome_rounded),
                  label: Text(summary == null ? 'Resumir com IA' : 'Atualizar IA'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'WhatsApp',
                onPressed: () {
                  final text = summary != null
                      ? '🎥 ${summary.title}\n${summary.summary}\n($formattedDate)'
                      : '🎥 Registro da Tapo C200 em $formattedDate';
                  widget.api.shareViaWhatsApp(text: text);
                },
                icon: const Icon(Icons.chat_rounded, color: AppTheme.mint),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'E-mail',
                onPressed: () async {
                  final text = summary != null
                      ? '${summary.title}\n\n${summary.summary}\n\nData: $formattedDate'
                      : 'Registro da câmera Tapo C200 em $formattedDate';
                  await widget.api.shareViaEmail(
                    subject: '[Tapo C200] Registro $formattedDate',
                    message: text,
                    itemId: _item.id,
                  );
                },
                icon: const Icon(Icons.mail_rounded, color: AppTheme.cyan),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Compartilhar',
                onPressed: () async {
                  final bytes = !_item.isVideo && !_item.isDemo
                      ? await widget.api.fetchSnapshotBytes(relativeUrl: _item.mediaUrl)
                      : null;
                  final text = summary?.summary ?? 'Registro da Tapo C200 ($formattedDate)';
                  await widget.api.nativeShare(text: text, imageBytes: bytes, filename: _item.filename);
                },
                icon: const Icon(Icons.ios_share_rounded),
              ),
            ],
          ),

          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await widget.api.shareToExternalAiApp(
                  relativeImageUrl: _item.thumbUrl.isNotEmpty ? _item.thumbUrl : _item.mediaUrl,
                );
                if (mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('📋 Prompt copiado! Escolha Gemini, ChatGPT ou Claude na lista.'),
                    ),
                  );
                }
              },
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppTheme.mint.withValues(alpha: 0.6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              icon: const Icon(Icons.phone_iphone_rounded, color: AppTheme.mint, size: 18),
              label: const Text(
                'Enviar p/ Gemini, ChatGPT ou Claude do celular',
                style: TextStyle(color: AppTheme.mint, fontWeight: FontWeight.w700),
              ),
            ),
          ),

          if (summary != null) ...[
            const SizedBox(height: 16),
            Card(
              color: AppTheme.surfaceHigh,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.auto_awesome_rounded, color: AppTheme.violet, size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            summary.title,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                        _AlertBadge(level: summary.alertLevel),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(summary.summary, style: const TextStyle(height: 1.4, fontSize: 13.5)),
                    if (summary.events.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final ev in summary.events)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${ev.icon} ', style: const TextStyle(fontSize: 14)),
                              Text(
                                '${ev.time}  ',
                                style: const TextStyle(
                                  color: AppTheme.cyan,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                              Expanded(
                                child: Text(ev.description, style: const TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                        ),
                    ],
                    if (summary.tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: summary.tags
                            .map(
                              (t) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text('#$t', style: const TextStyle(fontSize: 11.5)),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AlertBadge extends StatelessWidget {
  final String level;

  const _AlertBadge({required this.level});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (level) {
      'alert' => ('Alerta', AppTheme.coral),
      'activity' => ('Atividade', AppTheme.amber),
      _ => ('Tranquilo', AppTheme.mint),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
    );
  }
}
