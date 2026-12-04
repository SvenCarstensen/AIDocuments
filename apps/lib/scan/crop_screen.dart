// Die vier Ecken des Blattes festlegen – vorgeschlagen von der Erkennung, mit dem Finger verschiebbar (mit Lupe).
// Aus dem Viereck wird danach per Trapezkorrektur ein gerades Rechteck.

import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../ui/theme.dart';
import 'perspective.dart';

/// Was der Benutzer festgelegt hat; [next]: gleich die nächste Seite aufnehmen.
typedef CropResult = ({List<Pt> corners, ScanFilter filter, bool next});

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.path,
    required this.width,
    required this.height,
    required this.corners,
    required this.filter,
    this.detected = true,
    this.allowNext = true,
  });
  final String path;
  final int width, height;
  final List<Pt> corners;
  final ScanFilter filter;
  final bool detected, allowNext;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late List<Pt> _corners = [...widget.corners];
  late ScanFilter _filter = widget.filter;
  int? _dragging;
  Offset _dragPoint = Offset.zero;

  bool get _valid => isConvex(_corners);

  Rect _imageRect(Size box) {
    final scale = (box.width / widget.width) < (box.height / widget.height)
        ? box.width / widget.width
        : box.height / widget.height;
    final w = widget.width * scale, h = widget.height * scale;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  Offset _toScreen(Pt p, Rect r) => Offset(r.left + p.x * r.width, r.top + p.y * r.height);

  void _pop(bool next) => Navigator.pop<CropResult>(context, (corners: _corners, filter: _filter, next: next));

  @override
  Widget build(BuildContext context) {
    final filterLabels = {
      ScanFilter.color: t('app.scan.filter.color'),
      ScanFilter.gray: t('app.scan.filter.gray'),
      ScanFilter.document: t('app.scan.filter.document'),
    };
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(t('app.scan.corners')),
        actions: [
          PopupMenuButton<String>(
            iconColor: Colors.white,
            onSelected: (v) => setState(() {
              _corners = v == 'full'
                  ? const [(x: 0.0, y: 0.0), (x: 1.0, y: 0.0), (x: 1.0, y: 1.0), (x: 0.0, y: 1.0)]
                  : [...widget.corners];
            }),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'full', child: Text(t('app.scan.wholeImage'))),
              PopupMenuItem(value: 'reset', child: Text(t('app.scan.resetCorners'))),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              _valid ? (widget.detected ? t('app.scan.cornersHint') : t('app.scan.cornersManual')) : t('app.scan.cornersInvalid'),
              textAlign: TextAlign.center,
              style: TextStyle(color: _valid ? Colors.white70 : context.tones.warn, fontSize: 13),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: LayoutBuilder(builder: (context, constraints) {
                final box = constraints.biggest;
                final rect = _imageRect(box);
                final points = [for (final p in _corners) _toScreen(p, rect)];
                return Stack(clipBehavior: Clip.none, children: [
                  Positioned.fromRect(rect: rect, child: Image.file(File(widget.path), fit: BoxFit.fill, gaplessPlayback: true)),
                  Positioned.fill(
                    child: CustomPaint(painter: _QuadPainter(points, rect, valid: _valid, color: context.colors.primary)),
                  ),
                  for (var i = 0; i < 4; i++)
                    Positioned(
                      left: points[i].dx - 28,
                      top: points[i].dy - 28,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (d) => setState(() {
                          _dragging = i;
                          _dragPoint = points[i];
                        }),
                        onPanUpdate: (d) => setState(() {
                          _dragPoint += d.delta;
                          final x = ((_dragPoint.dx - rect.left) / rect.width).clamp(0.0, 1.0);
                          final y = ((_dragPoint.dy - rect.top) / rect.height).clamp(0.0, 1.0);
                          _corners[i] = (x: x, y: y);
                        }),
                        onPanEnd: (_) => setState(() => _dragging = null),
                        onPanCancel: () => setState(() => _dragging = null),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Center(
                            child: Container(
                              width: _dragging == i ? 14 : 24,
                              height: _dragging == i ? 14 : 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(alpha: _dragging == i ? 0.5 : 0.9),
                                border: Border.all(color: _valid ? context.colors.primary : context.tones.warn, width: 3),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_dragging != null) _magnifier(points[_dragging!], box),
                ]);
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ScanFilter>(
              style: SegmentedButton.styleFrom(
                foregroundColor: Colors.white70,
                selectedForegroundColor: Colors.white,
                selectedBackgroundColor: context.colors.primary,
                side: const BorderSide(color: Colors.white24),
              ),
              showSelectedIcon: false,
              segments: [for (final f in ScanFilter.values) ButtonSegment(value: f, label: Text(filterLabels[f]!))],
              selected: {_filter},
              onSelectionChanged: (v) => setState(() => _filter = v.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: [
              if (widget.allowNext) ...[
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38)),
                    onPressed: _valid ? () => _pop(true) : null,
                    child: Text(t('app.scan.acceptNext'), textAlign: TextAlign.center),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: _valid ? () => _pop(false) : null,
                  child: Text(t('app.scan.accept')),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Lupe über dem Finger, damit die Ecke genau auf die Blattkante passt.
  Widget _magnifier(Offset at, Size box) {
    const size = 110.0, lift = 90.0;
    var center = at - const Offset(0, lift);
    // am oberen Rand unter den Finger ausweichen
    if (center.dy - size / 2 < -20) center = at + const Offset(0, lift);
    return Positioned(
      left: center.dx - size / 2,
      top: center.dy - size / 2,
      child: IgnorePointer(
        child: RawMagnifier(
          size: const Size(size, size),
          magnificationScale: 2.2,
          focalPointOffset: at - center,
          decoration: const MagnifierDecoration(
            shape: CircleBorder(side: BorderSide(color: Colors.white, width: 2)),
            shadows: [BoxShadow(color: Colors.black54, blurRadius: 8)],
          ),
          child: const Center(child: Icon(Icons.add, color: Colors.white, size: 18)),
        ),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.points, this.image, {required this.valid, required this.color});
  final List<Offset> points;
  final Rect image;
  final bool valid;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final quad = Path()..addPolygon(points, true);
    // außerhalb des Blattes abdunkeln
    final outside = Path.combine(PathOperation.difference, Path()..addRect(image), quad);
    canvas.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: 0.45));
    canvas.drawPath(
      quad,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = valid ? color : const Color(0xFFF59E0B),
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.points != points || old.valid != valid || old.image != image;
}
