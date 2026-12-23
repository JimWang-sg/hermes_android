part of '../main.dart';

class Composer extends StatefulWidget {
  const Composer({super.key, required this.store, required this.api});
  final HermesStore store;
  final HermesApi api;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final ctl = TextEditingController();
  final rec = AudioRecorder();
  bool recording = false;
  bool transcribing = false;
  Duration elapsed = Duration.zero;
  Timer? ticker;

  /// The session whose draft is in [ctl]; a change means the user switched chats.
  String? _draftKey;

  @override
  void initState() {
    super.initState();
    ctl.addListener(_onText);
    widget.store.addListener(_onStore);
    _loadDraft();
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) {
      // Gateway switched in place: move the listener to the new store and
      // load the new gateway's draft for the same (empty) session slot.
      oldWidget.store.removeListener(_onStore);
      widget.store.addListener(_onStore);
      _draftKey = null;
      _loadDraft();
    }
  }

  void _onText() {
    setState(() {});
    if (_draftKey == widget.store.draftKey) widget.store.saveDraft(ctl.text);
  }

  /// Each session keeps its own draft: switching chats swaps the text instead of
  /// carrying the previous session's draft into the new one.
  void _loadDraft() {
    final k = widget.store.draftKey;
    _draftKey = k;
    final d = widget.store.currentDraft;
    if (ctl.text != d) {
      ctl.value = TextEditingValue(text: d, selection: TextSelection.collapsed(offset: d.length));
    }
  }

  void _onStore() {
    if (!mounted) return;
    if (widget.store.draftKey != _draftKey) _loadDraft();
    _takeDraft();
  }

  /// A suggestion chip filled the composer: place it, focus nothing, send nothing.
  void _takeDraft() {
    final d = widget.store.draftRequest;
    if (d == null || !mounted) return;
    widget.store.takeDraft();
    ctl.text = d;
    ctl.selection = TextSelection.collapsed(offset: d.length);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    ticker?.cancel();
    rec.dispose();
    ctl.dispose();
    super.dispose();
  }

  void _snack(String t) => DFeedback.show(context, t);

  String get slashQuery {
    final t = ctl.text;
    if (!t.startsWith('/') || t.contains(' ') || t.contains('\n')) return '';
    return t;
  }

  void _say(String t) => _snack(t);

  Future<void> startRec() async {
    if (!await rec.hasPermission()) {
      if (mounted) _say('需要麦克风权限');
      return;
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/hermes-${DateTime.now().millisecondsSinceEpoch}.m4a';
    await rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, sampleRate: 16000, numChannels: 1, bitRate: 48000),
        path: path);
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      recording = true;
      elapsed = Duration.zero;
    });
    ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => elapsed += const Duration(seconds: 1)));
  }

  Future<void> stopRec({bool cancel = false}) async {
    ticker?.cancel();
    final path = await rec.stop();
    setState(() => recording = false);
    if (path == null) return;
    if (cancel) {
      File(path).delete().ignore();
      return;
    }
    setState(() => transcribing = true);
    try {
      final bytes = await File(path).readAsBytes();
      final text = await widget.api.transcribe(bytes, 'audio/m4a');
      if (text.isNotEmpty) {
        final cur = ctl.text.trim();
        ctl.text = cur.isEmpty ? text : '$cur $text';
        ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
      } else if (mounted) {
        _say('未捕获到语音');
      }
    } catch (e) {
      if (mounted) _say('$e');
    } finally {
      File(path).delete().ignore();
      if (mounted) setState(() => transcribing = false);
    }
  }

  Future<void> send() async {
    final t = ctl.text;
    final accepted = await widget.store.send(t);
    if (mounted && accepted && ctl.text == t) ctl.clear();
  }

  Future<void> pickFiles() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles();
    } catch (e) {
      _say('无法打开文件选择器：$e');
      return;
    }
    for (final f in files) {
      final len = await f.length() ?? 0;
      if (len > 1024 * 1024 * 1024) {
        _say('${f.name} 超过 1 GB');
        continue;
      }
      final ext = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : '';
      final isImage = const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp'}.contains(ext);
      final path = f.path;
      // Only images are read into memory (for the thumbnail / compression);
      // every other file streams from disk to the gateway's staging route, so a
      // 1 GB pick neither blocks the UI nor blows up the heap.
      if (!isImage && path != null) {
        unawaited(widget.store.attachPath(f.name, path, size: len));
        continue;
      }
      final raw = await f.readAsBytes();
      // Camera photos are several MB; shrink them before the base64 upload.
      final small = await compressImageBytes(raw);
      if (small != null) _say('${f.name} 已压缩 ${_mbLabel(raw.length)} → ${_mbLabel(small.length)}');
      unawaited(widget.store.attach(f.name, small ?? raw));
    }
  }

  String _mbLabel(int bytes) => '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> steerOrQueue({required bool steer}) async {
    final t = ctl.text;
    final accepted = steer ? await widget.store.steer(t) : await widget.store.enqueue(t);
    if (mounted && accepted && ctl.text == t) ctl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final q = slashQuery.toLowerCase();
    final matches = q.isEmpty
        ? <CommandEntry>[]
        : (store.commands.where((c) => c.name.toLowerCase().startsWith(q)).toList()
          ..sort((a, b) => a.name.length.compareTo(b.name.length)));
    final shown = matches.take(40).toList();
    final effort = '${store.info['reasoning_effort'] ?? ''}';
    final canAct = ctl.text.trim().isNotEmpty || store.attachments.isNotEmpty;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      BackgroundStrip(
        items: store.background,
        onStop: store.stopBackground,
        onDismiss: store.dismissBackground,
      ),
      DReveal(
        show: store.currentQueue.isNotEmpty,
        child: DGlass(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          pad: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          radius: D.rLg,
          tint: G.cardTint,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              ic(tb.Clock.new, size: 15),
              const SizedBox(width: 7),
              Expanded(child: Text('已排队（${store.currentQueue.length}）', textDirection: dDirOf('已排队（${store.currentQueue.length}）'), style: txt(12.5, weight: FontWeight.w600))),
              if (!store.running)
                DIconBtn(
                  icon: tb.Refresh.new, size: 28, tooltip: '重发队列',
                  onPressed: store.submitting ? null : store.retryQueue,
                ),
            ]),
            for (final item in store.currentQueue)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(
                      child: Text(item.text.isEmpty ? '附件' : item.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: _dirOf(item.text),
                          style: txt(12.5, color: D.muted)),
                    ),
                    const SizedBox(width: 6),
                    DIconBtn(icon: tb.X.new, size: 26, onPressed: () => store.unqueue(item)),
                  ]),
                  for (final file in item.files)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: MediaCard(path: file.path, compact: true),
                    ),
                ]),
              ),
          ]),
        ),
      ),
      DReveal(
        show: shown.isNotEmpty,
        child: DGlass(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          radius: D.rLg,
          tint: G.panelTint,
          panel: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.42),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              shrinkWrap: true,
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final c = shown[i];
                final isSkill = c.group == 'Skills';
                final warn = c.name == '/yolo';
                return InkWell(
                  borderRadius: BorderRadius.circular(D.rMd),
                  onTap: () {
                    H.fire(Hx.select);
                    ctl.text = '${c.name} ';
                    ctl.selection = TextSelection.collapsed(offset: ctl.text.length);
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    constraints: const BoxConstraints(minHeight: 44),
                    decoration: BoxDecoration(
                      color: warn ? D.danger.withValues(alpha: 0.10) : Colors.transparent,
                      borderRadius: BorderRadius.circular(D.rMd),
                    ),
                    child: Row(children: [
                      Text(c.name,
                          textDirection: TextDirection.ltr,
                          style: txt(13.5, color: warn ? D.danger : D.fg, weight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isSkill ? '技能' : c.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: _dirOf(c.description),
                          style: txt(12, color: D.faint),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ic(isSkill ? tb.Sparkles.new : tb.Slash.new, size: 15, color: isSkill ? D.accent : D.muted),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),
      ),
      DGlass(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        pad: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        radius: 28,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
          DReveal(
            show: store.attachments.isNotEmpty,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: SizedBox(
                height: store.attachments.any((a) => a.isImage && a.bytes.isNotEmpty) ? 56 : 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: store.attachments.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) =>
                      AttachChip(a: store.attachments[i], onRemove: store.detach, onRetry: (a) => unawaited(store.retryUpload(a))),
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: D.tIn,
            reverseDuration: D.tOut,
            switchInCurve: D.ease,
            switchOutCurve: D.easeIn,
            transitionBuilder: (w, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                child: w,
              ),
            ),
            child: recording
            ? Padding(
              key: const ValueKey('rec'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: D.danger, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text('${elapsed.inMinutes}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
                    textDirection: TextDirection.ltr, style: txt(13, color: D.danger)),
                const SizedBox(width: 10),
                Expanded(child: Text('录音中;停止后用 Groq 转写', textDirection: TextDirection.ltr, style: txt(12, color: D.muted))),
              ]),
            )
          : Padding(
              key: const ValueKey('text'),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TextField(
              controller: ctl,
              minLines: 1,
              maxLines: 6,
              textDirection: _dirOf(ctl.text.isEmpty ? 'a' : ctl.text),
              style: txt(15, height: 1.45),
              cursorColor: D.accent,
              decoration: InputDecoration(
                hintText: transcribing
                    ? '转写中...'
                    : store.running
                        ? 'Hermes 正在工作:输入可指引或排队'
                        : '输入消息，或按住说话',
                hintStyle: txt(14, color: D.muted),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            ),
          ),
          DReveal(
            show: store.running && canAct && !recording,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  DBtn(
                    label: '指引',
                    icon: tb.Directions.new,
                    dense: true,
                    haptic: Hx.heavy,
                    onPressed: store.submitting ? null : () => steerOrQueue(steer: true),
                  ),
                  DBtn(
                    label: '排队',
                    icon: tb.Clock.new,
                    kind: DBtnKind.outline,
                    dense: true,
                    haptic: Hx.medium,
                    onPressed: store.submitting ? null : () => steerOrQueue(steer: false),
                  ),
                ]),
              ),
            ),
          ),

          Row(children: [
            if (recording) ...[
              DBtn(
                label: '取消',
                icon: tb.X.new,
                kind: DBtnKind.ghost,
                dense: true,
                onPressed: () => stopRec(cancel: true),
              ),
              const Spacer(),
            ] else ...[
              DIconBtn(icon: tb.Paperclip.new, size: 40, tooltip: '附加文件', onPressed: pickFiles),
              DIconBtn(
                icon: tb.Slash.new,
                size: 40,
                tooltip: '命令',
                onPressed: () {
                  ctl.text = '/';
                  ctl.selection = const TextSelection.collapsed(offset: 1);
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DModelChip(
                    model: store.currentModel,
                    effort: _effortLabel(effort),
                    onTap: () => showModelSheet(context, store),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (transcribing)
              Padding(
                padding: EdgeInsets.all(8),
                child: RepaintBoundary(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: D.muted))),
              )
            else
              // Tap toggles dictation; press-and-hold talks like a walkie-talkie
              // (release stops and transcribes). Long-press wins the gesture
              // arena after ~500ms, so a quick tap still reaches DIconBtn.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPressStart: (_) {
                  if (this.recording || transcribing) return;
                  H.fire(Hx.heavy);
                  unawaited(startRec());
                },
                onLongPressEnd: (_) {
                  if (this.recording) unawaited(stopRec());
                },
                child: DIconBtn(
                  icon: recording ? tb.PlayerStop.new : tb.Microphone.new,
                  active: recording,
                  size: 40,
                  tooltip: recording ? '停止录音' : '按住说话',
                  haptic: recording ? Hx.medium : Hx.heavy,
                  onPressed: recording ? () => stopRec() : startRec,
                ),
              ),
            if (!recording) ...[
              const SizedBox(width: 4),
              DIconBtn(
                icon: store.running ? tb.PlayerStop.new : tb.ArrowUp.new,
                primary: true,
                active: store.running,
                size: 40,
                tooltip: store.running ? '停止' : '发送',
                haptic: store.running ? Hx.heavy : Hx.medium,
                onPressed: store.running ? store.interrupt : (canAct ? send : null),
              ),
            ],
          ]),
        ]),
      ),
    ]);
  }
}

class _RenameSessionDialog extends StatefulWidget {
  const _RenameSessionDialog({required this.initial, required this.onRename});
  final String initial;
  final Future<bool> Function(String title) onRename;
  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
  late final TextEditingController ctl = TextEditingController(text: widget.initial);
  String? error;
  bool busy = false;

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy) return;
    final t = ctl.text.trim();
    if (t.isEmpty) {
      setState(() => error = '标题不能为空。');
      return;
    }
    if (t == widget.initial) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.onRename(t);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: DGlass(
          radius: 28,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('重命名会话', textDirection: dDirOf('重命名会话'), style: txt(17, weight: FontWeight.w700, height: 1.35)),
            const SizedBox(height: 14),
            DInput(
              child: Row(children: [
                ic(tb.Edit.new, size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: ctl,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _save(),
                    textDirection: TextDirection.ltr,
                    style: txt(14.5),
                    cursorColor: D.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '新的会话标题',
                      hintStyle: txt(14.5, color: D.faint),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ]),
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 20),
            DBtn(label: busy ? '保存中…' : '保存', icon: tb.Check.new, onPressed: busy ? null : _save),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: busy ? null : () => Navigator.of(context).pop(false)),
          ]),
        ),
      ),
    );
  }
}

class ModelSheet extends StatefulWidget {
  const ModelSheet({super.key, required this.store});
  final HermesStore store;
  @override
  State<ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<ModelSheet> {
  String q = '';
  bool busy = false;

  Widget _switchRow(IconCtor icon, String label, bool value, ValueChanged<bool> onChanged) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 8, 4),
        child: Row(children: [
          ic(icon, size: 17, color: value ? D.accent : D.muted),
          const SizedBox(width: 12),
          Expanded(child: Text(label, textDirection: dDirOf(label), style: txt(14))),
          Switch(
            value: value,
            onChanged: (v) {
              H.fire(Hx.select);
              onChanged(v);
            },
            activeThumbColor: Colors.white,
            activeTrackColor: D.accent,
            inactiveThumbColor: D.muted,
            inactiveTrackColor: D.surfaceTop,
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
        ]),
      );

  Widget _effortRow(String effort) {
    const options = ['low', 'medium', 'high', 'xhigh', 'max'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ic(tb.Brain.new, size: 17, color: D.accent),
          const SizedBox(width: 12),
          Text('思考中', textDirection: TextDirection.ltr, style: txt(14, weight: FontWeight.w500)),
          const Spacer(),
          Text(_effortLabel(effort), textDirection: TextDirection.ltr, style: txt(12, color: D.faint)),
        ]),
        const SizedBox(height: 10),
        DSegmented(
          options: options,
          // Segment cells are ~60 px on a phone: short labels so every level
          // fits on one line. The full name stays in the header row above.
          labels: [for (final e in options) _effortShort(e)],
          value: effort,
          onChanged: (e) => widget.store.setConfig('reasoning', e),
        ),
      ]),
    );
  }

  Future<void> _showAddCustomModelDialog(BuildContext context) async {
    final added = await showDDialog<bool>(
        context, (c) => _AddCustomModelDialog(store: widget.store));
    if (added == true && context.mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final kb = MediaQuery.of(context).viewInsets.bottom;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final s = widget.store;
        final terms = q.toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
        final list = s.models
            .where((m) => terms.every((t) => '${m.model} ${m.provider} ${m.providerName}'.toLowerCase().contains(t)))
            .toList();
        // The current provider's group comes first so the selected model is in view.
        if (q.isEmpty) {
          final mine = list.where((m) => m.provider == s.currentProvider).toList();
          list
            ..removeWhere((m) => m.provider == s.currentProvider)
            ..insertAll(0, mine);
        }
        final fast = s.info['fast'] == true;
        final yolo = s.info['yolo'] == true;
        final effort = '${s.info['reasoning_effort'] ?? ''}';
        String? lastProv;
        final rows = <Widget>[];
        for (final m in list.take(150)) {
          if (m.provider != lastProv) {
            lastProv = m.provider;
            rows.add(Padding(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
              child: Text(m.providerName.toUpperCase(),
                  textDirection: TextDirection.ltr,
                  style: txt(11, color: D.faint, weight: FontWeight.w700).copyWith(letterSpacing: 0.6)),
            ));
          }
          final cur = m.model == s.currentModel && m.provider == s.currentProvider;
          rows.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Material(
              color: cur ? D.surfaceHi.withValues(alpha: 0.9) : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(D.rLg),
                side: BorderSide(color: cur ? D.hairline : Colors.transparent),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(D.rMd),
                onTap: busy
                    ? null
                    : () async {
                        H.fire(Hx.medium);
                        setState(() => busy = true);
                        final ok = await s.setConfig('model', '${m.model} --provider ${m.provider}',
                          confirm: (message) async {
                            if (!context.mounted) return false;
                            return await showDDialog<bool>(context, (c) => DDialog(
                              title: '确认切换模型',
                              kind: DNoticeKind.warning,
                              body: '已选模型：${m.model}\n\n'
                                  '更换可能影响上下文大小或对话费用。请查看服务器警告：\n\n'
                                  '$message',
                              actions: [
                                DBtn(label: '保持当前模型', kind: DBtnKind.outline,
                                    onPressed: () => Navigator.of(c).pop(false)),
                                DBtn(label: '切换模型', icon: tb.Check.new,
                                    onPressed: () => Navigator.of(c).pop(true)),
                              ],
                            )) ?? false;
                          },
                        );
                        if (!context.mounted) return;
                        setState(() => busy = false);
                        if (ok) Navigator.of(context).pop();
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(dModelShort(m.model), textDirection: dDirOf(dModelShort(m.model)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: txt(14, weight: cur ? FontWeight.w600 : FontWeight.w500, height: 1.3)),
                            if (dModelShort(m.model) != m.model)
                              Text(m.model, textDirection: dDirOf(m.model),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: txt(11, color: D.muted, height: 1.35)),
                            if (m.isCustom)
                              Container(
                                margin: const EdgeInsets.only(top: 3),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: D.accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(D.rPill),
                                ),
                                child: Text('自定义', textDirection: TextDirection.ltr, style: txt(10, color: D.accent, height: 1.2)),
                              ),
                          ]),
                        ),
                        if (m.isCustom)
                          GestureDetector(
                            onTap: () async {
                              H.fire(Hx.select);
                              final ok = await showDDialog<bool>(context, (c) => DDialog(
                                    title: '删除自定义模型',
                                    kind: DNoticeKind.warning,
                                    body: '“${m.model}”将从自定义模型中删除，服务器上的模型不受影响。',
                                    actions: [
                                      DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
                                      DBtn(
                                          label: '删除',
                                          icon: tb.Trash.new,
                                          kind: DBtnKind.danger,
                                          haptic: Hx.heavy,
                                          onPressed: () => Navigator.of(c).pop(true)),
                                    ],
                                  ));
                              if (ok == true && context.mounted) {
                                await widget.store.removeCustomModel(m.provider, m.model);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: ic(tb.Trash.new, size: 15, color: D.muted),
                            ),
                          ),
                        // Selected mark: a small glass drop (same rim, lit top
                        // edge and soft shadow as every glass control) holding
                        // a coral check, scaling in when the row becomes current.
                        AnimatedSwitcher(
                          duration: D.tIn,
                          switchInCurve: D.spring,
                          switchOutCurve: D.easeIn,
                          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                          child: cur
                              ? Padding(
                                  key: const ValueKey('on'),
                                  padding: const EdgeInsets.only(left: 10),
                                  child: DGlassPill(
                                    width: 28,
                                    height: 28,
                                    radius: 14,
                                    body: D.surfaceTop,
                                    tint: 0.95,
                                    child: Center(child: ic(tb.Check.new, size: 15, color: D.accent)),
                                  ),
                                )
                              : const SizedBox(key: ValueKey('off')),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ));
        }
        return Padding(
          padding: EdgeInsets.only(bottom: kb),
          child: DGlass(
            height: h * 0.86,
            margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            radius: 34,
                        tint: G.panelTint,
          panel: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 14),
                  decoration: BoxDecoration(color: D.surfaceTop, borderRadius: BorderRadius.circular(D.rPill)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(children: [
                  ic(tb.Cpu.new, size: 18, color: D.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text('模型与设置', textDirection: TextDirection.ltr, style: txt(17, weight: FontWeight.w700))),
                  AnimatedOpacity(
                    opacity: busy ? 1 : 0,
                    duration: D.tIn,
                    child: RepaintBoundary(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: D.accent))),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: D.bg.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(D.rLg),
                    border: Border.all(color: D.hairline),
                  ),
                  child: Column(children: [
                    _effortRow(effort),
                    Container(height: 1, margin: const EdgeInsetsDirectional.only(start: 43), color: D.borderSoft),
                    _switchRow(tb.Bolt.new, '快速模式', fast, (v) => s.setConfig('fast', v ? 'fast' : 'normal')),
                    Container(height: 1, margin: const EdgeInsetsDirectional.only(start: 43), color: D.borderSoft),
                    _switchRow(tb.ShieldOff.new, '本会话自动批准', yolo,
                        (v) => s.setConfig('yolo', v ? 'on' : 'off')),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Text('模型', textDirection: TextDirection.ltr, style: txt(12, color: D.faint, weight: FontWeight.w600, height: 1.3)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: DInput(
                  child: Row(children: [
                    ic(tb.Search.new, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        onChanged: (v) => setState(() => q = v),
                        style: txt(14),
                        cursorColor: D.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '搜索模型或服务商',
                          hintStyle: txt(14, color: D.faint),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    Text('${list.length}', textDirection: dDirOf('${list.length}'), style: txt(11, color: D.faint)),
                  ]),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: AnimatedSwitcher(
                  duration: D.tIn,
                  switchInCurve: D.ease,
                  child: s.models.isEmpty
                      ? Center(key: ValueKey('load'), child: CircularProgressIndicator(color: D.accent))
                      : list.isEmpty
                          ? Center(key: const ValueKey('none'), child: Text('无结果', textDirection: TextDirection.ltr, style: txt(13, color: D.muted)))
                          : ListView(
                              key: const ValueKey('list'),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              children: rows,
                            ),
                ),
              ),
              if (s.models.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: DBtn(
                  label: '添加自定义模型',
                  icon: tb.Plus.new,
                  kind: DBtnKind.outline,
                  onPressed: () {
                    H.fire(Hx.select);
                    _showAddCustomModelDialog(context);
                  },
                ),
              ),
              const SizedBox(height: 8),
            ]),
          ),
        );
      },
    );
  }
}

class _AddCustomModelDialog extends StatefulWidget {
  const _AddCustomModelDialog({required this.store});
  final HermesStore store;
  @override
  State<_AddCustomModelDialog> createState() => _AddCustomModelDialogState();
}

class _AddCustomModelDialogState extends State<_AddCustomModelDialog> {
  final provider = TextEditingController();
  final model = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    provider.dispose();
    model.dispose();
    super.dispose();
  }

  Widget _field(String label, TextEditingController c, IconCtor icon, String hint) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(label, textDirection: dDirOf(label), style: txt(12.5, color: D.muted, weight: FontWeight.w600)),
        ),
        DInput(
          child: Row(children: [
            ic(icon, size: 16),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: c,
                textDirection: TextDirection.ltr,
                style: txt(14.5),
                cursorColor: D.accent,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hint,
                  hintStyle: txt(14.5, color: D.faint),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ]),
        ),
      ]);

  Future<void> _save() async {
    if (busy) return;
    if (provider.text.trim().isEmpty || model.text.trim().isEmpty) {
      setState(() => error = '请填写服务商和模型名。');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.store.addCustomModel(provider.text, model.text);
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: DGlass(
          radius: 28,
          panel: true,
          tint: G.panelTint,
          pad: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: D.accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Center(child: ic(tb.Plus.new, size: 19, color: D.accent)),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Text('添加自定义模型', textDirection: dDirOf('添加自定义模型'),
                      style: txt(17, weight: FontWeight.w700, height: 1.35))),
              DIconBtn(icon: tb.X.new, size: 36, tooltip: '关闭', onPressed: () => Navigator.of(context).maybePop()),
            ]),
            const SizedBox(height: 14),
            Text('填入服务商和模型名，例如服务商 workbuddy、模型 deepseek-v4-pro。保存后会出现在模型列表中，仅保存在本机。',
                textDirection: TextDirection.ltr, style: txt(13.5, color: D.muted, height: 1.65)),
            const SizedBox(height: 14),
            _field('服务商', provider, tb.Cpu.new, '如 workbuddy'),
            const SizedBox(height: 10),
            _field('模型', model, tb.Brain.new, '如 deepseek-v4-pro'),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, textDirection: dDirOf(error!), style: txt(12.5, color: D.danger)),
            ],
            const SizedBox(height: 20),
            DBtn(label: '保存', icon: tb.Check.new, onPressed: busy ? null : _save),
            const SizedBox(height: 8),
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(context).maybePop()),
          ]),
        ),
      ),
    );
  }
}


/// Persistent bar for a refused send/steer: stays above the composer until it
/// succeeds or is dismissed, so the failure does not flash past as a toast.
class SendFailureCard extends StatelessWidget {
  const SendFailureCard({super.key, required this.store});
  final HermesStore store;

  @override
  Widget build(BuildContext context) {
    final f = store.failure;
    if (f == null) return const SizedBox.shrink();
    return DGlass(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      radius: 18,
      tint: G.panelTint,
      pad: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: Row(children: [
        ic(tb.AlertTriangle.new, size: 16, color: D.danger),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(f.steer ? '指引未发送' : '发送失败', style: txt(12.5, weight: FontWeight.w600, color: D.danger)),
            const SizedBox(height: 2),
            Text(f.message, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: dDirOf(f.message), style: txt(11.5, color: D.muted)),
          ]),
        ),
        DBtn(label: '重试', dense: true, kind: DBtnKind.outline, onPressed: () => unawaited(store.retryFailure())),
        DIconBtn(icon: tb.X.new, size: 30, tooltip: '关闭', onPressed: store.dismissFailure),
      ]),
    );
  }
}
