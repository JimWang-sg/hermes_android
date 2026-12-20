part of '../main.dart';

/// In-session search: a hit is a message whose text contains the query. Only
/// the turns a reader scans (prompts, replies, notices) are searched — tool
/// output and thinking blocks are noise when locating a point in a chat.
List<ChatItem> chatSearchHits(List<ChatItem> items, String query, {bool deep = false}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return items
      .where((it) =>
          (deep || it.kind == 'user' || it.kind == 'assistant' || it.kind == 'notice') &&
          it.text.toLowerCase().contains(q))
      .toList();
}

const _findRecentKey = 'chat.find.recent';
const findRecentMax = 6;

/// Most recent search terms, newest first.
Future<List<String>> loadFindRecents() async {
  try {
    final raw = await Connections.instance.kv.read(_findRecentKey);
    if (raw == null || raw.isEmpty) return const [];
    final arr = jsonDecode(raw);
    return arr is List ? arr.whereType<String>().take(findRecentMax).toList() : const [];
  } catch (e) {
    AppLog.i.write('find.recents', e);
    return const [];
  }
}

/// Adds [query] to the front of the saved terms and returns the new list.
Future<List<String>> pushFindRecent(String query) async {
  final q = query.trim();
  if (q.isEmpty) return loadFindRecents();
  final cur = await loadFindRecents();
  final next = [q, ...cur.where((e) => e != q)].take(findRecentMax).toList();
  try {
    await Connections.instance.kv.write(_findRecentKey, jsonEncode(next));
  } catch (e) {
    AppLog.i.write('find.recents', e);
  }
  return next;
}

/// A one-line excerpt around the first match, shown under the find bar.
String chatSnippet(String text, String query, {int before = 18, int after = 42}) {
  final q = query.trim();
  if (q.isEmpty) return '';
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final at = flat.toLowerCase().indexOf(q.toLowerCase());
  if (at < 0) return flat.length > 80 ? '${flat.substring(0, 80)}…' : flat;
  final s = (at - before).clamp(0, flat.length);
  final e = (at + q.length + after).clamp(0, flat.length);
  return '${s > 0 ? '…' : ''}${flat.substring(s, e).trim()}${e < flat.length ? '…' : ''}';
}

/// Floating find bar over the transcript: query field, "3/7" counter, previous
/// / next hit, and the snippet of the hit currently located.
class ChatFindBar extends StatelessWidget {
  const ChatFindBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.count,
    required this.pos,
    required this.snippet,
    required this.onChanged,
    required this.onPrev,
    required this.onNext,
    required this.onClose,
    required this.top,
    this.deep = false,
    this.onDeep,
    this.recents = const [],
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final int count;
  final int pos; // 1-based; 0 when nothing matched
  final String snippet;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onClose;
  final double top;
  final bool deep;
  final VoidCallback? onDeep;
  final List<String> recents;

  @override
  Widget build(BuildContext context) {
    final has = count > 0;
    final active = query.trim().isNotEmpty;
    return Positioned(
      left: 10,
      right: 10,
      top: top + 4,
      child: DGlass(
        radius: 22,
        tint: G.panelTint,
        pad: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            ic(tb.Search.new, size: 16, color: D.faint),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                style: txt(14),
                cursorColor: D.accent,
                textInputAction: TextInputAction.search,
                onChanged: onChanged,
                onSubmitted: (_) => onNext(),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索此会话',
                  hintStyle: txt(14, color: D.faint),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
            if (active)
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 2),
                child: Text(has ? '$pos/$count' : '无匹配',
                    textDirection: TextDirection.ltr,
                    style: txt(12, color: has ? D.muted : D.danger, weight: FontWeight.w600)),
              ),
            DIconBtn(icon: tb.ChevronUp.new, size: 30, tooltip: '上一处', onPressed: has ? onPrev : null),
            DIconBtn(icon: tb.ChevronDown.new, size: 30, tooltip: '下一处', onPressed: has ? onNext : null),
            DIconBtn(icon: tb.X.new, size: 30, tooltip: '关闭搜索', onPressed: onClose),
          ]),
          if (has && snippet.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 24, right: 10, bottom: 8, top: 0),
              child: Text(snippet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: dDirOf(snippet),
                  style: txt(11.5, color: D.muted)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 8, 6),
            child: Row(children: [
              // Tools and thinking blocks are noise for most searches; this
              // widens the net when the phrase only appears in a step.
              _FindChip(
                label: '含工具与思考',
                on: deep,
                onTap: onDeep,
              ),
              if (!active && recents.isNotEmpty) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(children: [
                      for (final r in recents)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: _FindChip(label: r, on: false, onTap: () => onChanged(r)),
                        ),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}


class _FindChip extends StatelessWidget {
  const _FindChip({required this.label, required this.on, this.onTap});
  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(D.rPill),
        child: InkWell(
          borderRadius: BorderRadius.circular(D.rPill),
          onTap: onTap == null
              ? null
              : () {
                  H.fire(Hx.light);
                  onTap!();
                },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: on ? D.accent.withValues(alpha: 0.16) : D.surfaceHi.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(D.rPill),
              border: Border.all(color: on ? D.accent.withValues(alpha: 0.55) : D.borderSoft),
            ),
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: dDirOf(label),
                style: txt(11.5, color: on ? D.accent : D.muted, weight: on ? FontWeight.w600 : FontWeight.w400)),
          ),
        ),
      );
}
