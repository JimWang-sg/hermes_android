import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tb;

import '../design.dart';

/// Full-screen QR scanner for gateway invites. Pops with the first decoded
/// string, or null when the user backs out.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _ctl = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture cap) {
    if (_done) return;
    for (final b in cap.barcodes) {
      final raw = b.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;
      _done = true;
      Navigator.of(context).pop(raw.trim());
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        MobileScanner(
          controller: _ctl,
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('无法打开相机：${error.errorCode.message}',
                  textAlign: TextAlign.center, style: txt(14, color: Colors.white70)),
            ),
          ),
        ),
        IgnorePointer(
          child: Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2),
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: Row(children: [
              DIconBtn(
                  icon: tb.ArrowLeft.new,
                  size: 40,
                  tint: Colors.white,
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).maybePop()),
              const SizedBox(width: 8),
              Expanded(child: Text('扫描网关邀请二维码', style: txt(16, color: Colors.white, weight: FontWeight.w600))),
              DIconBtn(
                  icon: tb.Bolt.new, size: 40, tint: Colors.white, tooltip: '手电筒', onPressed: () => _ctl.toggleTorch()),
            ]),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 28, left: 24, right: 24),
              child: Text('把网关的 hermes://pair 邀请二维码放进取景框',
                  textAlign: TextAlign.center, style: txt(12.5, color: Colors.white70)),
            ),
          ),
        ),
      ]),
    );
  }
}
