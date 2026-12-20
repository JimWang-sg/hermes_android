part of '../main.dart';

/// In-session search: a hit is a message whose text contains the query. Only
/// the turns a reader scans (prompts, replies, notices) are searched — tool
/// output and thinking blocks are noise when locating a point in a chat.
List<ChatItem> chatSearchHits(List<ChatItem> items, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return items
      .where((it) =>
          (it.kind == 'user' || it.kind == 'assistant' || it.kind == 'notice') &&
          it.text.toLowerCase().contains(q))
      .toList();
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
        ]),
      ),
    );
  }
}
