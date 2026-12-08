import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';

const String _canvasMarkerPrefix = '<!--drople-canvas:';
final RegExp _canvasMarkerRegex = RegExp(r'<!--drople-canvas:([\s\S]*?)-->');

/// A single freehand stroke on [NoteCanvas].
class CanvasStroke {
  CanvasStroke({
    required this.points,
    required this.colorValue,
    required this.strokeWidth,
    this.isEraser = false,
  });

  final List<Offset> points;
  final int colorValue;
  final double strokeWidth;
  final bool isEraser;

  Color get color => Color(colorValue);

  CanvasStroke copy() => CanvasStroke(
    points: List<Offset>.from(points),
    colorValue: colorValue,
    strokeWidth: strokeWidth,
    isEraser: isEraser,
  );

  Map<String, dynamic> toJson() => {
    'c': colorValue,
    'w': double.parse(strokeWidth.toStringAsFixed(2)),
    if (isEraser) 'e': true,
    'p': [
      for (final pt in points)
        [
          double.parse(pt.dx.toStringAsFixed(1)),
          double.parse(pt.dy.toStringAsFixed(1)),
        ],
    ],
  };

  factory CanvasStroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['p'];
    final points = <Offset>[];
    if (rawPoints is List) {
      for (final item in rawPoints) {
        if (item is List && item.length >= 2) {
          final dx = (item[0] as num?)?.toDouble();
          final dy = (item[1] as num?)?.toDouble();
          if (dx != null && dy != null) {
            points.add(Offset(dx, dy));
          }
        }
      }
    }
    return CanvasStroke(
      points: points,
      colorValue: (json['c'] as num?)?.toInt() ?? AppColors.onSurface.toARGB32(),
      strokeWidth: (json['w'] as num?)?.toDouble() ?? 5.0,
      isEraser: json['e'] == true,
    );
  }
}

/// Serializable collection of strokes embedded inside a note's content.
class NoteCanvasData {
  NoteCanvasData({List<CanvasStroke>? strokes}) : strokes = strokes ?? [];

  final List<CanvasStroke> strokes;

  bool get isEmpty => strokes.isEmpty;
  bool get isNotEmpty => strokes.isNotEmpty;

  String toJsonString() => jsonEncode({
    'v': 1,
    's': [for (final s in strokes) s.toJson()],
  });

  static NoteCanvasData fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return NoteCanvasData();
      final rawStrokes = decoded['s'];
      if (rawStrokes is! List) return NoteCanvasData();
      final strokes = <CanvasStroke>[];
      for (final item in rawStrokes) {
        if (item is Map<String, dynamic>) {
          final stroke = CanvasStroke.fromJson(item);
          if (stroke.points.isNotEmpty) {
            strokes.add(stroke);
          }
        } else if (item is Map) {
          final stroke = CanvasStroke.fromJson(Map<String, dynamic>.from(item));
          if (stroke.points.isNotEmpty) {
            strokes.add(stroke);
          }
        }
      }
      return NoteCanvasData(strokes: strokes);
    } catch (_) {
      return NoteCanvasData();
    }
  }
}

/// Extracts plain/markdown text and embedded [NoteCanvasData] from a note's
/// raw content string.
({String text, NoteCanvasData canvas}) splitNoteContent(String raw) {
  final match = _canvasMarkerRegex.firstMatch(raw);
  if (match == null) {
    return (text: raw, canvas: NoteCanvasData());
  }
  final payload = match.group(1) ?? '';
  final canvas = NoteCanvasData.fromJsonString(payload);
  final text = raw.replaceAll(_canvasMarkerRegex, '').trimRight();
  return (text: text, canvas: canvas);
}

/// Merges note text and [NoteCanvasData] into a single string for SQLite/P2P
/// persistence without requiring schema changes.
String mergeNoteContent(String text, NoteCanvasData canvas) {
  final cleanText = text.replaceAll(_canvasMarkerRegex, '').trimRight();
  if (canvas.strokes.isEmpty) {
    return cleanText;
  }
  final marker = '$_canvasMarkerPrefix${canvas.toJsonString()}-->';
  if (cleanText.isEmpty) {
    return marker;
  }
  return '$cleanText\n\n$marker';
}

enum _CanvasTool { pen, eraser, pan }

/// Responsive gesture drawing pad / expandable smartboard with dot-grid
/// background, pan/zoom, Bezier smoothing, palette, eraser, undo/redo, and clear.
class NoteCanvas extends StatefulWidget {
  const NoteCanvas({
    super.key,
    required this.data,
    required this.onChanged,
    this.isExpanded = false,
  });

  final NoteCanvasData data;
  final VoidCallback onChanged;
  final bool isExpanded;

  @override
  State<NoteCanvas> createState() => _NoteCanvasState();
}

class _NoteCanvasState extends State<NoteCanvas> {
  static const Size _boardSize = Size(2600, 1800);

  static const List<Color> _palette = [
    AppColors.onSurface,
    AppColors.primary,
    AppColors.amber,
    AppColors.danger,
    Color(0xFF86EFAC),
  ];

  static const List<double> _widths = [2.5, 5.0, 9.0];

  final TransformationController _transformController =
      TransformationController();
  Color _selectedColor = AppColors.onSurface;
  double _selectedWidth = 5.0;
  _CanvasTool _tool = _CanvasTool.pen;

  CanvasStroke? _activeStroke;
  List<CanvasStroke>? _eraseSnapshot;
  final List<List<CanvasStroke>> _undoStack = [];
  final List<List<CanvasStroke>> _redoStack = [];

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  double get _currentScale => _transformController.value.getMaxScaleOnAxis();

  void _zoomBy(double factor) {
    final current = _currentScale;
    final target = (current * factor).clamp(0.35, 4.0);
    final ratio = target / current;
    if ((ratio - 1.0).abs() < 0.001) return;

    final box = context.findRenderObject() as RenderBox?;
    final center = box == null
        ? const Offset(200, 200)
        : Offset(box.size.width / 2, box.size.height / 2);

    final next = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(ratio, ratio, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1)
      ..multiply(_transformController.value);
    setState(() {
      _transformController.value = next;
    });
  }

  void _resetZoom() {
    setState(() {
      _transformController.value = Matrix4.identity();
    });
  }

  Future<void> _toggleExpand() async {
    if (widget.isExpanded) {
      Navigator.of(context).pop();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: NoteCanvas(
                data: widget.data,
                onChanged: () {
                  widget.onChanged();
                  if (mounted) setState(() {});
                },
                isExpanded: true,
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  List<CanvasStroke> _cloneStrokes(List<CanvasStroke> source) => [
    for (final s in source) s.copy(),
  ];

  void _onPanStart(DragStartDetails details) {
    final pos = details.localPosition;
    if (_tool == _CanvasTool.eraser) {
      _eraseSnapshot = _cloneStrokes(widget.data.strokes);
      _eraseNear(pos);
      return;
    }
    if (_tool != _CanvasTool.pen) return;

    setState(() {
      _activeStroke = CanvasStroke(
        points: [pos],
        colorValue: _selectedColor.toARGB32(),
        strokeWidth: _selectedWidth,
      );
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final pos = details.localPosition;
    if (_tool == _CanvasTool.eraser) {
      _eraseNear(pos);
      return;
    }
    if (_tool != _CanvasTool.pen) return;

    final active = _activeStroke;
    if (active == null) return;
    if (active.points.isNotEmpty &&
        (active.points.last - pos).distanceSquared < 1.5) {
      return;
    }
    setState(() {
      active.points.add(pos);
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_tool == _CanvasTool.eraser) {
      final snapshot = _eraseSnapshot;
      _eraseSnapshot = null;
      if (snapshot != null && snapshot.length != widget.data.strokes.length) {
        _undoStack.add(snapshot);
        _redoStack.clear();
        widget.onChanged();
        setState(() {});
      }
      return;
    }

    final active = _activeStroke;
    if (active == null) return;
    _undoStack.add(_cloneStrokes(widget.data.strokes));
    _redoStack.clear();
    setState(() {
      widget.data.strokes.add(active);
      _activeStroke = null;
    });
    widget.onChanged();
  }

  void _eraseNear(Offset pos) {
    final eraserRadius = math.max(14.0, _selectedWidth * 2.2);
    final before = widget.data.strokes.length;
    widget.data.strokes.removeWhere((stroke) {
      final threshold = eraserRadius + stroke.strokeWidth * 0.5;
      return _strokeNearPoint(stroke.points, pos, threshold);
    });
    if (widget.data.strokes.length != before) {
      setState(() {});
    }
  }

  bool _strokeNearPoint(List<Offset> points, Offset p, double threshold) {
    if (points.isEmpty) return false;
    final thresholdSq = threshold * threshold;
    if (points.length == 1) {
      return (points.first - p).distanceSquared <= thresholdSq;
    }
    for (var i = 0; i < points.length - 1; i++) {
      if (_distToSegmentSq(p, points[i], points[i + 1]) <= thresholdSq) {
        return true;
      }
    }
    return false;
  }

  double _distToSegmentSq(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distanceSquared;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distanceSquared;
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_cloneStrokes(widget.data.strokes));
    final prev = _undoStack.removeLast();
    setState(() {
      widget.data.strokes
        ..clear()
        ..addAll(prev);
    });
    widget.onChanged();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_cloneStrokes(widget.data.strokes));
    final next = _redoStack.removeLast();
    setState(() {
      widget.data.strokes
        ..clear()
        ..addAll(next);
    });
    widget.onChanged();
  }

  void _clear() {
    if (widget.data.strokes.isEmpty) return;
    _undoStack.add(_cloneStrokes(widget.data.strokes));
    _redoStack.clear();
    setState(() {
      widget.data.strokes.clear();
    });
    widget.onChanged();
  }

  Widget _buildToolbar(BuildContext context) {
    final l = context.l10n;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainer.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.surfaceContainerHigh),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final color in _palette)
                  _ColorDot(
                    color: color,
                    selected:
                        _tool == _CanvasTool.pen &&
                        _selectedColor.toARGB32() == color.toARGB32(),
                    tooltip: l.t('canvas.pen'),
                    onTap: () => setState(() {
                      _tool = _CanvasTool.pen;
                      _selectedColor = color;
                    }),
                  ),
                _toolbarDivider(),
                for (final width in _widths)
                  _WidthDot(
                    strokeWidth: width,
                    selected: _selectedWidth == width,
                    color: _tool == _CanvasTool.eraser
                        ? AppColors.onSurfaceVariant
                        : _selectedColor,
                    onTap: () => setState(() => _selectedWidth = width),
                  ),
                _toolbarDivider(),
                _ToolbarIconButton(
                  icon: Icons.cleaning_services_rounded,
                  tooltip: l.t('canvas.eraser'),
                  active: _tool == _CanvasTool.eraser,
                  onPressed: () => setState(() {
                    _tool = _tool == _CanvasTool.eraser
                        ? _CanvasTool.pen
                        : _CanvasTool.eraser;
                  }),
                ),
                _ToolbarIconButton(
                  icon: Icons.pan_tool_alt_rounded,
                  tooltip: l.t('canvas.pan'),
                  active: _tool == _CanvasTool.pan,
                  onPressed: () => setState(() {
                    _tool = _tool == _CanvasTool.pan
                        ? _CanvasTool.pen
                        : _CanvasTool.pan;
                  }),
                ),
                _toolbarDivider(),
                _ToolbarIconButton(
                  icon: Icons.zoom_out_rounded,
                  tooltip: l.t('canvas.zoomOut'),
                  onPressed: () => _zoomBy(0.8),
                ),
                _ToolbarIconButton(
                  icon: Icons.zoom_in_rounded,
                  tooltip: l.t('canvas.zoomIn'),
                  onPressed: () => _zoomBy(1.25),
                ),
                _ToolbarIconButton(
                  icon: Icons.center_focus_strong_rounded,
                  tooltip: l.t('canvas.resetZoom'),
                  onPressed: _resetZoom,
                ),
                _toolbarDivider(),
                _ToolbarIconButton(
                  icon: Icons.undo_rounded,
                  tooltip: l.t('canvas.undo'),
                  onPressed: _undoStack.isNotEmpty ? _undo : null,
                ),
                _ToolbarIconButton(
                  icon: Icons.redo_rounded,
                  tooltip: l.t('canvas.redo'),
                  onPressed: _redoStack.isNotEmpty ? _redo : null,
                ),
                _ToolbarIconButton(
                  icon: Icons.delete_sweep_rounded,
                  tooltip: l.t('canvas.clear'),
                  onPressed: widget.data.strokes.isNotEmpty ? _clear : null,
                ),
                _toolbarDivider(),
                _ToolbarIconButton(
                  icon: widget.isExpanded
                      ? Icons.close_fullscreen_rounded
                      : Icons.open_in_full_rounded,
                  tooltip: widget.isExpanded
                      ? l.t('canvas.collapse')
                      : l.t('canvas.expand'),
                  active: widget.isExpanded,
                  onPressed: _toggleExpand,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbarDivider() => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: AppColors.surfaceContainerHigh,
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isEmpty = widget.data.strokes.isEmpty && _activeStroke == null;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceContainerHigh),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _ViewportDotGridPainter(
                  repaint: _transformController,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned.fill(
              child: InteractiveViewer(
                transformationController: _transformController,
                constrained: false,
                boundaryMargin: const EdgeInsets.all(240),
                minScale: 0.35,
                maxScale: 4.0,
                panEnabled: _tool == _CanvasTool.pan,
                scaleEnabled: true,
                onInteractionUpdate: (_) => setState(() {}),
                child: SizedBox.fromSize(
                  size: _boardSize,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: _tool == _CanvasTool.pan ? null : _onPanStart,
                    onPanUpdate: _tool == _CanvasTool.pan ? null : _onPanUpdate,
                    onPanEnd: _tool == _CanvasTool.pan ? null : _onPanEnd,
                    child: CustomPaint(
                      painter: _NoteCanvasPainter(
                        strokes: widget.data.strokes,
                        activeStroke: _activeStroke,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
            if (isEmpty)
              IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Text(
                      l.t('canvas.hint'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.onSurfaceVariant.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                ),
              ),
            _buildToolbar(context),
            Positioned(
              right: 12,
              bottom: 12,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _transformController,
                  builder: (context, _) {
                    final pct = (_currentScale * 100).round();
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainer.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppColors.surfaceContainerHigh,
                        ),
                      ),
                      child: Text(
                        '$pct%',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.tooltip,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? AppColors.surfaceContainerLowest : Colors.transparent,
                width: 2,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.7),
                        spreadRadius: 1.5,
                      ),
                    ]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _WidthDot extends StatelessWidget {
  const _WidthDot({
    required this.strokeWidth,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final double strokeWidth;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dotSize = strokeWidth + 4.5;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? AppColors.surfaceContainerHighest
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Container(
          width: dotSize,
          height: dotSize,
          decoration: BoxDecoration(
            color: selected ? color : AppColors.onSurfaceVariant,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class _ToolbarIconButton extends StatelessWidget {
  const _ToolbarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 18,
            color: active
                ? AppColors.primary
                : onPressed != null
                ? AppColors.onSurface
                : AppColors.onSurfaceVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

class NoteCanvasPreview extends StatelessWidget {
  const NoteCanvasPreview({super.key, required this.data});

  final NoteCanvasData data;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: CustomPaint(
        painter: _NoteCanvasPreviewPainter(strokes: data.strokes),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _NoteCanvasPreviewPainter extends CustomPainter {
  _NoteCanvasPreviewPainter({required this.strokes});

  final List<CanvasStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    _paintDotGrid(canvas, size, spacing: 14);
    if (strokes.isEmpty || size.isEmpty) return;

    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;
    for (final stroke in strokes) {
      final halfW = stroke.strokeWidth * 0.5;
      for (final pt in stroke.points) {
        if (pt.dx - halfW < minX) minX = pt.dx - halfW;
        if (pt.dy - halfW < minY) minY = pt.dy - halfW;
        if (pt.dx + halfW > maxX) maxX = pt.dx + halfW;
        if (pt.dy + halfW > maxY) maxY = pt.dy + halfW;
      }
    }
    if (!minX.isFinite || !minY.isFinite) return;

    final boundsW = math.max(1.0, maxX - minX);
    final boundsH = math.max(1.0, maxY - minY);
    const pad = 8.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final scale = math.min(1.0, math.min(availW / boundsW, availH / boundsH));

    final drawnW = boundsW * scale;
    final drawnH = boundsH * scale;
    final offsetX = (size.width - drawnW) / 2 - minX * scale;
    final offsetY = (size.height - drawnH) / 2 - minY * scale;

    canvas.save();
    canvas.translate(offsetX, offsetY);
    canvas.scale(scale);
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NoteCanvasPreviewPainter oldDelegate) =>
      oldDelegate.strokes != strokes;
}

class _ViewportDotGridPainter extends CustomPainter {
  _ViewportDotGridPainter({required TransformationController repaint})
    : _controller = repaint,
      super(repaint: repaint);

  final TransformationController _controller;

  @override
  void paint(Canvas canvas, Size size) {
    final matrix = _controller.value;
    final scale = matrix.getMaxScaleOnAxis().clamp(0.35, 4.0);
    final tx = matrix.storage[12];
    final ty = matrix.storage[13];

    var step = 22.0 * scale;
    while (step < 10.0) {
      step *= 2.0;
    }

    final startX = (tx % step) - step;
    final startY = (ty % step) - step;
    final dotRadius = (1.0 * scale).clamp(0.75, 1.8);

    final paint = Paint()
      ..color = AppColors.onSurfaceVariant.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    for (double y = startY; y <= size.height + step; y += step) {
      for (double x = startX; x <= size.width + step; x += step) {
        canvas.drawCircle(Offset(x, y), dotRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ViewportDotGridPainter oldDelegate) =>
      oldDelegate._controller != _controller;
}

class _NoteCanvasPainter extends CustomPainter {
  _NoteCanvasPainter({
    required this.strokes,
    required this.activeStroke,
  });

  final List<CanvasStroke> strokes;
  final CanvasStroke? activeStroke;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    if (activeStroke != null) {
      _paintStroke(canvas, activeStroke!);
    }
  }

  @override
  bool shouldRepaint(covariant _NoteCanvasPainter oldDelegate) => true;
}

void _paintDotGrid(Canvas canvas, Size size, {double spacing = 22.0}) {
  final paint = Paint()
    ..color = AppColors.onSurfaceVariant.withValues(alpha: 0.16)
    ..style = PaintingStyle.fill;
  for (double y = spacing; y < size.height; y += spacing) {
    for (double x = spacing; x < size.width; x += spacing) {
      canvas.drawCircle(Offset(x, y), 1.0, paint);
    }
  }
}

void _paintStroke(Canvas canvas, CanvasStroke stroke) {
  final points = stroke.points;
  if (points.isEmpty) return;

  if (points.length == 1) {
    final dotPaint = Paint()
      ..color = stroke.color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(points.first, stroke.strokeWidth * 0.5, dotPaint);
    return;
  }

  final paint = Paint()
    ..color = stroke.color
    ..strokeWidth = stroke.strokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length; i++) {
    final prev = points[i - 1];
    final curr = points[i];
    final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
    path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
  }
  path.lineTo(points.last.dx, points.last.dy);
  canvas.drawPath(path, paint);
}
