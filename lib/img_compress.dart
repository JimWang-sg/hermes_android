import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Longest side kept when a picked photo is shrunk before upload.
const compressMaxSide = 1600;
const compressQuality = 82;

/// Photos below this are sent as picked: re-encoding would not save much.
const compressMinBytes = 400 * 1024;

/// Shrinks a picked image before upload: camera shots are resized to
/// [compressMaxSide] on the long side and re-encoded (JPEG for photos, PNG when
/// the source is a PNG so transparency survives). Returns null when the bytes
/// are not an image, are small already, or re-encoding would not help.
Future<Uint8List?> compressImageBytes(Uint8List bytes) async {
  if (bytes.length < compressMinBytes) return null;
  try {
    final out = await compute(_compressSync, bytes);
    if (out == null) return null;
    return out.length < bytes.length ? out : null;
  } catch (_) {
    return null;
  }
}

Uint8List? _compressSync(Uint8List bytes) {
  final isPng = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var out = decoded;
  final long = decoded.width > decoded.height ? decoded.width : decoded.height;
  if (long > compressMaxSide) {
    out = decoded.width >= decoded.height
        ? img.copyResize(decoded, width: compressMaxSide, interpolation: img.Interpolation.average)
        : img.copyResize(decoded, height: compressMaxSide, interpolation: img.Interpolation.average);
  }
  return isPng ? img.encodePng(out) : img.encodeJpg(out, quality: compressQuality);
}
