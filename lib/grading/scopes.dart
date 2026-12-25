import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A small copy of the frame on screen, as RGBA bytes.
class ScopePixels {
  const ScopePixels(this.width, this.height, this.bytes);
  final int width;
  final int height;
  final Uint8List bytes;
}

enum Scope {
  histogram('Histogram'),
  waveform('Waveform'),
  parade('Parade'),
  vectorscope('Vectorscope');

  const Scope(this.label);
  final String label;
}

const scopeWidth = 256;
const scopeHeight = 128;

/// Draws [scope] as [scopeWidth] by [scopeHeight] RGBA bytes.
Uint8List scopeImage(Scope scope, ScopePixels p) {
  const w = scopeWidth;
  const h = scopeHeight;
  final counts = Float32List(w * h * 3);
  final columns = Float32List(w * 3);
  void add(int x, int y, int channel) {
    if (x >= 0 && x < w && y >= 0 && y < h) counts[(y * w + x) * 3 + channel]++;
  }

  int row(num level) => h - 1 - (level * (h - 1) / 255).round();
  for (var i = 0; i < p.width * p.height; i++) {
    final r = p.bytes[i * 4];
    final g = p.bytes[i * 4 + 1];
    final b = p.bytes[i * 4 + 2];
    final across = (i % p.width) / p.width;
    final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    switch (scope) {
      case Scope.histogram:
        columns[r * 3]++;
        columns[g * 3 + 1]++;
        columns[b * 3 + 2]++;
      case Scope.waveform:
        for (var c = 0; c < 3; c++) {
          add((across * w).floor(), row(luma), c);
        }
      case Scope.parade:
        for (final (c, v) in [r, g, b].indexed) {
          add(((c + across) * w / 3).floor(), row(v), c);
        }
      case Scope.vectorscope:
        // Blue difference to the right, red difference up.
        final x = w / 2 + (b - luma) / 1.8556 / 255 * (h - 1);
        final y = h / 2 - (r - luma) / 1.5748 / 255 * (h - 1);
        for (var c = 0; c < 3; c++) {
          add(x.round(), y.round(), c);
        }
    }
  }
  if (scope == Scope.histogram) {
    // Clipped black and white would dwarf everything else.
    var peak = 1.0;
    for (var i = 3; i < (w - 1) * 3; i++) {
      peak = max(peak, columns[i]);
    }
    for (var x = 0; x < w; x++) {
      for (var c = 0; c < 3; c++) {
        final top = min(h, (columns[x * 3 + c] / peak * h).ceil());
        for (var y = h - top; y < h; y++) {
          counts[(y * w + x) * 3 + c] = double.infinity;
        }
      }
    }
  }
  // Rare values must stay visible next to common ones.
  final full = p.width * p.height / 900;
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    for (var c = 0; c < 3; c++) {
      final n = counts[i * 3 + c];
      out[i * 4 + c] = n == 0
          ? 0
          : n.isInfinite
          ? 200
          : (60 + 195 * min(1, n / full)).round();
    }
    out[i * 4 + 3] = 210;
  }
  return out;
}

/// Shows a scope of the current frame, refreshed a few times a second.
class ScopeView extends StatefulWidget {
  const ScopeView({super.key, required this.scope, required this.read});
  final Scope scope;
  final Future<ScopePixels?> Function() read;

  @override
  State<ScopeView> createState() => _ScopeViewState();
}

class _ScopeViewState extends State<ScopeView> {
  late final Timer _timer;
  ui.Image? _image;
  Uint8List? _last;
  Scope? _lastScope;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _refresh(),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final pixels = await widget.read();
      if (pixels == null || !mounted) return;
      if (_lastScope == widget.scope && _same(pixels.bytes, _last)) return;
      _last = pixels.bytes;
      _lastScope = widget.scope;
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        scopeImage(widget.scope, pixels),
        scopeWidth,
        scopeHeight,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      final image = await done.future;
      if (!mounted) return image.dispose();
      setState(() {
        _image?.dispose();
        _image = image;
      });
    } finally {
      _busy = false;
    }
  }

  static bool _same(Uint8List a, Uint8List? b) {
    if (b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.scope.label,
    child: AspectRatio(
      aspectRatio: scopeWidth / scopeHeight,
      child: RawImage(image: _image, fit: BoxFit.fill),
    ),
  );
}
