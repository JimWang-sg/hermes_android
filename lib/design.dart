import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import 'background.dart';
import 'log.dart';
import 'glass.dart';

/// Light-mode switch. [D] resolves its palette through this notifier, so
/// toggling it and rebuilding the tree repaints every token at once.
final ValueNotifier<bool> themeLight = ValueNotifier<bool>(false);

/// Theme choice from Settings: follow the system, or force light / dark.
final ValueNotifier<String> themePref = ValueNotifier<String>('system');

/// Text scale from Settings (0.92 small, 1.0 standard, 1.12 large). Every
/// [txt] style multiplies its size by this, so one value rescales the UI.
final ValueNotifier<double> fontScale = ValueNotifier<double>(1.0);

const _themeStore = FlutterSecureStorage();
const _themeKey = 'ui.theme.light';
const _themePrefKey = 'ui.theme.pref';
const _fontKey = 'ui.font.scale';
const fontChoices = <double>[0.92, 1.0, 1.12];

/// Resolves [themeLight] from the preference (system brightness for 'system').
void applyThemePref() {
  final pref = themePref.value;
  final light = switch (pref) {
    'light' => true,
    'dark' => false,
    _ => PlatformDispatcher.instance.platformBrightness == Brightness.light,
  };
  themeLight.value = light;
}

/// Restores the saved theme and text size. Called once from `main()`.
Future<void> loadThemePreference() async {
  try {
    final pref = await _themeStore.read(key: _themePrefKey);
    if (pref == 'light' || pref == 'dark' || pref == 'system') {
      themePref.value = pref!;
    } else {
      // Older builds stored only the light/dark switch.
      final legacy = await _themeStore.read(key: _themeKey);
      themePref.value = legacy == null ? 'system' : (legacy == '1' ? 'light' : 'dark');
    }
    applyThemePref();
  } catch (e) {
    AppLog.i.write('theme.load', e);
  }
  await loadFontPreference();
}

Future<void> loadFontPreference() async {
  try {
    final raw = await _themeStore.read(key: _fontKey);
    final v = double.tryParse(raw ?? '');
    if (v != null && fontChoices.any((c) => (c - v).abs() < 0.001)) fontScale.value = v;
  } catch (e) {
    AppLog.i.write('font.load', e);
  }
}

Future<void> setFontScale(double v) async {
  if (fontScale.value == v) return;
  fontScale.value = v;
  try {
    await _themeStore.write(key: _fontKey, value: v.toString());
  } catch (e) {
    AppLog.i.write('font.save', e);
  }
}

Future<void> setThemePref(String pref) async {
  themePref.value = pref;
  applyThemePref();
  try {
    await _themeStore.write(key: _themePrefKey, value: pref);
  } catch (e) {
    AppLog.i.write('theme.save', e);
  }
}

/// Switches between light and dark and remembers the choice.
Future<void> setLightMode(bool on) => setThemePref(on ? 'light' : 'dark');

class _Pal {
  const _Pal({
    required this.bg,
    required this.surface,
    required this.surfaceHi,
    required this.surfaceTop,
    required this.border,
    required this.borderSoft,
    required this.hairline,
    required this.fg,
    required this.muted,
    required this.faint,
    required this.onAccent,
    required this.accent,
    required this.accentDim,
    required this.accentWash,
    required this.ok,
    required this.danger,
    required this.info,
    required this.bubble,
    required this.rail,
  });
  final Color bg, surface, surfaceHi, surfaceTop, border, borderSoft, hairline;
  final Color fg, muted, faint, onAccent, accent, accentDim, accentWash;
  final Color ok, danger, info, bubble, rail;
}

/// Design tokens: a warm, Claude-Code-flavoured surface with soft depth.
/// Dark is the original palette; light is a warm paper counterpart.
class D {
  static const _dark = _Pal(
    bg: Color(0xFF141210),
    surface: Color(0xFF1C1917),
    surfaceHi: Color(0xFF262220),
    surfaceTop: Color(0xFF312C29),
    border: Color(0xFF3A3431),
    borderSoft: Color(0x14F3EEEA),
    hairline: Color(0x1FF3EEEA),
    fg: Color(0xFFF3EEEA),
    muted: Color(0xFFA49D96),
    faint: Color(0xFF7A726C),
    onAccent: Color(0xFFFFF7F3),
    accent: Color(0xFFD97757),
    accentDim: Color(0xFF9A5540),
    accentWash: Color(0xFF2E211C),
    ok: Color(0xFF8FAE84),
    danger: Color(0xFFC8564B),
    info: Color(0xFFB9A48A),
    bubble: Color(0xFF282422),
    rail: Color(0xFF3A3431),
  );

  static const _light = _Pal(
    bg: Color(0xFFF7F3EE),
    surface: Color(0xFFFFFFFF),
    surfaceHi: Color(0xFFEDE7DF),
    surfaceTop: Color(0xFFE2DBD1),
    border: Color(0xFFD3CBC0),
    borderSoft: Color(0x1A2B2118),
    hairline: Color(0x222B2118),
    fg: Color(0xFF1F1B18),
    muted: Color(0xFF6B6259),
    faint: Color(0xFF8F857A),
    onAccent: Color(0xFFFFF7F3),
    accent: Color(0xFFC2603F),
    accentDim: Color(0xFF9A5540),
    accentWash: Color(0xFFF6E2D6),
    ok: Color(0xFF4E7A46),
    danger: Color(0xFFB23A2E),
    info: Color(0xFF8A6E4B),
    bubble: Color(0xFFEAE3DA),
    rail: Color(0xFFD3CBC0),
  );

  static _Pal get _p => themeLight.value ? _light : _dark;

  // Surface ladder: each step is one even notch brighter, so layering reads
  // as depth without heavy borders or shadows.
  static Color get bg => _p.bg;
  static Color get surface => _p.surface;
  static Color get surfaceHi => _p.surfaceHi;
  static Color get surfaceTop => _p.surfaceTop;
  static Color get border => _p.border;
  // Hairlines are translucent: always a touch lighter than whatever they sit
  // on, so one token works on bg, cards and chips.
  static Color get borderSoft => _p.borderSoft;
  static Color get hairline => _p.hairline;
  static Color get fg => _p.fg;
  static Color get muted => _p.muted;
  static Color get faint => _p.faint; // tertiary: section labels, counts, timestamps
  static Color get onAccent => _p.onAccent;
  static Color get accent => _p.accent;
  static Color get accentDim => _p.accentDim;
  static Color get accentWash => _p.accentWash;
  static Color get ok => _p.ok;
  static Color get danger => _p.danger;
  static Color get info => _p.info; // waiting / queued: warm, not alarming

  /// Your own messages: a quiet raised fill, so coral stays reserved for
  /// actions (send, selected, live) instead of every line you typed.
  static Color get bubble => _p.bubble;
  static Color get rail => _p.rail;

  // Motion: fast in, quicker out, one smooth-out curve for every surface.
  static const tIn = Duration(milliseconds: 260);
  static const tOut = Duration(milliseconds: 160);
  static const tSheetIn = Duration(milliseconds: 380);
  static const tSheetOut = Duration(milliseconds: 220);
  static const tPress = Duration(milliseconds: 110);
  static const tRelease = Duration(milliseconds: 320);
  static const ease = Cubic(0.22, 1, 0.36, 1); // smooth decelerate: every open / move
  static const easeIn = Cubic(0.4, 0, 1, 1); // accelerate away: every close
  static const spring = Cubic(0.34, 1.36, 0.64, 1); // tiny overshoot: selection pill, press release

  static const rSm = 10.0;
  static const rMd = 14.0;
  static const rLg = 20.0;
  static const rPill = 999.0;

  static List<BoxShadow> get soft => themeLight.value
      ? const [BoxShadow(color: Color(0x1A000000), blurRadius: 14, offset: Offset(0, 4))]
      : const [BoxShadow(color: Color(0x4D000000), blurRadius: 14, offset: Offset(0, 4))];
  static List<BoxShadow> get lift => themeLight.value
      ? const [BoxShadow(color: Color(0x29000000), blurRadius: 32, offset: Offset(0, 14))]
      : const [BoxShadow(color: Color(0x80000000), blurRadius: 32, offset: Offset(0, 14))];
}

/// Haptic weight matched to what the control does.
enum Hx { none, select, light, medium, heavy }

class H {
  static void fire(Hx h) {
    switch (h) {
      case Hx.none:
        return;
      case Hx.select:
        HapticFeedback.selectionClick();
      case Hx.light:
        HapticFeedback.lightImpact();
      case Hx.medium:
        HapticFeedback.mediumImpact();
      case Hx.heavy:
        HapticFeedback.heavyImpact();
    }
  }

  /// Turn finished: two soft taps.
  static Future<void> success() async {
    unawaited(HapticFeedback.lightImpact());
    await Future.delayed(const Duration(milliseconds: 90));
    unawaited(HapticFeedback.mediumImpact());
  }

  /// Something failed: a firm double knock.
  static Future<void> error() async {
    unawaited(HapticFeedback.heavyImpact());
    await Future.delayed(const Duration(milliseconds: 110));
    unawaited(HapticFeedback.heavyImpact());
  }

  /// Needs your attention (approval / question).
  static Future<void> attention() async {
    unawaited(HapticFeedback.mediumImpact());
    await Future.delayed(const Duration(milliseconds: 140));
    unawaited(HapticFeedback.mediumImpact());
  }
}


/// Whether a value (command, path, tool name, Arabic copy) should lay out LTR.
/// Shared with the chat surface so mixed-direction rows behave the same.
/// CJK (Chinese/Japanese/Korean) and Latin are LTR; only RTL scripts
/// (Arabic, Hebrew, ...) force RTL. Previously any non-Latin script
/// (including Chinese) fell through to RTL, making Chinese input render
/// right-to-left — fixed.
TextDirection dDirOf(String s) {
  for (final r in s.runes) {
    // RTL scripts: Arabic, Hebrew, Syriac, Thaana, N'Ko, ...
    if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF)) {
      return TextDirection.rtl;
    }
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return TextDirection.ltr;
  }
  return TextDirection.ltr;
}

/// Open an http(s) URL in the system browser. Returns whether a handler
/// accepted the URL (callers may offer a copy fallback otherwise).
Future<bool> openExternalUrl(String url) async {
  var u = url.trim();
  if (!u.contains('://')) u = 'https://$u';
  final uri = Uri.tryParse(u);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // No browser / blocked: leave it to the caller.
    return false;
  }
}

final _urlRe = RegExp(r'https?://[^\s<>()\[\]{}"]+');

/// Punctuation that ends a sentence in Chinese/English text but is never
/// part of a URL. A bare URL pasted into a message usually trails one
/// (e.g. "详见 https://example.com。"), and opening it verbatim fails.
const _linkTrailing = '.,;:!?。，、；：！？）】」』》)]}>';

/// Full-width punctuation that cuts a URL short mid-match: the matcher is
/// greedy up to whitespace, so in Chinese text it swallows the sentence
/// after the URL ("https://example.com/setup。再见"). The first such mark
/// ends the URL; the rest stays plain text. Raw CJK letters are NOT cut,
/// so a URL with a CJK path segment still opens whole.
const _linkCut = '。，、；：！？「」『』（）【】《》〈〉…—·';

/// End of a URL match: cut at the first full-width punctuation mark, then
/// strip trailing ASCII punctuation (a trailing "." is a sentence end).
int _linkEnd(String text, RegExpMatch m) {
  var end = m.end;
  for (var j = m.start; j < m.end; j++) {
    if (_linkCut.contains(text[j])) {
      end = j;
      break;
    }
  }
  while (end > m.start && _linkTrailing.contains(text[end - 1])) {
    end--;
  }
  return end;
}

/// Inline spans for plain chat text with tappable bare URLs. Built for
/// [SelectableText.rich], whose span recognizers keep working: a quick tap
/// on a link opens it, a long-press selects text instead.
List<InlineSpan> linkSpans(String text, TextStyle style) {
  final spans = <InlineSpan>[];
  var i = 0;
  for (final m in _urlRe.allMatches(text)) {
    final end = _linkEnd(text, m);
    if (m.start > i) spans.add(TextSpan(text: text.substring(i, m.start)));
    if (end > m.start) {
      final url = text.substring(m.start, end);
      spans.add(TextSpan(
        text: url,
        style: style.copyWith(color: D.accent, decoration: TextDecoration.underline, decorationColor: D.accent),
        recognizer: TapGestureRecognizer()..onTap = () => openExternalUrl(url),
      ));
    }
    i = end;
  }
  if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
  return spans;
}

/// Video file extensions the app can play inline.
const _videoExtensions = {'mp4', 'mov', 'm4v', 'webm', 'mkv', 'avi'};

/// Whether a URL points at a video file (by its path extension, ignoring any
/// query string). Markdown images that point at one (`![alt](...mp4)`) are
/// rendered as a broken image by the markdown widget — the caller plays them
/// with a video card instead.
bool isVideoUrl(String url) {
  final path = url.split('?').first.split('#').first;
  final dot = path.lastIndexOf('.');
  if (dot < 0) return false;
  return _videoExtensions.contains(path.substring(dot + 1).toLowerCase());
}

/// File name (without extension) for saving a markdown image to the gallery.
/// `gal` detects the extension from the bytes, so the name must not carry one.
String galImageName(String source) {
  if (source.startsWith('data:')) return 'hermes-image';
  final path = source.split('?').first.split('#').first;
  var name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  if (name.isEmpty) return 'hermes-image';
  return name;
}

/// Whether a markdown image source is a path on the server's disk
/// (`/home/ubuntu/...` or `file:///...`), not a URL the phone can fetch. The
/// agent sometimes embeds such a path directly; the phone has no such file,
/// so the caller fetches it through the gateway's file download instead.
bool isServerPath(String url) => url.startsWith('/') || url.startsWith('file://');

/// The server-side path for an [isServerPath] source.
String serverPathOf(String url) =>
    url.startsWith('file://') ? url.substring('file://'.length) : url;

/// Wrap bare http(s) URLs in prose into markdown links before rendering.
///
/// GptMarkdown autolinks bare URLs itself, but its valid-domain check rejects
/// hosts with a port — `http://192.168.0.181:8090/...` fails because the
/// `:8090` lands in the last domain segment — so LAN URLs render as plain,
/// untappable text. Rewriting them to `[url](url)` makes them tappable.
/// Code spans and fenced blocks are left alone, and URLs that are already a
/// link/image destination or an angle autolink are not wrapped twice.
String linkifyBareUrls(String text) {
  final codeRe = RegExp(r'```[\s\S]*?```|`[^`\n]+`');
  final out = StringBuffer();
  var i = 0;
  for (final m in codeRe.allMatches(text)) {
    out.write(_linkifyProse(text.substring(i, m.start)));
    // A code span holding exactly one bare URL is a download link the
    // agents habitually wrap in backticks — turn it into a real link so it
    // taps through to the in-app downloader. Multi-line or fenced blocks
    // (which may hold several URLs) stay code.
    final span = m[0]!;
    final inner = span.startsWith('```') ? '' : span.replaceAll('`', '').trim();
    if (inner.isNotEmpty &&
        RegExp(r'^https?://\S+\.apk$').hasMatch(inner) &&
        !inner.contains(RegExp(r'[\s()\[\]]'))) {
      out.write('[$inner]($inner)');
    } else {
      out.write(span);
    }
    i = m.end;
  }
  out.write(_linkifyProse(text.substring(i)));
  return out.toString();
}

String _linkifyProse(String text) {
  final out = StringBuffer();
  var i = 0;
  for (final m in _urlRe.allMatches(text)) {
    final end = _linkEnd(text, m);
    if (end <= m.start) continue;
    final before = text.substring(0, m.start);
    if (before.endsWith('](') || before.endsWith('<')) continue;
    out.write(text.substring(i, m.start));
    final url = text.substring(m.start, end);
    out.write('[$url]($url)');
    i = end;
  }
  out.write(text.substring(i));
  return out.toString();
}

/// Split `MEDIA:<path>` attachments out of an assistant reply.
///
/// `MEDIA:` arrives bare on its own line (the desktop form) or wrapped in
/// a markdown image `![alt](MEDIA:<path>)` (how agents often write it).
/// A bare `(\S[^\n]*)` capture swallows the markdown's closing `)`, so the
/// download 404s on `...png)` and the card shows the `)`. Parse the
/// markdown form first (it owns its `)`), then the bare form — dropping a
/// stray trailing `)` there too — and strip both from the body, so no
/// broken image placeholder is left behind.
(String, List<String>) splitMedia(String text) {
  final media = <String>[];
  var body = text.replaceAllMapped(
    RegExp(r'!\[[^\]\n]*\]\(MEDIA:\s*([^)\s]+)\)'),
    (m) {
      media.add(m[1]!);
      return '';
    },
  );
  media.addAll(RegExp(r'MEDIA:\s*(\S[^\n]*)')
      .allMatches(body)
      .map((m) => m[1]!.trim().replaceAll(RegExp(r'\)+$'), '')));
  body = body.replaceAll(RegExp(r'^[ \t]*MEDIA:[^\n]*\n?', multiLine: true), '').trim();
  return (body, media);
}

/// Selectable text with tappable web links. Long-press selects text (native
/// selection handles + copy menu); tapping a link opens the system browser.
class DLinkText extends StatefulWidget {
  const DLinkText(this.text, {super.key, required this.style, this.textDirection, this.maxLines});
  final String text;
  final TextStyle style;
  final TextDirection? textDirection;
  final int? maxLines;

  @override
  State<DLinkText> createState() => _DLinkTextState();
}

class _DLinkTextState extends State<DLinkText> {
  final GlobalKey _textKey = GlobalKey();
  Offset? _downPos;
  DateTime? _downTime;

  void _handlePointerDown(PointerDownEvent e) {
    _downPos = e.position;
    _downTime = DateTime.now();
  }

  void _handlePointerUp(PointerUpEvent e) {
    // A long-press is a selection gesture, not a tap: only a quick,
    // near-stationary pointer-up counts as tapping a link, otherwise
    // long-pressing a link would both select text and open the browser.
    final downPos = _downPos;
    final downTime = _downTime;
    _downPos = null;
    _downTime = null;
    if (downPos == null || downTime == null) return;
    if (DateTime.now().difference(downTime) > const Duration(milliseconds: 450)) return;
    if ((e.position - downPos).distance > 12) return;
    final ro = _textKey.currentContext?.findRenderObject();
    if (ro is! RenderParagraph) return;
    final local = ro.globalToLocal(e.position);
    if (!(Offset.zero & ro.size).contains(local)) return;
    final idx = ro.getPositionForOffset(local).offset;
    if (idx < 0) return;
    for (final m in _urlRe.allMatches(widget.text)) {
      final end = _linkEnd(widget.text, m);
      if (idx >= m.start && idx < end) {
        openExternalUrl(widget.text.substring(m.start, end));
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var i = 0;
    for (final m in _urlRe.allMatches(widget.text)) {
      final end = _linkEnd(widget.text, m);
      if (m.start > i) spans.add(TextSpan(text: widget.text.substring(i, m.start)));
      if (end > m.start) {
        spans.add(TextSpan(
          text: widget.text.substring(m.start, end),
          style: widget.style.copyWith(color: D.accent, decoration: TextDecoration.underline, decorationColor: D.accent),
        ));
      }
      i = end;
    }
    if (i < widget.text.length) spans.add(TextSpan(text: widget.text.substring(i)));
    // SelectionArea keeps long-press select/copy; the raw Listener receives
    // pointer events regardless of the selection gesture arena, so links stay
    // tappable, and the tap/long-press check above keeps a long-press on a
    // link from opening it.
    return SelectionArea(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        child: Text.rich(
          TextSpan(style: widget.style, children: spans),
          key: _textKey,
          textDirection: widget.textDirection,
          maxLines: widget.maxLines,
          overflow: widget.maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

typedef IconCtor = Widget Function({Color? color, double? width, double? height});

Widget ic(IconCtor f, {double size = 18, Color? color, double? w}) =>
    f(color: color ?? D.muted, width: w ?? size, height: w ?? size);

TextStyle txt(double size, {Color? color, FontWeight weight = FontWeight.w400, double height = 1.5}) =>
    TextStyle(color: color ?? D.fg, fontSize: size * fontScale.value, fontWeight: weight, height: height);

/// Liquid press: the control squashes slightly wider than tall on touch and
/// springs back with a small overshoot, like a drop of glass. Transforms
/// only, so it costs nothing on the GPU.
Widget dGlassTap({
  required Widget child,
  required VoidCallback? onTap,
  required ShapeBorder clip,
  Object? shape,
  Hx haptic = Hx.light,
  String label = '',
  double? width,
  double? height,
  double press = 0.95,
}) {
  return DLiquidPress(
    onTap: onTap,
    haptic: haptic,
    label: label,
    clip: clip,
    child: SizedBox(width: width, height: height, child: child),
  );
}

class DLiquidPress extends StatefulWidget {
  const DLiquidPress({
    super.key,
    required this.child,
    required this.onTap,
    this.haptic = Hx.light,
    this.label = '',
    this.clip = const StadiumBorder(),
  });
  final Widget child;
  final VoidCallback? onTap;
  final Hx haptic;
  final String label;
  final ShapeBorder clip;

  @override
  State<DLiquidPress> createState() => _DLiquidPressState();
}

class _DLiquidPressState extends State<DLiquidPress> with SingleTickerProviderStateMixin {
  // Spring: quick squash in, elastic release.
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
    reverseDuration: const Duration(milliseconds: 420),
  );
  late final Animation<double> t = CurvedAnimation(parent: c, curve: Curves.easeOut, reverseCurve: Curves.elasticIn);
  Offset? _down;

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void _release() {
    if (c.status != AnimationStatus.dismissed) c.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget body = AnimatedBuilder(
      animation: t,
      child: widget.child,
      builder: (context, child) {
        final v = t.value;
        return Transform(
          alignment: Alignment.center,
          // Wider and shorter while pressed: the liquid squash.
          transform: Matrix4.diagonal3Values(1 + 0.035 * v, 1 - 0.07 * v, 1),
          child: Opacity(opacity: enabled ? 1 : 0.5, child: child),
        );
      },
    );
    body = Material(
      type: MaterialType.transparency,
      shape: widget.clip,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: widget.clip,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.white.withValues(alpha: 0.06),
        onTapDown: enabled
            ? (d) {
                _down = d.globalPosition;
                c.forward();
              }
            : null,
        onTapCancel: _release,
        onTap: enabled
            ? () {
                _release();
                H.fire(widget.haptic);
                widget.onTap!();
              }
            : null,
        child: body,
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label.isEmpty ? null : widget.label,
      excludeSemantics: widget.label.isNotEmpty,
      child: Listener(onPointerMove: (e) {
        if (_down != null && (e.position - _down!).distance > 18) {
          _down = null;
          _release();
        }
      }, child: body),
    );
  }
}

Object _pill(double h) => h;

/// Sentinel default for [DCard.border]: `null` means no border, this means
/// "the theme's soft border" (resolved at build time so it follows the theme).
const Color _autoBorder = Color(0x00000000);

/// Rounded elevated surface: the one container used by every card-like surface.
class DCard extends StatelessWidget {
  const DCard({
    super.key,
    required this.child,
    this.pad = const EdgeInsets.all(14),
    this.margin = EdgeInsets.zero,
    this.color,
    this.radius = D.rMd,
    this.shadow = const [],
    this.border = _autoBorder,
    this.width,
  });

  final Widget child;
  final EdgeInsets pad;
  final EdgeInsets margin;
  final Color? color;
  final double radius;
  final List<BoxShadow> shadow;
  final Color? border;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      margin: margin,
      padding: pad,
      decoration: BoxDecoration(
        color: color ?? D.surface,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: shadow,
        border: border == null || border == _autoBorder ? (border == null ? null : Border.all(color: D.borderSoft)) : Border.all(color: border!),
      ),
      child: child,
    );
  }
}

/// Pill button: filled accent, outline, or quiet ghost.
class DBtn extends StatelessWidget {
  const DBtn({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.kind = DBtnKind.fill,
    this.dense = false,
    this.haptic,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconCtor? icon;
  final DBtnKind kind;
  final bool dense;
  final Hx? haptic;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final level = GlassScopeInfo.of(context);
    final fg = !enabled
        ? D.faint
        : switch (kind) {
            DBtnKind.fill => D.onAccent,
            DBtnKind.outline => D.fg,
            DBtnKind.ghost => D.muted,
            DBtnKind.danger => D.onAccent,
          };
    final h = dense ? 32.0 : 44.0;
    final hx = haptic ?? (kind == DBtnKind.fill ? Hx.medium : Hx.light);
    final content = Container(
      constraints: BoxConstraints(minHeight: h),
      padding: EdgeInsets.symmetric(horizontal: dense ? 12 : 18, vertical: dense ? 6 : 10),
      child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
        if (icon != null) ic(icon!, size: dense ? 14 : 16, color: fg),
        if (icon != null) const SizedBox(width: 6),
        Flexible(child: Text(label, textDirection: dDirOf(label), textAlign: TextAlign.center, style: txt(dense ? 12.5 : 14, color: fg, weight: FontWeight.w600))),
      ]),
    );
    return LayoutBuilder(builder: (context, box) {
      final w = box.hasTightWidth ? box.maxWidth : null;
      // On the page: the button is its own drop of glass (coral for the
      // primary action, warm smoke for the rest).
      if (level == GlassLevel.none && kind != DBtnKind.ghost) {
        return dGlassTap(
          onTap: onPressed,
          haptic: hx,
          width: w,
          label: label,
          clip: const StadiumBorder(),
          child: DGlassPill(
            width: w,
            body: !enabled
                ? D.surfaceHi
                : switch (kind) {
                    DBtnKind.fill => D.accent,
                    DBtnKind.danger => D.danger,
                    _ => D.surfaceHi,
                  },
            tint: kind == DBtnKind.fill || kind == DBtnKind.danger ? 0.96 : 0.8,
            child: content,
          ),
        );
      }
      // On a glass surface: an inset glass pill with liquid press physics.
      return dGlassTap(
        onTap: onPressed,
        haptic: hx,
        width: w,
        label: label,
        clip: const StadiumBorder(),
        child: kind == DBtnKind.ghost
            ? SizedBox(width: w, child: content)
            : DGlassPill(
                width: w,
                inset: true,
                ghost: !enabled,
                body: switch (kind) {
                  DBtnKind.fill => D.accent,
                  DBtnKind.danger => D.danger,
                  _ => D.surfaceTop,
                },
                tint: kind == DBtnKind.outline ? 0.5 : 0.96,
                child: content,
              ),
      );
    });
  }
}

enum DBtnKind { fill, outline, ghost, danger }

/// Round icon button: quiet by default, accent-tinted with a soft glow.
class DIconBtn extends StatelessWidget {
  const DIconBtn({
    super.key,
    required this.icon,
    this.onPressed,
    this.primary = false,
    this.active = false,
    this.size = 40,
    this.tint,
    this.tooltip,
    this.haptic,
  });

  final IconCtor icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool active;
  final double size;
  final Color? tint;
  final String? tooltip;
  final Hx? haptic;

  @override
  Widget build(BuildContext context) {
    final level = GlassScopeInfo.of(context);
    final enabled = onPressed != null;
    final fg = primary ? D.onAccent : (active ? D.accent : (tint ?? D.fg));
    final hx = haptic ?? (primary ? Hx.medium : Hx.light);
    final glyph = Center(
      child: DSwap(
        id: '${icon.hashCode}-$enabled',
        child: ic(icon, size: size * 0.45, color: enabled ? fg : D.faint),
      ),
    );
    final label = tooltip ?? '';
    Widget b;
    if (level != GlassLevel.none) {
      // On a glass surface (composer, sheet, dialog): an inset glass drop,
      // same lens and rim as every glass control, no shadow of its own.
      // Disabled reads as an empty rim instead of a grey hole.
      b = dGlassTap(
        onTap: onPressed,
        haptic: hx,
        width: size,
        height: size,
        label: label,
        clip: const CircleBorder(),
        child: DGlassPill(
          width: size,
          height: size,
          radius: size / 2,
          inset: true,
          ghost: !enabled,
          body: primary
              ? (active ? D.danger : D.accent)
              : (active ? D.accentWash : D.surfaceTop),
          tint: primary ? 0.96 : (active ? 0.9 : 0.5),
          child: glyph,
        ),
      );
    } else {
      // Floating on the page: its own small glass drop.
      b = dGlassTap(
        onTap: onPressed,
        haptic: hx,
        width: size,
        height: size,
        label: label,
        clip: const CircleBorder(),
        child: DGlassPill(
          width: size,
          height: size,
          radius: size / 2,
          body: primary ? (active ? D.danger : D.accent) : (active ? D.accentWash : D.surfaceHi),
          tint: primary ? 0.96 : 0.8,
          child: glyph,
        ),
      );
    }
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

/// Labelled chip: the model picker and thinking level both use it.
class DChip extends StatelessWidget {
  const DChip({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.active = false,
    this.trailing,
    this.ltr = false,
  });

  final String label;
  final IconCtor? icon;
  final VoidCallback? onTap;
  final bool active;
  final IconCtor? trailing;
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    return dGlassTap(
      onTap: onTap,
      haptic: Hx.select,
      shape: _pill(32),
      clip: const StadiumBorder(),
      child: AnimatedContainer(
        duration: D.tIn,
        curve: D.ease,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? D.accentWash : D.surfaceHi.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(D.rPill),
          border: Border.all(color: active ? D.accentDim.withValues(alpha: 0.6) : D.hairline),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ic(icon!, size: 14, color: active ? D.accent : D.muted),
          if (icon != null) const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: AnimatedSize(
              duration: D.tIn,
              curve: D.ease,
              alignment: AlignmentDirectional.centerStart,
              child: DTextSwap(
                label,
                textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
                style: txt(12.5, color: D.fg, weight: FontWeight.w600),
              ),
            ),
          ),
          if (trailing != null) const SizedBox(width: 4),
          if (trailing != null) ic(trailing!, size: 13, color: D.muted),
        ]),
      ),
    );
  }
}

/// Text field surface: rounded, soft-shadowed, no harsh border.
class DInput extends StatelessWidget {
  const DInput({
    super.key,
    required this.child,
    this.pad = const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
  });

  final Widget child;
  final EdgeInsets pad;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: pad,
      constraints: const BoxConstraints(minHeight: 44),
      alignment: AlignmentDirectional.centerStart,
      decoration: BoxDecoration(
        color: D.bg.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(D.rMd),
        border: Border.all(color: D.hairline),
      ),
      child: child,
    );
  }
}

/// Section header inside the sidebar.
class DSection extends StatelessWidget {
  const DSection(this.title, {super.key, this.trailing, this.dense = false});

  final String title;
  final Widget? trailing;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: dense ? const EdgeInsets.fromLTRB(12, 10, 12, 3) : const EdgeInsets.fromLTRB(12, 20, 12, 6),
      child: Row(children: [
        Expanded(
          child: Text(title, textDirection: dDirOf(title), style: txt(12, color: D.faint, weight: FontWeight.w600, height: 1.3)),
        ),
        ?trailing,
      ]),
    );
  }
}


enum DNoticeKind { info, success, warning, error }

Color _noticeColor(DNoticeKind kind) => switch (kind) {
  DNoticeKind.success => D.ok,
  DNoticeKind.error => D.danger,
  DNoticeKind.warning => D.accent,
  DNoticeKind.info => D.muted,
};
IconCtor _noticeIcon(DNoticeKind kind) => switch (kind) {
  DNoticeKind.success => tb.CircleCheck.new,
  DNoticeKind.error => tb.AlertCircle.new,
  DNoticeKind.warning => tb.AlertTriangle.new,
  DNoticeKind.info => tb.InfoCircle.new,
};

/// Shared popup: scrollable content, fixed decisions, RTL and large-text safe.
class DDialog extends StatelessWidget {
  const DDialog({super.key, required this.title, required this.body,
    required this.actions, this.kind = DNoticeKind.info});
  final String title;
  final String body;
  final List<Widget> actions;
  final DNoticeKind kind;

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
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Container(
                width: 38, height: 38,
                decoration: BoxDecoration(
                  color: _noticeColor(kind).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Center(child: ic(_noticeIcon(kind), size: 19, color: _noticeColor(kind))),
              ),
              const SizedBox(width: 12),
              Expanded(child: Semantics(namesRoute: true, header: true,
                child: Text(title, textDirection: dDirOf(title), style: txt(17, weight: FontWeight.w700, height: 1.35)))),
              DIconBtn(icon: tb.X.new, size: 36, tooltip: '关闭',
                onPressed: () => Navigator.of(context).maybePop()),
            ]),
            const SizedBox(height: 14),
            Flexible(child: SingleChildScrollView(
              child: DLinkText(body, style: txt(13.5, color: D.muted, height: 1.65), textDirection: dDirOf(body)))),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 20),
              // Stacked, full width, decision first: long Arabic labels never
              // wrap mid-button and there is no left/right ambiguity in RTL.
              for (final (i, a) in actions.reversed.indexed) ...[
                if (i > 0) const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: a),
              ],
            ],
          ]),
        ),
      ),
    );
  }
}

/// Non-blocking feedback, used by copy, uploads, configuration and errors.
class DFeedback {
  /// The current top-of-screen notice. Errors render under the title bar via
  /// [TopNoticeHost] instead of a bottom snackbar that sits over the composer.
  static final ValueNotifier<String?> top = ValueNotifier(null);
  static Timer? _topTimer;
  static int _hosts = 0;

  static void hostMounted() => _hosts++;
  static void hostDisposed() {
    if (_hosts > 0) _hosts--;
  }

  static void showTop(String message) {
    top.value = message;
    _topTimer?.cancel();
    _topTimer = Timer(const Duration(seconds: 9), dismissTop);
  }

  static void dismissTop() {
    _topTimer?.cancel();
    _topTimer = null;
    if (top.value != null) top.value = null;
  }

  static void show(BuildContext context, String message, {DNoticeKind? kind}) {
    final tone = kind ?? (RegExp(r'^(无法|失败|不能)').hasMatch(message)
        ? DNoticeKind.error : RegExp(r'^(已复制|已指引|会话已拉取|生物识别锁)').hasMatch(message) ? DNoticeKind.success : DNoticeKind.info);
    // Errors belong at the top of the screen: a failed request used to drop a
    // stale "未连接到服务器" toast right on top of the input box.
    if (tone == DNoticeKind.error && _hosts > 0) {
      showTop(message);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: D.surfaceTop.withValues(alpha: 0.96),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: D.hairline)),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      duration: Duration(seconds: tone == DNoticeKind.error ? 7 : 3),
      showCloseIcon: tone == DNoticeKind.error, closeIconColor: D.muted,
      content: Semantics(liveRegion: true, child: Row(children: [
        ic(_noticeIcon(tone), size: 18, color: _noticeColor(tone)),
        const SizedBox(width: 10),
        Expanded(child: Text(message, textDirection: dDirOf(message), maxLines: 4, overflow: TextOverflow.ellipsis,
          style: txt(13, height: 1.5))),
      ])),
    ));
  }
}


/// Renders [DFeedback.top] as a glass strip under the page bar. Mount one on
/// every full-screen page so error notices never cover the composer.
class TopNoticeHost extends StatefulWidget {
  const TopNoticeHost({super.key});
  @override
  State<TopNoticeHost> createState() => _TopNoticeHostState();
}

class _TopNoticeHostState extends State<TopNoticeHost> {
  @override
  void initState() {
    super.initState();
    DFeedback.hostMounted();
  }

  @override
  void dispose() {
    DFeedback.hostDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: DFeedback.top,
      builder: (context, msg, _) => DReveal(
        show: msg != null,
        alignment: Alignment.topCenter,
        child: msg == null
            ? const SizedBox.shrink()
            : DGlass(
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                pad: const EdgeInsetsDirectional.fromSTEB(12, 8, 6, 8),
                radius: D.rLg,
                tint: G.panelTint,
                child: Row(children: [
                  ic(tb.AlertTriangle.new, size: 16, color: D.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(msg, textDirection: dDirOf(msg), maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: txt(12.5, height: 1.45)),
                  ),
                  DIconBtn(icon: tb.X.new, size: 28, tooltip: '关闭', onPressed: DFeedback.dismissTop),
                ]),
              ),
      ),
    );
  }
}

/// Show/hide a surface with a height tween plus fade, lift and slight scale,
/// anchored to its bottom edge (menus and chips grow out of the composer).
class DReveal extends StatelessWidget {
  const DReveal({super.key, required this.show, required this.child, this.alignment = Alignment.bottomCenter});

  final bool show;
  final Widget child;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: show ? D.tIn : D.tOut,
      reverseDuration: D.tOut,
      curve: show ? D.ease : D.easeIn,
      alignment: alignment,
      child: AnimatedSwitcher(
        duration: D.tIn,
        reverseDuration: D.tOut,
        switchInCurve: D.ease,
        switchOutCurve: D.easeIn,
        // Glass cannot be faded (its backdrop pass renders fully or not at
        // all), so surfaces materialize: they settle in from slightly
        // oversized while the content sharpens, and dissolve on the way out.
        transitionBuilder: (w, a) => SlideTransition(
          position: Tween(begin: const Offset(0, 0.05), end: Offset.zero).animate(a),
          child: dMaterialize(a, w, alignment: alignment, scaleFrom: 1.03),
        ),
        child: show ? KeyedSubtree(key: const ValueKey('on'), child: child) : const SizedBox(key: ValueKey('off'), width: double.infinity),
      ),
    );
  }
}


/// Press feedback: shrinks quickly on touch, springs back on release.
class DPress extends StatefulWidget {
  const DPress({super.key, required this.child, this.onTap, this.scale = 0.94, this.haptic = Hx.light});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final Hx haptic;
  @override
  State<DPress> createState() => _DPressState();
}

class _DPressState extends State<DPress> {
  bool down = false;
  Offset? _at;

  void _set(bool v) {
    if (widget.onTap == null || down == v) return;
    setState(() => down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        _at = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        if (_at != null && (e.position - _at!).distance > 18) {
          _at = null;
          _set(false);
        }
      },
      onPointerUp: (e) {
        if (_at != null && widget.onTap != null) H.fire(widget.haptic);
        _at = null;
        _set(false);
      },
      onPointerCancel: (_) {
        _at = null;
        _set(false);
      },
      child: AnimatedScale(
        scale: down ? widget.scale : 1,
        duration: down ? D.tPress : D.tRelease,
        curve: down ? Curves.easeOut : D.spring,
        child: widget.child,
      ),
    );
  }
}

/// Swap between two widgets in the same slot: cross-fade + scale + slight turn.
class DSwap extends StatelessWidget {
  const DSwap({super.key, required this.child, required this.id, this.turn = true});
  final Widget child;
  final Object id;
  final bool turn;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: D.tIn,
      reverseDuration: D.tOut,
      switchInCurve: D.ease,
      switchOutCurve: D.easeIn,
      transitionBuilder: (w, a) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 0.6, end: 1.0).animate(a),
          child: turn ? RotationTransition(turns: Tween(begin: -0.12, end: 0.0).animate(a), child: w) : w,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(id), child: child),
    );
  }
}

/// Text that changes in place: old value drops out, new one rises in.
class DTextSwap extends StatelessWidget {
  const DTextSwap(this.text, {super.key, required this.style, this.textDirection, this.maxLines = 1});
  final String text;
  final TextStyle style;
  final TextDirection? textDirection;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: D.tIn,
      reverseDuration: D.tOut,
      switchInCurve: D.ease,
      switchOutCurve: D.easeIn,
      layoutBuilder: (cur, prev) => Stack(alignment: AlignmentDirectional.centerStart, children: [...prev, ?cur]),
      transitionBuilder: (w, a) {
        final entering = w.key == ValueKey(text);
        return FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: Offset(0, entering ? 0.45 : -0.45), end: Offset.zero).animate(a),
            child: w,
          ),
        );
      },
      child: Text(text,
          key: ValueKey(text),
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          textDirection: textDirection,
          style: style),
    );
  }
}

/// Collapsible body: height tween + fade, smooth open, quicker close.
class DCollapse extends StatelessWidget {
  const DCollapse({super.key, required this.open, required this.child});
  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: open ? D.tIn : D.tOut,
      curve: open ? D.ease : D.easeIn,
      alignment: Alignment.topCenter,
      child: AnimatedOpacity(
        opacity: open ? 1 : 0,
        duration: open ? D.tIn : D.tOut,
        curve: open ? D.ease : D.easeIn,
        child: open ? child : const SizedBox(width: double.infinity),
      ),
    );
  }
}

/// Fenced code in an answer: a header with the language and a copy action,
/// then the code, always LTR and horizontally scrollable so long lines never
/// wrap mid-token.
class DCodeBlock extends StatelessWidget {
  const DCodeBlock({super.key, required this.language, required this.code, required this.onCopy});
  final String language;
  final String code;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final lang = language.trim().isEmpty ? 'code' : language.trim();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        // Deep ink in dark mode; a raised paper tone in light mode so the
        // dark code text stays readable instead of black-on-black.
        color: themeLight.value ? D.surfaceHi : const Color(0xFF100E0D),
        borderRadius: BorderRadius.circular(D.rMd),
        border: Border.all(color: D.borderSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 4, 2),
            decoration: BoxDecoration(
              color: D.surface,
              border: Border(bottom: BorderSide(color: D.borderSoft)),
            ),
            child: Row(children: [
              Expanded(child: Text(lang, textDirection: dDirOf(lang), style: txt(11.5, color: D.faint, weight: FontWeight.w600, height: 1.2))),
              Tooltip(
                message: '复制',
                child: DPress(
                  onTap: onCopy,
                  haptic: Hx.select,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onCopy,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        ic(tb.Copy.new, size: 14, color: D.muted),
                        const SizedBox(width: 5),
                        Text('复制', textDirection: TextDirection.ltr, style: txt(11.5, color: D.muted, weight: FontWeight.w500, height: 1.2)),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: SelectableText(
              code.trimRight(),
              style: txt(12.5, color: D.fg, height: 1.55).copyWith(fontFamily: 'monospace'),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Segmented control whose highlight pill slides between options.
class DSegmented extends StatelessWidget {
  const DSegmented({super.key, required this.options, required this.labels, required this.value, required this.onChanged});
  final List<String> options;
  final List<String> labels;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final idx = options.indexOf(value);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        height: 42,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: D.bg.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(D.rPill),
          border: Border.all(color: D.hairline),
        ),
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth / options.length;
          return Stack(children: [
            // The glass drop slides between levels with a liquid overshoot.
            AnimatedPositioned(
              duration: const Duration(milliseconds: 380),
              curve: D.spring,
              left: (idx < 0 ? 0 : idx) * w,
              top: 0,
              bottom: 0,
              width: w,
              child: AnimatedOpacity(
                opacity: idx < 0 ? 0 : 1,
                duration: D.tIn,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: DGlassPill(body: D.surfaceTop, tint: 0.9, child: const SizedBox.expand()),
                ),
              ),
            ),
            Row(children: [
              for (var i = 0; i < options.length; i++)
                Expanded(
                  child: DLiquidPress(
                    onTap: () => onChanged(options[i]),
                    haptic: Hx.select,
                    label: labels[i],
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        // Never clip or wrap a level name: shrink it to fit.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: AnimatedDefaultTextStyle(
                            duration: D.tIn,
                            curve: D.ease,
                            style: txt(12.5,
                                color: i == idx ? D.fg : D.muted,
                                weight: i == idx ? FontWeight.w700 : FontWeight.w500),
                            child: Text(labels[i], textDirection: dDirOf(labels[i]), maxLines: 1, softWrap: false),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ]);
        }),
      ),
    );
  }
}

/// Live background work for the open session, shown above the composer:
/// `terminal(background=true)` processes, delegated subagents and `/background`
/// side agents. Collapsed to a one-line summary until the user opens it, so a
/// long job stays visible without stealing the transcript.
/// One line of agent work inside the transcript: a tool call, a thinking block
/// or a background job. Leading icon, label, quiet detail, trailing state.
/// Tapping expands the body when there is one; the row never becomes a card.
class DStepRow extends StatelessWidget {
  const DStepRow({
    super.key,
    required this.icon,
    required this.label,
    this.detail = '',
    this.trailing,
    this.open = false,
    this.onTap,
    this.body,
    this.tone,
    this.labelDirection,
  });

  final IconCtor icon;
  final String label;
  final String detail;
  final Widget? trailing;
  final bool open;
  final VoidCallback? onTap;
  final Widget? body;
  final Color? tone;
  final TextDirection? labelDirection;

  @override
  Widget build(BuildContext context) {
    final tone = this.tone ?? D.muted;
    final expandable = body != null && onTap != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(D.rSm),
        child: InkWell(
          borderRadius: BorderRadius.circular(D.rSm),
          onTap: onTap == null
              ? null
              : () {
                  H.fire(Hx.select);
                  onTap!();
                },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              child: Row(children: [
                ic(icon, size: 15, color: tone),
                const SizedBox(width: 9),
                Flexible(
                  flex: 0,
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: labelDirection ?? dDirOf(label),
                      style: txt(12.5, color: D.fg, weight: FontWeight.w500)),
                ),
                if (detail.isNotEmpty) const SizedBox(width: 8),
                Expanded(
                  child: detail.isEmpty
                      ? const SizedBox.shrink()
                      : Text(detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: dDirOf(detail),
                          style: txt(12, color: D.muted)),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                if (expandable) ...[
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: open ? D.tIn : D.tOut,
                    curve: open ? D.ease : D.easeIn,
                    child: ic(tb.ChevronDown.new, size: 14),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
      if (body != null)
        DCollapse(
          open: open,
          child: Container(
            margin: const EdgeInsetsDirectional.only(start: 9, top: 2, bottom: 6),
            padding: const EdgeInsetsDirectional.only(start: 14),
            decoration: BoxDecoration(
              border: BorderDirectional(start: BorderSide(color: D.rail, width: 1)),
            ),
            child: body,
          ),
        ),
    ]);
  }
}

/// Seconds since [from], refreshed every second while mounted: the live
/// counter on a running step.
class DElapsed extends StatefulWidget {
  const DElapsed({super.key, required this.from, this.style});
  final DateTime from;
  final TextStyle? style;
  @override
  State<DElapsed> createState() => _DElapsedState();
}

class _DElapsedState extends State<DElapsed> {
  Timer? t;
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = DateTime.now().difference(widget.from).inSeconds;
    return Text(dSeconds(s), textDirection: TextDirection.ltr, style: widget.style ?? txt(11, color: D.muted));
  }
}

/// Compact duration, always Latin digits: 8秒、1分04秒。
String dSeconds(num s) {
  final n = s.round();
  if (n < 60) return '$n秒';
  return '${n ~/ 60}分${(n % 60).toString().padLeft(2, '0')}秒';
}

/// Quiet row of icon actions under an assistant reply (copy, and more later).
/// One reply-level action: icon, accessible label, tap handler, and whether
/// it is currently selected (e.g. a tapped "赞").
class DAction {
  const DAction(this.icon, this.label, this.onTap, {this.active = false});
  final IconCtor icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
}

class DActionRow extends StatelessWidget {
  const DActionRow({super.key, required this.actions, this.textDirection});
  final List<DAction> actions;
  /// Follows the reply it belongs to, so the actions sit under the text's
  /// starting edge (left for an English answer, right for Arabic).
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final row = Transform.translate(
      offset: const Offset(0, -6),
      child: Row(children: [
        for (final a in actions)
          Tooltip(
            message: a.label,
            child: dGlassTap(
              onTap: a.onTap,
              label: a.label,
              width: 40,
              height: 40,
              clip: const CircleBorder(),
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(child: ic(a.icon, size: 16, color: a.active ? D.accent : D.faint)),
              ),
            ),
          ),
      ]),
    );
    return textDirection == null ? row : Directionality(textDirection: textDirection!, child: row);
  }
}

/// Standard bottom sheet chrome: transparent barrier, rounded glass panel,
/// keyboard-aware. Callers pass the panel itself (see [DGlass]).
Future<T?> showDSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 300),
        reverseDuration: Duration(milliseconds: 180),
        curve: Cubic(0.2, 1.1, 0.3, 1),
        reverseCurve: D.easeIn,
      ),
      builder: builder,
    );

/// Short model name for chips and rows: drops the vendor prefix and a trailing
/// date stamp. The full identifier stays visible in the picker's second line.
String dModelShort(String id) {
  var s = id.contains('/') ? id.split('/').last : id;
  s = s.replaceFirst(RegExp(r'[-_]?(20\d{6}|\d{6,8})$'), '');
  return s.isEmpty ? id : s;
}

/// The one composer control for the model and its Thinking level:
/// "deepseek-v4-1-flash · Max". English, LTR, opens the model sheet.
class DModelChip extends StatelessWidget {
  const DModelChip({super.key, required this.model, required this.effort, this.onTap});
  final String model;
  final String effort;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final name = model.isEmpty ? '模型' : dModelShort(model);
    return dGlassTap(
      onTap: onTap,
      haptic: Hx.select,
      shape: _pill(40),
      clip: const StadiumBorder(),
      child: DGlassPill(
        inset: true,
        body: D.surfaceTop,
        tint: 0.5,
        child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Directionality(
              textDirection: TextDirection.ltr,
              // Wide: one line "name · level". Narrow (most phones once attach,
              // commands, voice and send take their share): name over level.
              // Very narrow (steer controls showing, large text): level only.
              child: LayoutBuilder(builder: (context, box) {
                final brain = ic(tb.Brain.new, size: 13, color: effort == 'Default' ? D.muted : D.accent);
                final level = Text(effort, textDirection: dDirOf(effort),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: txt(12.5, color: D.muted, weight: FontWeight.w500, height: 1.2));
                if (box.maxWidth >= 230) {
                  return Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(name, textDirection: dDirOf(name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: txt(12.5, weight: FontWeight.w600, height: 1.2)),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text('·', textDirection: TextDirection.ltr, style: txt(12.5, color: D.muted, height: 1.2)),
                    ),
                    brain,
                    const SizedBox(width: 4),
                    level,
                    const SizedBox(width: 2),
                    ic(tb.ChevronDown.new, size: 13),
                  ]);
                }
                if (box.maxWidth >= 96) {
                  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, textDirection: dDirOf(name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: txt(12, weight: FontWeight.w600, height: 1.15)),
                    const SizedBox(height: 1),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      ic(tb.Brain.new, size: 11, color: effort == 'Default' ? D.muted : D.accent),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(effort, textDirection: dDirOf(effort),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: txt(10.5, color: D.muted, weight: FontWeight.w500, height: 1.15)),
                      ),
                    ]),
                  ]);
                }
                return Row(mainAxisSize: MainAxisSize.min, children: [
                  brain,
                  const SizedBox(width: 4),
                  Flexible(child: level),
                ]);
              }),
            ),
          ),
      ),
    );
  }
}

/// Suggestion chip on the empty state: tapping fills the composer, never sends.
class DSuggestion extends StatelessWidget {
  const DSuggestion({super.key, required this.icon, required this.label, required this.onTap});
  final IconCtor icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Floats on the empty page: each suggestion is its own drop of glass.
    return dGlassTap(
      onTap: onTap,
      haptic: Hx.select,
      label: label,
      clip: RoundedRectangleBorder(borderRadius: BorderRadius.circular(D.rLg)),
      child: DGlassPill(
        radius: D.rLg,
        tint: 0.62,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            ic(icon, size: 16, color: D.accent),
            const SizedBox(width: 10),
            Flexible(child: Text(label, textDirection: dDirOf(label), style: txt(13.5, height: 1.35))),
          ]),
        ),
      ),
    );
  }
}

class BackgroundStrip extends StatefulWidget {
  const BackgroundStrip({
    super.key,
    required this.items,
    required this.onStop,
    required this.onDismiss,
  });

  final List<BackgroundActivity> items;
  final Future<void> Function(String id) onStop;
  final void Function(String id) onDismiss;

  @override
  State<BackgroundStrip> createState() => _BackgroundStripState();
}

class _BackgroundStripState extends State<BackgroundStrip> {
  bool open = false;
  final detail = <String>{};

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final live = items.where((i) => i.running).length;
    return DGlass(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      radius: D.rLg,
      tint: G.cardTint,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        DPress(
          scale: 0.985,
          child: InkWell(
            borderRadius: BorderRadius.circular(D.rLg),
            onTap: () => setState(() => open = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(children: [
              if (live > 0)
                const _Pulse()
              else
                ic(tb.ActivityHeartbeat.new, size: 15, color: D.ok),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '后台活动 (${items.length})', textDirection: dDirOf('后台活动 (${items.length})'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txt(12.5, weight: FontWeight.w600),
                ),
              ),
              if (live > 0)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: Text('$live 运行中', textDirection: dDirOf('$live 运行中'), style: txt(11.5, color: D.accent)),
                )
              else if (items.any((i) => i.state == BackgroundState.failed))
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: Text('失败', textDirection: TextDirection.ltr, style: txt(11.5, color: D.danger)),
                ),
              const SizedBox(width: 4),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: D.tIn,
                  curve: D.ease,
                  child: ic(tb.ChevronDown.new, size: 16),
                ),
              ]),
            ),
          ),
        ),
        DCollapse(
          open: open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // A long list scrolls inside a bounded area so the strip's header
              // (the collapse toggle) never scrolls off the top of the screen.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
                child: SingleChildScrollView(
                  child: Column(children: [
                    for (final item in items)
                      _BackgroundRow(
                        item: item,
                        open: detail.contains(item.id),
                        onToggle: () => setState(
                          () => detail.contains(item.id) ? detail.remove(item.id) : detail.add(item.id),
                        ),
                        onStop: () => widget.onStop(item.id),
                        onDismiss: () => widget.onDismiss(item.id),
                      ),
                  ]),
                ),
              ),
              // An always-visible way out, however long the list is.
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  key: const ValueKey('background-collapse'),
                  onPressed: () => setState(() => open = false),
                  icon: ic(tb.ChevronUp.new, size: 15, color: D.muted),
                  label: Text('收起', textDirection: dDirOf('收起'), style: txt(12.5, color: D.muted)),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(88, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _BackgroundRow extends StatelessWidget {
  const _BackgroundRow({
    required this.item,
    required this.open,
    required this.onToggle,
    required this.onStop,
    required this.onDismiss,
  });

  final BackgroundActivity item;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback onStop;
  final VoidCallback onDismiss;

  String get _status => switch (item.state) {
        BackgroundState.running => item.kind == 'subagent' ? '正在工作' : '运行中',
        BackgroundState.done => '完成',
        BackgroundState.failed => item.exitCode == null ? '失败' : '失败 (代码 ${item.exitCode})',
      };

  Color get _tone => switch (item.state) {
        BackgroundState.running => D.accent,
        BackgroundState.done => D.ok,
        BackgroundState.failed => D.danger,
      };

  IconCtor get _icon => switch (item.kind) {
        'subagent' => tb.BinaryTree.new,
        'agent' => tb.Robot.new,
        _ => tb.Terminal2.new,
      };

  /// Leading state glyph: spinner while running, check when done, x on failure.
  Widget get _glyph => switch (item.state) {
        BackgroundState.running => RepaintBoundary(child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: D.accent))),
        BackgroundState.done => ic(tb.CircleCheck.new, size: 16, color: D.ok),
        BackgroundState.failed => ic(tb.CircleX.new, size: 16, color: D.danger),
      };

  String get _meta => [
        _status,
        if (item.subtitle.isNotEmpty && item.running) item.subtitle,
        if (item.model != null && item.model!.isNotEmpty) item.model!,
        if (item.toolCount != null && item.toolCount! > 0) '工具：${item.toolCount}',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final hasDetail = item.detail.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Container(
        decoration: BoxDecoration(
          color: D.surfaceHi.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(D.rSm),
        ),
        child: Column(children: [
          DPress(
            scale: 0.99,
            child: InkWell(
              borderRadius: BorderRadius.circular(D.rSm),
              onTap: hasDetail ? onToggle : null,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 6, 8),
              child: Row(children: [
                SizedBox(width: 18, child: Center(child: _glyph)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: dDirOf(item.title),
                      style: txt(12.5, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Row(children: [
                      ic(_icon, size: 12, color: _tone),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          _meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: dDirOf(_meta),
                          style: txt(11, color: item.state == BackgroundState.failed ? D.danger : D.muted),
                        ),
                      ),
                    ]),
                  ]),
                ),
                const SizedBox(width: 6),
                if (item.running)
                  DIconBtn(
                    icon: tb.PlayerStop.new,
                    size: 36,
                    tooltip: '停止',
                    tint: D.danger,
                    onPressed: onStop,
                  )
                else
                  DIconBtn(
                    icon: tb.X.new,
                    size: 36,
                    tooltip: '关闭',
                    onPressed: onDismiss,
                  ),
                ]),
              ),
            ),
          ),
          DCollapse(
            open: open && hasDetail,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: D.bg.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(D.rSm),
                  border: Border.all(color: D.borderSoft),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    item.detail.trim(),
                    textDirection: dDirOf(item.detail),
                    style: txt(11.5, color: D.muted, height: 1.4),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Small breathing dot: a running background job still reads as alive when the
/// transcript itself is idle.
class _Pulse extends StatefulWidget {
  const _Pulse();

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(child: FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(CurvedAnimation(parent: c, curve: Curves.easeInOut)),
      child: Container(
        width: 9,
        height: 9,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: D.accent, shape: BoxShape.circle),
      ),
    ));
  }
}

Future<T?> showDDialog<T>(BuildContext context, WidgetBuilder builder) => showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'close',
      barrierColor: Colors.black.withValues(alpha: 0.42),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (c, _, _) => builder(c),
      // The dialog materializes like iOS 26 glass: it settles in from slightly
      // oversized and dissolves on exit.
      transitionBuilder: (c, a, _, child) =>
          dMaterialize(CurvedAnimation(parent: a, curve: D.ease, reverseCurve: D.easeIn), child, scaleFrom: 1.06),
    );
