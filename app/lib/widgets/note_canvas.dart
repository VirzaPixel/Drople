import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';

const String _canvasMarkerPrefix = '<!--drople-canvas:';
final RegExp _canvasMarkerRegex = RegExp(r'<!--drople-canvas:([\s\S]*?)-->');

double _xyScale(Matrix4 matrix) =>
    math.sqrt(matrix.storage[0] * matrix.storage[0] +
        matrix.storage[1] * matrix.storage[1]);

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
      colorValue:
          (json['c'] as num?)?.toInt() ?? AppColors.onSurface.toARGB32(),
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
  static const double _maxScale = 4.0;
  static const double _floorMinScale = 0.2;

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
  final ValueNotifier<int> _repaintTick = ValueNotifier<int>(0);
  Color _selectedColor = AppColors.onSurface;
  double _selectedWidth = 5.0;
  _CanvasTool _tool = _CanvasTool.pen;

  final Set<int> _pointers = <int>{};
  int? _drawingPointer;
  CanvasStroke? _activeStroke;
  List<CanvasStroke>? _eraseSnapshot;
  Offset? _lastErasePos;
  final List<List<CanvasStroke>> _undoStack = [];
  final List<List<CanvasStroke>> _redoStack = [];
  int _revision = 0;

  static const int _maxHistory = 50;

  Size _viewportSize = Size.zero;
  double _minScale = _floorMinScale;
  bool _viewportClampScheduled = false;

  @override
  void dispose() {
    _transformController.dispose();
    _repaintTick.dispose();
    super.dispose();
  }

  double get _currentScale => _xyScale(_transformController.value);

  Size _effectiveViewport() {
    if (!_viewportSize.isEmpty) return _viewportSize;
    final box = context.findRenderObject() as RenderBox?;
    return box?.size ?? Size.zero;
  }

  double _coverScale(Size viewport) {
    if (viewport.isEmpty) return _floorMinScale;
    final widthCover = viewport.width / _boardSize.width;
    final heightCover = viewport.height / _boardSize.height;
    return math.max(_floorMinScale, math.max(widthCover, heightCover));
  }

  Matrix4 _clampToCover(Matrix4 matrix, Size viewport, double minScale) {
    if (viewport.isEmpty) return matrix;
    final currentScale = _xyScale(matrix);
    final effectiveMaxScale = math.max(_maxScale, minScale);
    final targetScale = currentScale.clamp(minScale, effectiveMaxScale);
    final scaleRatio = targetScale / currentScale;

    var tx = matrix.storage[12];
    var ty = matrix.storage[13];
    if ((scaleRatio - 1.0).abs() > 1e-9) {
      final centerX = viewport.width / 2;
      final centerY = viewport.height / 2;
      tx = centerX - (centerX - tx) * scaleRatio;
      ty = centerY - (centerY - ty) * scaleRatio;
    }

    final minTx = viewport.width - _boardSize.width * targetScale;
    final minTy = viewport.height - _boardSize.height * targetScale;
    tx = tx.clamp(minTx, 0.0);
    ty = ty.clamp(minTy, 0.0);

    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(targetScale, targetScale, 1, 1);
  }

  bool _matricesMatch(Matrix4 a, Matrix4 b) {
    for (var i = 0; i < 16; i++) {
      if ((a.storage[i] - b.storage[i]).abs() > 1e-6) return false;
    }
    return true;
  }

  void _scheduleViewportClamp() {
    final current = _transformController.value;
    final clamped = _clampToCover(current, _viewportSize, _minScale);
    if (_matricesMatch(current, clamped) || _viewportClampScheduled) return;
    _viewportClampScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportClampScheduled = false;
      if (!mounted) return;
      final value = _transformController.value;
      final next = _clampToCover(value, _viewportSize, _minScale);
      if (!_matricesMatch(value, next)) {
        _transformController.value = next;
      }
    });
  }

  void _zoomBy(double factor) {
    final current = _currentScale;
    final viewport = _effectiveViewport();
    final effectiveMaxScale = math.max(_maxScale, _minScale);
    final target = (current * factor).clamp(_minScale, effectiveMaxScale);
    final ratio = target / current;
    if ((ratio - 1.0).abs() < 0.001) return;

    final center = viewport.isEmpty
        ? const Offset(200, 200)
        : Offset(viewport.width / 2, viewport.height / 2);

    final next = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(ratio, ratio, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1)
      ..multiply(_transformController.value);
    setState(() {
      _transformController.value = _clampToCover(next, viewport, _minScale);
    });
  }

  void _resetZoom() {
    final viewport = _effectiveViewport();
    final scale = math.max(1.0, _minScale);
    final tx = (viewport.width - _boardSize.width * scale) / 2;
    final ty = (viewport.height - _boardSize.height * scale) / 2;
    final centered = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    setState(() {
      _transformController.value = _clampToCover(centered, viewport, _minScale);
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

  void _pushUndo(List<CanvasStroke> snapshot) {
    _undoStack.add(snapshot);
    if (_undoStack.length > _maxHistory) _undoStack.removeAt(0);
  }

  void _pushRedo(List<CanvasStroke> snapshot) {
    _redoStack.add(snapshot);
    if (_redoStack.length > _maxHistory) _redoStack.removeAt(0);
  }

  void _bump() {
    _revision++;
    _repaintTick.value++;
  }

  bool _isDrawingPointer(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return false;
    }
    return true;
  }

  void _selectTool(_CanvasTool tool) {
    if (_tool == tool) return;
    HapticFeedback.selectionClick();
    setState(() => _tool = tool);
  }

  Offset _toBoard(Offset boardPosition) {
    return Offset(
      boardPosition.dx.clamp(0.0, _boardSize.width),
      boardPosition.dy.clamp(0.0, _boardSize.height),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    if (_tool == _CanvasTool.pan) return;
    if (!_isDrawingPointer(event)) return;
    if (_pointers.length > 1) {
      _cancelActiveInteraction();
      return;
    }
    if (_drawingPointer != null) return;
    _drawingPointer = event.pointer;
    final position = _toBoard(event.localPosition);

    if (_tool == _CanvasTool.eraser) {
      _eraseSnapshot = _cloneStrokes(widget.data.strokes);
      _lastErasePos = position;
      _eraseNear(position);
      return;
    }

    setState(() {
      _activeStroke = CanvasStroke(
        points: [position],
        colorValue: _selectedColor.toARGB32(),
        strokeWidth: _selectedWidth,
      );
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _drawingPointer) return;
    if (_pointers.length > 1) return;
    final position = _toBoard(event.localPosition);

    if (_tool == _CanvasTool.eraser) {
      final last = _lastErasePos ?? position;
      _eraseAlong(last, position);
      _lastErasePos = position;
      return;
    }
    if (_tool != _CanvasTool.pen) return;
    _appendPoint(position);
  }

  void _onPointerEnd(PointerEvent event, {required bool cancel}) {
    _pointers.remove(event.pointer);
    if (event.pointer != _drawingPointer) return;
    _drawingPointer = null;
    _lastErasePos = null;

    if (_eraseSnapshot != null) {
      final snapshot = _eraseSnapshot!;
      _eraseSnapshot = null;
      if (cancel) {
        setState(() {
          widget.data.strokes
            ..clear()
            ..addAll(snapshot);
          _bump();
        });
        return;
      }
      if (snapshot.length != widget.data.strokes.length) {
        _pushUndo(snapshot);
        _redoStack.clear();
        widget.onChanged();
      }
      setState(_bump);
      return;
    }

    if (cancel) {
      if (_activeStroke != null) setState(() => _activeStroke = null);
      return;
    }

    final active = _activeStroke;
    if (active == null) return;
    _activeStroke = null;
    if (active.points.isEmpty) {
      setState(() {});
      return;
    }
    _pushUndo(_cloneStrokes(widget.data.strokes));
    _redoStack.clear();
    setState(() {
      widget.data.strokes.add(active);
      _bump();
    });
    widget.onChanged();
  }

  void _cancelActiveInteraction() {
    _lastErasePos = null;
    if (_eraseSnapshot != null) {
      final snapshot = _eraseSnapshot!;
      _eraseSnapshot = null;
      _drawingPointer = null;
      setState(() {
        widget.data.strokes
          ..clear()
          ..addAll(snapshot);
        _bump();
      });
      return;
    }
    if (_activeStroke != null) {
      _drawingPointer = null;
      setState(() => _activeStroke = null);
    }
  }

  void _appendPoint(Offset pos) {
    final active = _activeStroke;
    if (active == null) return;
    final last = active.points.last;
    final distanceSq = (pos - last).distanceSquared;
    if (distanceSq < 1.0) return;

    const maxStep = 4.0;
    if (distanceSq > maxStep * maxStep) {
      final steps = (math.sqrt(distanceSq) / maxStep).ceil();
      for (var i = 1; i < steps; i++) {
        active.points.add(Offset.lerp(last, pos, i / steps)!);
      }
    }
    active.points.add(pos);
    _bump();
  }

  void _eraseNear(Offset pos) {
    final eraserRadius = math.max(14.0, _selectedWidth * 2.2);
    final before = widget.data.strokes.length;
    widget.data.strokes.removeWhere((stroke) {
      final threshold = eraserRadius + stroke.strokeWidth * 0.5;
      return _strokeNearPoint(stroke.points, pos, threshold);
    });
    if (widget.data.strokes.length != before) _bump();
  }

  void _eraseAlong(Offset from, Offset to) {
    final distance = (to - from).distance;
    final step = math.max(6.0, _selectedWidth);
    final steps = math.max(1, (distance / step).ceil());
    for (var i = 1; i <= steps; i++) {
      _eraseNear(Offset.lerp(from, to, i / steps)!);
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
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq).clamp(
      0.0,
      1.0,
    );
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distanceSquared;
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _pushRedo(_cloneStrokes(widget.data.strokes));
    final prev = _undoStack.removeLast();
    setState(() {
      widget.data.strokes
        ..clear()
        ..addAll(prev);
      _bump();
    });
    widget.onChanged();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _pushUndo(_cloneStrokes(widget.data.strokes));
    final next = _redoStack.removeLast();
    setState(() {
      widget.data.strokes
        ..clear()
        ..addAll(next);
      _bump();
    });
    widget.onChanged();
  }

  Future<void> _confirmClear() async {
    if (widget.data.strokes.isEmpty) return;
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.t('canvas.clear')),
        content: Text(l.t('canvas.clearConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.t('notes.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: Text(l.t('canvas.clear')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _clear();
  }

  void _clear() {
    if (widget.data.strokes.isEmpty) return;
    _pushUndo(_cloneStrokes(widget.data.strokes));
    _redoStack.clear();
    setState(() {
      widget.data.strokes.clear();
      _bump();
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
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _tool = _CanvasTool.pen;
                        _selectedColor = color;
                      });
                    },
                  ),
                _toolbarDivider(),
                for (final width in _widths)
                  _WidthDot(
                    strokeWidth: width,
                    selected: _selectedWidth == width,
                    color: _tool == _CanvasTool.eraser
                        ? AppColors.onSurfaceVariant
                        : _selectedColor,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedWidth = width);
                    },
                  ),
                _toolbarDivider(),
                _ToolbarIconButton(
                  icon: Icons.cleaning_services_rounded,
                  tooltip: l.t('canvas.eraser'),
                  active: _tool == _CanvasTool.eraser,
                  onPressed: () => _selectTool(
                    _tool == _CanvasTool.eraser
                        ? _CanvasTool.pen
                        : _CanvasTool.eraser,
                  ),
                ),
                _ToolbarIconButton(
                  icon: Icons.pan_tool_alt_rounded,
                  tooltip: l.t('canvas.pan'),
                  active: _tool == _CanvasTool.pan,
                  onPressed: () => _selectTool(
                    _tool == _CanvasTool.pan
                        ? _CanvasTool.pen
                        : _CanvasTool.pan,
                  ),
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
                  onPressed: widget.data.strokes.isNotEmpty
                      ? _confirmClear
                      : null,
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
              child: MouseRegion(
                cursor: _tool == _CanvasTool.pan
                    ? SystemMouseCursors.grab
                    : SystemMouseCursors.precise,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final rawViewport = constraints.biggest;
                    final viewport = rawViewport.isFinite
                        ? rawViewport
                        : _viewportSize;
                    final minScale = _coverScale(viewport);
                    final maxScale = math.max(_maxScale, minScale);
                    _viewportSize = viewport;
                    _minScale = minScale;
                    _scheduleViewportClamp();
                    return InteractiveViewer(
                      transformationController: _transformController,
                      constrained: false,
                      boundaryMargin: EdgeInsets.zero,
                      alignment: Alignment.topLeft,
                      minScale: minScale,
                      maxScale: maxScale,
                      panEnabled: _tool == _CanvasTool.pan,
                      scaleEnabled: true,
                      child: SizedBox.fromSize(
                        size: _boardSize,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: _onPointerDown,
                          onPointerMove: _onPointerMove,
                          onPointerUp: (event) =>
                              _onPointerEnd(event, cancel: false),
                          onPointerCancel: (event) =>
                              _onPointerEnd(event, cancel: true),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: _BoardDotGridPainter(
                                  viewport: viewport,
                                  repaint: _transformController,
                                ),
                              ),
                              CustomPaint(
                                painter: _NoteCanvasPainter(
                                  strokes: widget.data.strokes,
                                  activeStroke: _activeStroke,
                                  revision: _revision,
                                  repaint: _repaintTick,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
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
                        color: AppColors.onSurfaceVariant.withValues(
                          alpha: 0.55,
                        ),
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
                        color: AppColors.surfaceContainer.withValues(
                          alpha: 0.88,
                        ),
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
                color: selected
                    ? AppColors.surfaceContainerLowest
                    : Colors.transparent,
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

class _BoardDotGridPainter extends CustomPainter {
  _BoardDotGridPainter({
    required this.viewport,
    required TransformationController repaint,
  }) : _controller = repaint,
       super(repaint: repaint);

  final Size viewport;
  final TransformationController _controller;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final matrix = _controller.value;
    final scale = _xyScale(matrix).clamp(0.01, 100.0);
    final tx = matrix.storage[12];
    final ty = matrix.storage[13];

    const spacing = 22.0;
    final dotRadius = (1.0 / scale).clamp(0.2, 3.5);

    var startX = spacing;
    var startY = spacing;
    var endX = size.width;
    var endY = size.height;
    if (!viewport.isEmpty) {
      final left = -tx / scale;
      final top = -ty / scale;
      final right = (viewport.width - tx) / scale;
      final bottom = (viewport.height - ty) / scale;
      startX = math.max(spacing, (left / spacing).ceil() * spacing);
      startY = math.max(spacing, (top / spacing).ceil() * spacing);
      endX = math.min(size.width, right);
      endY = math.min(size.height, bottom);
    }

    final paint = Paint()
      ..color = AppColors.onSurfaceVariant.withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    for (double y = startY; y <= endY; y += spacing) {
      for (double x = startX; x <= endX; x += spacing) {
        canvas.drawCircle(Offset(x, y), dotRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BoardDotGridPainter oldDelegate) =>
      oldDelegate._controller != _controller || oldDelegate.viewport != viewport;
}

class _NoteCanvasPainter extends CustomPainter {
  _NoteCanvasPainter({
    required this.strokes,
    required this.activeStroke,
    required this.revision,
    super.repaint,
  });

  final List<CanvasStroke> strokes;
  final CanvasStroke? activeStroke;
  final int revision;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    final active = activeStroke;
    if (active != null) {
      _paintStroke(canvas, active);
    }
  }

  @override
  bool shouldRepaint(covariant _NoteCanvasPainter oldDelegate) =>
      oldDelegate.revision != revision ||
      !identical(oldDelegate.strokes, strokes) ||
      oldDelegate.activeStroke != activeStroke;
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
