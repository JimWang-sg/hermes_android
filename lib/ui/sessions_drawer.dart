part of '../main.dart';

class SessionsDrawer extends StatefulWidget {
  const SessionsDrawer(
      {super.key, required this.store, required this.onLogout, this.onBackground, this.onConnections});
  final VoidCallback? onBackground;
  final VoidCallback? onConnections;
  final HermesStore store;
  final VoidCallback onLogout;
  @override
  State<SessionsDrawer> createState() => _SessionsDrawerState();
}

class _SessionsDrawerState extends State<SessionsDrawer> {
  String q = '';
  bool _bots = false; // Sessions tab (default) or Bots tab
  bool _footerOpen = false; // footer entries folded until tapped
  bool _refreshing = false;
  int _spin = 0; // each tap adds a quarter turn to the refresh glyph
  bool _selMode = false; // multi-select: tap toggles, actions apply in bulk
  final Set<String> _sel = {};
  String? _connName;

  @override
  void initState() {
    super.initState();
    unawaited(_readConnName());
  }

  @override
  void didUpdateWidget(SessionsDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) _readConnName();
  }

  /// The gateway's saved name (falls back to the host), read once per gateway.
  Future<void> _readConnName() async {
    try {
      final act = await Connections.instance.active();
      if (mounted) setState(() => _connName = act?.name);
    } catch (e) {
      AppLog.i.write('home.connName', e);
    }
  }

  /// Refresh with visible feedback: the glyph spins for the duration, then a
  /// short toast confirms the list was reloaded.
  /// 「新建机器人」：对话框里创建，成功后列表由 store 自己刷新。
  Future<void> _newBot() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final made = await showNewBotDialog(context, widget.store);
    if (made == true && mounted) DFeedback.show(context, '已创建机器人');
  }

  Future<void> _doRefresh() async {
    if (_refreshing) return;
    H.fire(Hx.light);
    setState(() {
      _refreshing = true;
      _spin++;
    });
    try {
      await Future.wait([
        widget.store.refreshSessions(),
        widget.store.refreshActive(),
        widget.store.refreshBots(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
    if (!mounted) return;
    DFeedback.show(context, '会话列表已刷新');
  }

  /// Long-press housekeeping on a drawer row: rename, archive or delete, all
  /// served by the gateway's ``session.mutate`` verbs (see HermesStore.mutateSession).
  Future<void> _sessionActions(SessionRow r) async {
    H.fire(Hx.light);
    final label = r.title.isEmpty ? '未命名会话' : r.title;
    final act = await showDDialog<String>(
        context,
        (c) => DDialog(
              title: label,
              kind: DNoticeKind.info,
              body: '选择要对此会话执行的操作。',
              // Stacked decision-first, so the list reads top-down: the last
              // entry here is the cancel row at the bottom of the dialog.
              actions: [
                DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(null)),
                DBtn(label: '删除', icon: tb.Trash.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop('delete')),
                DBtn(label: '归档', icon: tb.Archive.new, kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop('archive')),
                DBtn(label: '改名', icon: tb.Pencil.new, onPressed: () => Navigator.of(c).pop('rename')),
                DBtn(
                    label: r.pinned ? '取消置顶' : '置顶',
                    icon: r.pinned ? tb.PinnedOff.new : tb.Pinned.new,
                    onPressed: () => Navigator.of(c).pop('pin')),
              ],
            ),
      );
    if (act == null || !mounted) return;
    if (act == 'pin') {
      await widget.store.pinSession(r.id, !r.pinned);
    } else if (act == 'rename') {
      final initial = label == '未命名会话' ? '' : label;
      final ok = await showDDialog<bool>(context, (c) => _RenameSessionDialog(initial: initial, onRename: (t) => widget.store.renameSession(r.id, t)));
      if (ok == true && mounted) setState(() {});
    } else if (act == 'archive') {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
            title: '归档会话',
            kind: DNoticeKind.info,
            body: '“$label”将从列表中隐藏，历史仍保留在服务器上。',
            actions: [
              DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
              DBtn(label: '归档', icon: tb.Archive.new, onPressed: () => Navigator.of(c).pop(true)),
            ],
          ));
      if (ok == true) await widget.store.archiveSession(r.id, true);
    } else if (act == 'delete') {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
            title: '删除会话',
            kind: DNoticeKind.warning,
            body: '“$label”将从服务器永久删除，无法恢复。',
            actions: [
              DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
              DBtn(label: '删除', icon: tb.Trash.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop(true)),
            ],
          ));
      if (ok == true) {
        FocusManager.instance.primaryFocus?.unfocus();
        await widget.store.deleteSession(r.id);
      }
    }
  }

  /// Footer swapped in while multi-select is on: a select-all toggle plus the
  /// three bulk actions, disabled until something is picked.
  Widget _selBar(List<SessionRow> rows) {
    final n = _sel.length;
    final all = rows.isNotEmpty && _sel.length == rows.length;
    final none = n == 0;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 6), color: D.borderSoft),
      Row(children: [
        Expanded(
          child: Text('已选 $n 项', textDirection: dDirOf('已选 $n 项'),
              style: txt(12.5, color: D.muted, weight: FontWeight.w500)),
        ),
        DBtn(
          label: all ? '取消全选' : '全选',
          kind: DBtnKind.ghost,
          dense: true,
          onPressed: rows.isEmpty
              ? null
              : () => setState(() {
                    if (all) {
                      _sel.clear();
                    } else {
                      _sel.addAll(rows.map((r) => r.id));
                    }
                  }),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Row(children: [
          Expanded(
            child: DBtn(
              label: '置顶',
              icon: tb.Pinned.new,
              kind: DBtnKind.outline,
              dense: true,
              onPressed: none ? null : () => _bulkAction('pin'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: DBtn(
              label: '归档',
              icon: tb.Archive.new,
              kind: DBtnKind.outline,
              dense: true,
              onPressed: none ? null : () => _bulkAction('archive'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: DBtn(
              label: '删除',
              icon: tb.Trash.new,
              kind: DBtnKind.danger,
              dense: true,
              onPressed: none ? null : () => _bulkAction('delete'),
            ),
          ),
        ]),
      ),
    ]);
  }

  /// Applies a bulk action to the current selection. Archive and delete are
  /// destructive, so they confirm first with the count.
  Future<void> _bulkAction(String action) async {
    final ids = _sel.toList();
    if (ids.isEmpty) return;
    final n = ids.length;
    if (action == 'archive' || action == 'delete') {
      final ok = await showDDialog<bool>(
          context,
          (c) => DDialog(
                title: action == 'delete' ? '删除 $n 个会话' : '归档 $n 个会话',
                kind: action == 'delete' ? DNoticeKind.warning : DNoticeKind.info,
                body: action == 'delete'
                    ? '选中的 $n 个会话将从服务器永久删除，无法恢复。'
                    : '选中的 $n 个会话将从列表中隐藏，历史仍保留在服务器上。',
                actions: [
                  DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
                  DBtn(
                      label: action == 'delete' ? '删除' : '归档',
                      icon: action == 'delete' ? tb.Trash.new : tb.Archive.new,
                      kind: action == 'delete' ? DBtnKind.danger : DBtnKind.fill,
                      haptic: action == 'delete' ? Hx.heavy : null,
                      onPressed: () => Navigator.of(c).pop(true)),
                ],
              ));
      if (ok != true || !mounted) return;
    }
    H.fire(Hx.light);
    // The confirm dialog hands focus back to the search field (and its IME) on
    // dismiss; drop it before the rows disappear so the keyboard stays down.
    FocusManager.instance.primaryFocus?.unfocus();
    final store = widget.store;
    final failed = switch (action) {
      'pin' => await store.pinSessions(ids, true),
      'archive' => await store.archiveSessions(ids),
      _ => await store.deleteSessions(ids),
    };
    if (!mounted) return;
    setState(() {
      if (failed.isEmpty) {
        _selMode = false;
        _sel.clear();
      } else {
        // Keep only the rows that refused so they can be retried; the list is
        // re-read from the server, so anything still there is really still there.
        _sel
          ..clear()
          ..addAll(failed);
      }
    });
    final okCount = n - failed.length;
    final verb = action == 'pin' ? '置顶' : action == 'archive' ? '归档' : '删除';
    DFeedback.show(
        context,
        failed.isEmpty
            ? '已$verb $okCount 个会话'
            : '已$verb $okCount 个，${failed.length} 个未能$verb，已保留勾选');
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final rows = store.sessions
        .where((s) => q.isEmpty || s.title.toLowerCase().contains(q.toLowerCase()) || s.id.contains(q))
        .toList();
    final botRows = store.bots
        .where((b) =>
            q.isEmpty ||
            b.title.toLowerCase().contains(q.toLowerCase()) ||
            b.name.toLowerCase().contains(q.toLowerCase()) ||
            b.preview.toLowerCase().contains(q.toLowerCase()))
        .toList();
    // Message-content hits (server FTS) whose session the title filter did not
    // already list: shown under a 消息内容 header.
    final hits = q.trim().isEmpty
        ? const <SessionSearchHit>[]
        : store.contentHits.where((h) => !rows.any((r) => r.id == h.row.id)).toList();

    Widget tabBtn(String label, IconCtor icon, bool on, VoidCallback onTap) => Expanded(
          child: Material(
            color: on ? D.surfaceTop.withValues(alpha: 0.75) : Colors.transparent,
            borderRadius: BorderRadius.circular(D.rPill),
            child: InkWell(
              key: ValueKey('tab-$label'),
              borderRadius: BorderRadius.circular(D.rPill),
              onTap: () {
                H.fire(Hx.light);
                onTap();
              },
              child: SizedBox(
                height: 38,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ic(icon, size: 16, color: on ? D.fg : D.muted),
                  const SizedBox(width: 7),
                  Text(label, textDirection: dDirOf(label), style: txt(13.5, weight: FontWeight.w600, color: on ? D.fg : D.muted)),
                ]),
              ),
            ),
          ),
        );

    Widget botTile(BotInfo b) {
      final chatId = b.openId;
      return BotRowTile(
        bot: b,
        selected: chatId != null && (chatId == store.storedId || b.canonicalId == store.storedId),
        busy: store.botWorking(b),
        opening: store.openingBot == b.name,
        onTap: () {
          H.fire(Hx.light);
          Navigator.of(context).pop();
          store.openBot(b);
        },
      );
    }

    Future<void> confirmLogout() async {
      final ok = await showDDialog<bool>(context, (c) => DDialog(
          title: '退出登录',
          kind: DNoticeKind.warning,
          body: '当前网关的会话将结束。已保存的网关仍在“网关与连接”中。',
          actions: [
            DBtn(label: '取消', kind: DBtnKind.outline, onPressed: () => Navigator.of(c).pop(false)),
            DBtn(label: '退出登录', icon: tb.Logout.new, kind: DBtnKind.danger, haptic: Hx.heavy, onPressed: () => Navigator.of(c).pop(true)),
          ],
        ),
      );
      if (ok == true) widget.onLogout();
    }

    void open(SessionRow r) {
      H.fire(Hx.light);
      // Leaving the chat: drop the composer's focus so the keyboard does not
      // come back up (and shift the page) when the drawer closes.
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop();
      store.openSession(r);
    }

    /// A message-content search hit: the session's title, then the matched
    /// snippet from its transcript.
    Widget hitTile(SessionSearchHit h) {
      final r = h.row;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(D.rMd),
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rMd),
            onTap: () => open(r),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.title.isEmpty ? '未命名会话' : r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: _dirOf(r.title),
                    style: txt(13.5, weight: FontWeight.w500, height: 1.3)),
                const SizedBox(height: 2),
                Text(h.snippet,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textDirection: _dirOf(h.snippet),
                    style: txt(12, color: D.muted, height: 1.35)),
              ]),
            ),
          ),
        ),
      );
    }

    /// Plain text row: title, then source and time. Only the open session is
    /// shaded; a live session carries its status as a trailing pill (merged
    /// with the old 进行中的会话 section — running sessions are rows here).
    Widget tile(SessionRow r) {
      final on = r.id == store.storedId;
      final picked = _sel.contains(r.id);
      final act = store.activeFor(r.id);
      final busy = act?.busy == true;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: picked
              ? D.accent.withValues(alpha: 0.14)
              : (on ? D.surfaceTop.withValues(alpha: 0.55) : Colors.transparent),
          borderRadius: BorderRadius.circular(D.rMd),
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rMd),
            onTap: () {
              if (_selMode) {
                setState(() => picked ? _sel.remove(r.id) : _sel.add(r.id));
                return;
              }
              open(r);
            },
            onLongPress: () {
              if (_selMode) {
                setState(() => picked ? _sel.remove(r.id) : _sel.add(r.id));
                return;
              }
              _sessionActions(r);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 5, 12, 5),
                child: Row(children: [
                  if (_selMode)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ic(picked ? tb.SquareCheckFilled.new : tb.Square.new,
                          size: 20, color: picked ? D.accent : D.faint),
                    )
                  else ...[
                    AnimatedContainer(
                      duration: D.tIn,
                      curve: D.ease,
                      width: 3,
                      height: on ? 20 : 0,
                      decoration: BoxDecoration(color: D.accent, borderRadius: BorderRadius.circular(D.rPill)),
                    ),
                    const SizedBox(width: 9),
                  ],
                  // Title and the source/time caption share one line so the
                  // drawer fits roughly half again as many sessions.
                  Expanded(
                    child: Row(children: [
                      Flexible(
                        child: Text(r.title.isEmpty ? '未命名会话' : r.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: _dirOf(r.title),
                            style: txt(14, weight: on ? FontWeight.w600 : FontWeight.w400, height: 1.3)),
                      ),
                      const SizedBox(width: 8),
                      Text('${_sourceLabel(r.source)} · ${_when(r.startedAt)}',
                          maxLines: 1,
                          textDirection: TextDirection.ltr, style: txt(11.5, color: D.faint, height: 1.3)),
                    ]),
                  ),
                  if (r.pinned) ...[
                    const SizedBox(width: 6),
                    ic(tb.Pinned.new, size: 13, color: D.accent),
                  ],
                  if (act != null) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: (busy ? D.ok : D.muted).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(D.rPill),
                      ),
                      child: Text(_statusLabel(act.status),
                          textDirection: dDirOf(_statusLabel(act.status)),
                          style: txt(11, color: busy ? D.ok : D.muted, weight: FontWeight.w600, height: 1.2)),
                    ),
                  ],
                  if (busy) ...[const SizedBox(width: 10), const StatusDot(busy: true)],
                ]),
              ),
            ),
          ),
        ),
      );
    }

    Widget footerBtn(IconCtor icon, String label, VoidCallback onTap, {String? value}) => Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(D.rSm),
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rSm),
            onTap: () {
              H.fire(Hx.light);
              onTap();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(children: [
                  ic(icon, size: 18, color: D.muted),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label, textDirection: dDirOf(label), style: txt(14, color: D.fg.withValues(alpha: 0.86)))),
                  if (value != null)
                    Flexible(
                      child: Text(value, textDirection: dDirOf(value),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: txt(11.5, color: D.faint)),
                    ),
                ]),
              ),
            ),
          ),
        );

    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      width: MediaQuery.of(context).size.width * 0.88,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: DGlass(
          margin: const EdgeInsetsDirectional.fromSTEB(8, 8, 0, 8),
          radius: 30,
                    tint: G.panelTint,
          panel: true,
          pad: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 2, 10),
              child: Row(children: [
                Expanded(child: Text('Hermes', textDirection: TextDirection.ltr, style: txt(22, weight: FontWeight.w700, height: 1.2))),
                if (!_bots) ...[
                  Tooltip(
                    message: _selMode ? '退出多选' : '多选',
                    child: DIconBtn(
                      icon: _selMode ? tb.X.new : tb.ListCheck.new,
                      size: 40,
                      active: _selMode,
                      onPressed: () => setState(() {
                        // Drop the search box's focus so the keyboard does not
                        // stay up over the list while picking rows.
                        FocusManager.instance.primaryFocus?.unfocus();
                        _selMode = !_selMode;
                        _sel.clear();
                      }),
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                if (_bots) ...[
                  Tooltip(
                    message: '新建机器人',
                    child: DIconBtn(
                      icon: tb.Plus.new,
                      size: 40,
                      onPressed: _newBot,
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                Tooltip(
                  message: _refreshing ? '正在刷新…' : '刷新',
                  child: AnimatedRotation(
                    turns: _spin.toDouble(),
                    duration: const Duration(milliseconds: 450),
                    curve: D.ease,
                    child: DIconBtn(
                      icon: tb.Refresh.new,
                      size: 40,
                      tint: _refreshing ? D.accent : null,
                      haptic: Hx.light,
                      onPressed: _doRefresh,
                    ),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: D.surfaceHi.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(D.rPill)),
                child: Row(children: [
                  tabBtn('会话', tb.Messages.new, !_bots, () => setState(() => _bots = false)),
                  tabBtn('机器人', tb.Robot.new, _bots, () => setState(() {
                        _bots = true;
                        _selMode = false;
                        _sel.clear();
                      })),
                ]),
              ),
            ),
            Row(children: [
              Expanded(
                child: DInput(
                  pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  child: Row(children: [
                    ic(tb.Search.new, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        onChanged: (v) {
                          setState(() => q = v);
                          store.searchContent(v);
                        },
                        style: txt(14),
                        cursorColor: D.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: _bots ? '搜索机器人' : '搜索会话',
                          hintStyle: TextStyle(color: D.faint, fontSize: 14),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              DIconBtn(
                icon: tb.Edit.new,
                size: 44,
                primary: true,
                tooltip: '新建会话',
                onPressed: () {
                  Navigator.of(context).pop();
                  store.newSession();
                },
              ),
            ]),
            Expanded(
              child: _bots
                  ? (store.loadingBots && store.bots.isEmpty
                      ? Center(child: CircularProgressIndicator(color: kPrimary))
                      : ListView(key: ValueKey('bots-list'), padding: const EdgeInsets.only(top: 4), children: [
                          if (store.botsError != null && store.bots.isEmpty) BotsEmpty(store.botsError!),
                          if (store.botsError == null && botRows.isEmpty) BotsEmpty(q.isEmpty ? '没有机器人' : '无结果'),
                          ...botRows.map(botTile),
                        ]))
                  : store.loadingSessions && store.sessions.isEmpty
                  ? Center(child: CircularProgressIndicator(color: kPrimary))
                  : ListView(padding: const EdgeInsets.only(top: 4), children: [
                      if (rows.isEmpty && hits.isEmpty && !store.searchingContent)
                        Padding(
                          padding: const EdgeInsets.only(top: 48),
                          child: Center(child: Text(q.isEmpty ? '没有会话' : '无结果', textDirection: dDirOf(q.isEmpty ? '没有会话' : '无结果'), style: txt(13.5, color: D.muted))),
                        ),
                      // No section headers: pinned rows sort to the top (marked
                      // with the pin glyph) and the rest follow by recency, so
                      // the drawer shows more sessions per screen.
                      ...rows.map(tile),
                      if (hits.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 2),
                          child: Text('消息内容', style: txt(11.5, color: D.faint, weight: FontWeight.w600)),
                        ),
                        ...hits.map(hitTile),
                      ],
                      if (store.searchingContent && q.trim().isNotEmpty && rows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Center(
                              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary))),
                        ),
                    ]),
            ),
            if (_selMode)
              _selBar(rows)
            else ...[
            // The footer collapses to one line by default so the session list
            // gets the vertical space; tap to unfold the four entries.
            ValueListenableBuilder<String?>(
              valueListenable: UpdateCheck.latest,
              builder: (context, newVer, _) => InkWell(
                key: const ValueKey('drawer-footer-toggle'),
                borderRadius: BorderRadius.circular(D.rSm),
                onTap: () {
                  H.fire(Hx.light);
                  setState(() => _footerOpen = !_footerOpen);
                },
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    ic(tb.Dots.new, size: 18, color: D.muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('更多', textDirection: TextDirection.ltr,
                          style: txt(13.5, color: D.muted, weight: FontWeight.w500)),
                    ),
                    if (newVer != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: D.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text('新版本', style: txt(11, color: D.accent, weight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 6),
                    ],
                    AnimatedRotation(
                      turns: _footerOpen ? 0.5 : 0,
                      duration: D.tIn,
                      curve: D.ease,
                      child: ic(tb.ChevronDown.new, size: 18, color: D.muted),
                    ),
                  ]),
                ),
              ),
            ),
            DReveal(
              show: _footerOpen,
              alignment: Alignment.topCenter,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 6), color: D.borderSoft),
                ValueListenableBuilder<String?>(
                  valueListenable: UpdateCheck.latest,
                  builder: (context, v, _) => footerBtn(
                    tb.ArrowUpCircle.new,
                    '版本与更新',
                    () => unawaited(showDDialog(context,
                        (c) => ReleaseInfoDialog(baseUrl: currentApi?.baseUrl ?? ''))),
                    value: v == null ? null : '新版本 $v',
                  ),
                ),
                if (widget.onConnections != null)
                  footerBtn(tb.Server2.new, '网关与连接', widget.onConnections!, value: _connName),
                  footerBtn(tb.Settings.new, '设置', () => unawaited(openSettings(context))),
                ValueListenableBuilder<bool>(
                  valueListenable: themeLight,
                  builder: (_, light, _) => footerBtn(
                    light ? tb.Sun.new : tb.Moon2.new,
                    '白天模式',
                    () => unawaited(setLightMode(!light)),
                    value: light ? '开' : '关',
                  ),
                ),
                if (widget.onBackground != null) footerBtn(tb.Bolt.new, '后台连接', widget.onBackground!),
                Row(children: [
                  Expanded(child: footerBtn(tb.Logout.new, '退出登录', confirmLogout)),
                  const BioToggle(),
                ]),
              ]),
            ),
            ],
          ]),
        ),
      ),
    );
  }
}
