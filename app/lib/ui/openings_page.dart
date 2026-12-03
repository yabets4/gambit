import 'package:chess_core/chess_core.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'repertoire_page.dart';
import 'theme.dart';
import 'trainer_page.dart';

/// Opening trainer home: what is due, streak, and the repertoires.
class OpeningsPage extends StatefulWidget {
  const OpeningsPage({super.key});

  @override
  State<OpeningsPage> createState() => _OpeningsPageState();
}

class _OpeningsPageState extends State<OpeningsPage> {
  OpeningsOverview? _data;
  String? _error;

  HubClient get _hub => AppScope.of(context).hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_data == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await _hub.openings();
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  Future<void> _newRepertoire() async {
    final res = await showDialog<({String name, String color, String pgn})>(
      context: context,
      builder: (_) => const _NewRepertoireDialog(),
    );
    if (res == null) return;
    try {
      final id = await _hub.createRepertoire(res.name, res.color, pgn: res.pgn.trim().isEmpty ? null : res.pgn);
      await _load();
      if (mounted) _open(RepertoirePage(repId: id));
    } catch (e) {
      if (mounted) showError(context, e, doing: 'create the repertoire');
    }
  }

  Future<void> _buildCourse() async {
    final req = await showDialog<({String topic, String color})>(
      context: context,
      builder: (_) => const _BuildCourseDialog(),
    );
    if (req == null || !mounted) return;
    final int jobId;
    try {
      jobId = await _hub.buildCourse(req.topic, req.color);
    } catch (e) {
      if (mounted) showError(context, e, doing: 'start the coach');
      return;
    }
    if (!mounted) return;
    final job = await showDialog<HubJob>(
      context: context,
      barrierDismissible: false,
      builder: (_) => JobProgressDialog(hub: _hub, jobId: jobId, title: 'Coach is building: ${req.topic}'),
    );
    await _load();
    final m = RegExp(r'^rep:(\d+)').firstMatch(job?.message ?? '');
    if (!mounted) return;
    if (m != null) {
      _open(RepertoirePage(repId: int.parse(m.group(1)!)));
    } else if (job != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Course build failed: ${job.message ?? job.status}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (_error != null) {
      return ErrorCard(error: _error!, onRetry: _load);
    }
    if (d == null) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 760;
        final pad = wide ? 28.0 : 14.0;
        return ListView(padding: EdgeInsets.fromLTRB(pad, wide ? 24 : 12, pad, 24), children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              ShellTitle.large(context) ??
                  const Text('Openings', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
              Text('${d.repertoires.length} repertoires', style: const TextStyle(color: Palette.muted)),
            ],
          ),
          const SizedBox(height: 18),
          _TodayCard(
            data: d,
            wide: wide,
            onReview: d.due > 0 ? () => _open(const TrainerPage(mode: 'review')) : null,
            onLearn: d.newLines > 0 ? () => _open(const TrainerPage(mode: 'learn')) : null,
          ),
          const SizedBox(height: 22),
          if (wide)
            Row(children: [
              const Expanded(child: Text('Repertoires', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
              FilledButton.tonalIcon(
                onPressed: _buildCourse,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text('Build with coach'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _newRepertoire,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New'),
              ),
            ])
          else ...[
            const Text('Repertoires', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _buildCourse,
                  icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: const Text('Build with coach'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _newRepertoire,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New'),
              ),
            ]),
          ],
          const SizedBox(height: 12),
          if (wide)
            Wrap(spacing: 14, runSpacing: 14, children: [
              for (final r in d.repertoires)
                SizedBox(
                  width: ((c.maxWidth - 2 * pad - 14) / 2).clamp(300, 560).toDouble(),
                  child: _RepCard(rep: r, onTap: () => _open(RepertoirePage(repId: r.id))),
                ),
            ])
          else
            for (final r in d.repertoires)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _RepCard(rep: r, onTap: () => _open(RepertoirePage(repId: r.id))),
              ),
        ]);
      }),
    );
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.data, required this.wide, required this.onReview, required this.onLearn});
  final OpeningsOverview data;
  final bool wide;
  final VoidCallback? onReview, onLearn;

  @override
  Widget build(BuildContext context) {
    final t = data.training;
    final statList = [
      _Stat(icon: Icons.local_fire_department_rounded, color: Palette.gold, value: '${t.streak}', label: 'day streak', fill: !wide),
      _Stat(icon: Icons.check_rounded, color: Palette.accent, value: '${t.reviewedToday}', label: 'moves today', fill: !wide),
      _Stat(
        icon: Icons.psychology_rounded,
        color: const Color(0xFF6FA8DC),
        value: t.retention30d == null ? '–' : '${t.retention30d!.round()}%',
        label: 'recall (30d)',
        fill: !wide,
      ),
    ];
    // Phone: three equal tiles in one row; wide: fixed-width tiles that wrap.
    final stats = wide
        ? Wrap(spacing: 10, runSpacing: 10, children: statList)
        : Row(children: [
            for (var i = 0; i < statList.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: statList[i]),
            ],
          ]);
    final review = FilledButton.icon(
      onPressed: onReview,
      icon: const Icon(Icons.replay_rounded),
      label: Text(data.due > 0 ? 'Review ${data.due} due' : 'Nothing due'),
    );
    final learn = OutlinedButton.icon(
      onPressed: onLearn,
      icon: const Icon(Icons.school_rounded),
      label: Text('Learn new line${data.newLines > 0 ? ' · ${data.newLines} left' : ''}'),
    );
    final buttons = wide
        ? Wrap(spacing: 10, runSpacing: 10, children: [review, learn])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [review, const SizedBox(height: 8), learn]);
    return Panel(
      padding: EdgeInsets.all(wide ? 20 : 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Today', style: TextStyle(fontSize: 13, color: Palette.muted, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              buttons,
            ])),
            const SizedBox(width: 20),
            stats,
          ])
        else ...[
          const Text('Today', style: TextStyle(fontSize: 13, color: Palette.muted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          buttons,
          const SizedBox(height: 14),
          stats,
        ],
        const SizedBox(height: 18),
        Text('Last 12 weeks', style: const TextStyle(fontSize: 12, color: Palette.muted)),
        const SizedBox(height: 6),
        Heatmap(days: t.heatmap),
        if (t.forecast.any((f) => f > 0)) ...[
          const SizedBox(height: 14),
          _Forecast(forecast: t.forecast),
        ],
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.color, required this.value, required this.label, this.fill = false});
  final IconData icon;
  final Color color;
  final String value, label;
  final bool fill; // true: take the width the parent gives (phone row)

  @override
  Widget build(BuildContext context) => Container(
        width: fill ? null : 112,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Palette.panelHi, borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          Text(label, style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ]),
      );
}

/// GitHub-style grid of training days, oldest first, one column per week.
class Heatmap extends StatelessWidget {
  const Heatmap({super.key, required this.days});
  final List<({String day, int count})> days;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    final weeks = <List<({String day, int count})>>[];
    for (var i = 0; i < days.length; i += 7) {
      weeks.add(days.sublist(i, (i + 7).clamp(0, days.length)));
    }
    Color shade(int n) {
      if (n == 0) return Palette.panelHi;
      if (n < 10) return Palette.accentDim;
      if (n < 30) return const Color(0xFF68943E);
      return Palette.accent;
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      child: Row(children: [
        for (final w in weeks)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Column(children: [
              for (final d in w)
                Tooltip(
                  message: '${d.day}: ${d.count} moves',
                  child: Container(
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.only(bottom: 3),
                    decoration: BoxDecoration(color: shade(d.count), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}

class _Forecast extends StatelessWidget {
  const _Forecast({required this.forecast});
  final List<int> forecast;

  @override
  Widget build(BuildContext context) {
    final maxV = forecast.reduce((a, b) => a > b ? a : b).clamp(1, 1 << 30);
    const names = ['Today', 'Tmrw', '+2', '+3', '+4', '+5', '+6'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Due in the next 7 days', style: TextStyle(fontSize: 12, color: Palette.muted)),
      const SizedBox(height: 6),
      SizedBox(
        height: 64,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < forecast.length; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text('${forecast[i]}', style: const TextStyle(fontSize: 10, color: Palette.muted)),
                const SizedBox(height: 2),
                Container(
                  height: 30 * forecast[i] / maxV + 2,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(color: Palette.accentDim, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(height: 2),
                Text(names[i], style: const TextStyle(fontSize: 10, color: Palette.muted)),
              ]),
            ),
        ]),
      ),
    ]);
  }
}

class _RepCard extends StatelessWidget {
  const _RepCard({required this.rep, required this.onTap});
  final RepertoireSummary rep;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Palette.panel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Opacity(
          opacity: rep.enabled ? 1 : 0.55,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: rep.white ? const Color(0xFFEDEBE8) : const Color(0xFF111111),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Palette.line),
                  ),
                  child: Icon(Icons.bolt_rounded, color: rep.white ? const Color(0xFF262522) : Palette.gold),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(rep.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                if (rep.due > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Palette.accent, borderRadius: BorderRadius.circular(12)),
                    child: Text('${rep.due} due',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
              ]),
              const SizedBox(height: 10),
              Text(rep.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Palette.muted, fontSize: 13, height: 1.35)),
              const SizedBox(height: 14),
              ProgressBar(learned: rep.learnedFraction, mature: rep.matureFraction),
              const SizedBox(height: 8),
              Text(
                '${rep.learnedLines}/${rep.lines} lines learned · ${rep.matureLines} mastered · ${rep.chapters} chapters',
                style: const TextStyle(fontSize: 12, color: Palette.muted),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Two-tone bar: learned (dim) and mastered (bright).
class ProgressBar extends StatelessWidget {
  const ProgressBar({super.key, required this.learned, required this.mature, this.height = 8});
  final double learned, mature;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: SizedBox(
          height: height,
          child: Stack(children: [
            Container(color: Palette.panelHi),
            FractionallySizedBox(widthFactor: learned.clamp(0, 1), child: Container(color: Palette.accentDim)),
            FractionallySizedBox(widthFactor: mature.clamp(0, 1), child: Container(color: Palette.accent)),
          ]),
        ),
      );
}

class _NewRepertoireDialog extends StatefulWidget {
  const _NewRepertoireDialog();

  @override
  State<_NewRepertoireDialog> createState() => _NewRepertoireDialogState();
}

class _NewRepertoireDialogState extends State<_NewRepertoireDialog> {
  final _name = TextEditingController();
  final _pgn = TextEditingController();
  String _color = 'white';

  @override
  void dispose() {
    _name.dispose();
    _pgn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: Palette.panel,
        title: const Text('New repertoire'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: _name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Name, e.g. "Evans Gambit"')),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'white', label: Text('I play White')),
                ButtonSegment(value: 'black', label: Text('I play Black')),
              ],
              selected: {_color},
              onSelectionChanged: (s) => setState(() => _color = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pgn,
              onChanged: (_) => setState(() {}),
              minLines: 4,
              maxLines: 8,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
              decoration: const InputDecoration(
                hintText: 'Optional: paste a PGN (a Lichess study export works; variations become lines)',
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: _name.text.trim().isEmpty && _pgn.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, (name: _name.text.trim().isEmpty ? 'My repertoire' : _name.text.trim(), color: _color, pgn: _pgn.text)),
            child: const Text('Create'),
          ),
        ],
      );
}

class _BuildCourseDialog extends StatefulWidget {
  const _BuildCourseDialog();

  @override
  State<_BuildCourseDialog> createState() => _BuildCourseDialogState();
}

class _BuildCourseDialogState extends State<_BuildCourseDialog> {
  final _topic = TextEditingController();
  String _color = 'white';

  @override
  void dispose() {
    _topic.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: Palette.panel,
        title: const Text('What do you want to learn?'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: _topic,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'e.g. "Evans Gambit, with the main traps" or "something sharp against the Caro-Kann"',
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'white', label: Text('I play White')),
                ButtonSegment(value: 'black', label: Text('I play Black')),
              ],
              selected: {_color},
              onSelectionChanged: (s) => setState(() => _color = s.first),
            ),
            const SizedBox(height: 12),
            const Text(
              'The coach searches the web and the masters database for the line, picks your moves, '
              'and Stockfish checks every one before the course is saved. It takes a few minutes.',
              style: TextStyle(color: Palette.muted, fontSize: 12, height: 1.4),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: _topic.text.trim().length < 3
                ? null
                : () => Navigator.pop(context, (topic: _topic.text.trim(), color: _color)),
            child: const Text('Build course'),
          ),
        ],
      );
}

/// Shows a hub job's progress and closes with the finished job.
class JobProgressDialog extends StatefulWidget {
  const JobProgressDialog({super.key, required this.hub, required this.jobId, required this.title});
  final HubClient hub;
  final int jobId;
  final String title;

  @override
  State<JobProgressDialog> createState() => _JobProgressDialogState();
}

class _JobProgressDialogState extends State<JobProgressDialog> {
  HubJob? _job;
  final _started = DateTime.now();

  @override
  void initState() {
    super.initState();
    widget.hub.waitJob(widget.jobId, onUpdate: (j) {
      if (mounted) setState(() => _job = j);
    }).then((j) {
      if (mounted) Navigator.pop(context, j);
    }, onError: (Object e) {
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final j = _job;
    final mins = DateTime.now().difference(_started).inMinutes;
    return AlertDialog(
      backgroundColor: Palette.panel,
      title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          LinearProgressIndicator(value: j == null || j.progress <= 0 ? null : j.progress),
          const SizedBox(height: 12),
          Text(j?.message ?? 'waiting in the queue', style: const TextStyle(color: Palette.muted)),
          if (mins > 0) Text('$mins min', style: const TextStyle(color: Palette.muted, fontSize: 12)),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Run in background'),
        ),
      ],
    );
  }
}
