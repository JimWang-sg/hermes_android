part of '../main.dart';

/// 「新建机器人」对话框：填标识 / 显示名 / 描述，调 profiles.create，成功后刷新列表。
Future<bool?> showNewBotDialog(BuildContext context, HermesStore store) =>
    showDDialog<bool>(context, (c) => _NewBotDialog(store: store));

const _reservedBotNames = {'default', 'hermes', 'test', 'tmp', 'root', 'sudo'};
final _botNamePattern = RegExp(r'^[a-z0-9][a-z0-9_-]{1,39}$');

/// 为什么这个标识不能用；可用时返回 null。
String? botNameProblem(String raw, Iterable<String> taken) {
  final name = raw.trim();
  if (name.isEmpty) return '请填写标识';
  if (!_botNamePattern.hasMatch(name)) return '只用小写字母、数字、- 和 _，长度 2-40，字母或数字开头';
  if (_reservedBotNames.contains(name)) return '这个标识是系统保留的';
  if (taken.contains(name)) return '已经有同名机器人了';
  return null;
}

class _NewBotDialog extends StatefulWidget {
  const _NewBotDialog({required this.store});
  final HermesStore store;

  @override
  State<_NewBotDialog> createState() => _NewBotDialogState();
}

class _NewBotDialogState extends State<_NewBotDialog> {
  final _name = TextEditingController();
  final _title = TextEditingController();
  final _desc = TextEditingController();
  bool _clone = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final taken = widget.store.bots.map((b) => b.name).toSet();
    final problem = botNameProblem(_name.text, taken);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.store.createBot(
      name: _name.text.trim(),
      title: _title.text,
      description: _desc.text,
      cloneFromDefault: _clone,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _error = err;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  Widget _field(String label, TextEditingController c, IconCtor icon,
      {String? hint, int maxLines = 1, String? helper}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(label, style: txt(12.5, color: D.muted, weight: FontWeight.w600)),
      ),
      DInput(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: ic(icon, size: 16)),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: c,
              enabled: !_busy,
              maxLines: maxLines,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              style: txt(14.5),
              cursorColor: D.accent,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: hint,
                hintStyle: txt(13.5, color: D.faint),
              ),
            ),
          ),
        ]),
      ),
      if (helper != null)
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 5),
          child: Text(helper, style: txt(11, color: D.faint, height: 1.4)),
        ),
    ]);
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
                decoration: BoxDecoration(color: D.accent.withValues(alpha: 0.14), shape: BoxShape.circle),
                child: Center(child: ic(tb.Robot.new, size: 19, color: D.accent)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('新建机器人', style: txt(17, weight: FontWeight.w700, height: 1.35))),
              DIconBtn(
                icon: tb.X.new,
                size: 36,
                tooltip: '关闭',
                onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
              ),
            ]),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _field('标识（英文，唯一）', _name, tb.Tag.new,
                      hint: 'inbox-triage', helper: '用这个名字区分机器人，创建后不建议改'),
                  const SizedBox(height: 14),
                  _field('显示名称', _title, tb.User.new, hint: '收件箱助手（可选）'),
                  const SizedBox(height: 14),
                  _field('描述', _desc, tb.Notes.new, hint: '它负责什么（可选）', maxLines: 2),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(D.rSm),
                    onTap: _busy ? null : () => setState(() => _clone = !_clone),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Row(children: [
                        ic(_clone ? tb.CircleCheck.new : tb.Circle.new,
                            size: 18, color: _clone ? D.accent : D.faint),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('复制主配置（沿用现有技能与设置）', style: txt(13, color: D.fg.withValues(alpha: 0.86))),
                        ),
                      ]),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_error!, style: txt(12.5, color: D.danger, height: 1.45)),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text('创建可能要几十秒（初始化技能和配置）。', style: txt(11, color: D.faint)),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: DBtn(
                  label: '取消',
                  kind: DBtnKind.outline,
                  onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DBtn(
                  label: _busy ? '创建中…' : '创建',
                  icon: _busy ? tb.Loader2.new : tb.Plus.new,
                  onPressed: _busy ? null : _create,
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
