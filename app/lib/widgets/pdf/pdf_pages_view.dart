import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/contracts/pdf_viewer.dart';
import '../../core/theme/theme_builder.dart';
import '../../core/utils/pdf_layout.dart';
import '../../l10n/l10n_extensions.dart';

/// The pages of an open PDF in one column that can be panned and pinched.
/// Only the pages near the screen are drawn, at a resolution that follows the
/// zoom, and only a handful of rendered pages are kept in memory.
class PdfPagesView extends StatefulWidget {
  const PdfPagesView({
    super.key,
    required this.session,
    required this.sizes,
    required this.onPageChanged,
  });

  final PdfDocumentSession session;

  /// The natural size of every page.
  final List<({double width, double height})> sizes;

  /// The page (from 0) at the middle of the screen changed.
  final ValueChanged<int> onPageChanged;

  /// How many rendered pages are kept.
  static const int keptImages = 5;

  @override
  State<PdfPagesView> createState() => _PdfPagesViewState();
}

class _PdfPagesViewState extends State<PdfPagesView> {
  final TransformationController _transform = TransformationController();

  /// Rendered pages, least recently used first.
  final LinkedHashMap<(int, int), ui.Image> _images =
      LinkedHashMap<(int, int), ui.Image>();
  final Set<(int, int)> _loading = <(int, int)>{};
  final Set<(int, int)> _failed = <(int, int)>{};

  PdfLayout? _layout;
  Size _viewport = Size.zero;
  double _devicePixelRatio = 1;
  int _page = -1;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
  }

  @override
  void dispose() {
    _disposed = true;
    _transform
      ..removeListener(_onTransform)
      ..dispose();
    for (final ui.Image image in _images.values) {
      image.dispose();
    }
    _images.clear();
    super.dispose();
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  int get _bucket {
    final double s = _scale;
    return s <= 1.25 ? 1 : (s <= 2.5 ? 2 : 4);
  }

  /// The band of the column on screen, in the column's own coordinates.
  ({double top, double bottom}) get _band {
    final double s = _scale;
    final double ty = _transform.value.getTranslation().y;
    return (top: -ty / s, bottom: (_viewport.height - ty) / s);
  }

  void _onTransform() {
    _update();
    // The pages drawn depend on where the column is; draw again.
    if (mounted) {
      setState(() {});
    }
  }

  void _update() {
    final PdfLayout? layout = _layout;
    if (layout == null || _disposed) {
      return;
    }
    final ({double top, double bottom}) band = _band;
    final int page = layout.pageAt((band.top + band.bottom) / 2);
    if (page != _page) {
      _page = page;
      widget.onPageChanged(page);
    }
    final ({int first, int last})? range = layout.visible(
      band.top,
      band.bottom,
      margin: _viewport.height / _scale / 2,
    );
    if (range == null) {
      return;
    }
    final int bucket = _bucket;
    for (int i = range.first; i <= range.last; i++) {
      unawaited(_render(i, bucket));
    }
  }

  Future<void> _render(int page, int bucket) async {
    final (int, int) key = (page, bucket);
    if (_images.containsKey(key) ||
        _loading.contains(key) ||
        _failed.contains(key)) {
      if (_images.containsKey(key)) {
        // Used just now: keep it longest.
        _images[key] = _images.remove(key)!;
      }
      return;
    }
    _loading.add(key);
    try {
      final PdfLayout layout = _layout!;
      final RenderedPdfPage? rendered = await widget.session.renderPage(
        page,
        pixelWidth: pdfRenderWidth(
          viewWidth: layout.width,
          devicePixelRatio: _devicePixelRatio,
          scale: bucket.toDouble(),
        ),
      );
      if (_disposed) {
        return;
      }
      if (rendered == null) {
        _failed.add(key);
        return;
      }
      final Completer<ui.Image> done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rendered.bgra,
        rendered.width,
        rendered.height,
        ui.PixelFormat.bgra8888,
        done.complete,
      );
      final ui.Image image = await done.future;
      if (_disposed) {
        image.dispose();
        return;
      }
      _images[key] = image;
      while (_images.length > PdfPagesView.keptImages) {
        _images.remove(_images.keys.first)?.dispose();
      }
    } on Exception {
      _failed.add(key);
    } finally {
      _loading.remove(key);
      if (mounted && !_disposed) {
        setState(() {});
      }
    }
  }

  /// The image to draw for [page]: the one at the wanted sharpness, else a
  /// blurrier one already there, else none.
  ui.Image? _imageFor(int page) {
    final ui.Image? exact = _images[(page, _bucket)];
    if (exact != null) {
      return exact;
    }
    for (final int b in <int>[1, 2, 4]) {
      final ui.Image? other = _images[(page, b)];
      if (other != null) {
        return other;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size viewport = constraints.biggest;
        if (_layout == null || (_layout!.width - viewport.width).abs() > 0.5) {
          // A new width (a first build, or a turn of the phone): lay the
          // pages out again and draw them again.
          _layout = PdfLayout(sizes: widget.sizes, width: viewport.width);
          for (final ui.Image image in _images.values) {
            image.dispose();
          }
          _images.clear();
          _failed.clear();
          _transform.value = Matrix4.identity();
          _page = -1;
        }
        _viewport = viewport;
        final PdfLayout layout = _layout!;
        WidgetsBinding.instance.addPostFrameCallback((_) => _update());

        final ({double top, double bottom}) band = _band;
        final ({int first, int last})? range = layout.visible(
          band.top,
          band.bottom,
          margin: viewport.height / _scale / 2,
        );
        return InteractiveViewer(
          transformationController: _transform,
          constrained: false,
          minScale: 1,
          maxScale: 4,
          child: SizedBox(
            width: layout.width,
            height: layout.totalHeight,
            child: Stack(
              children: <Widget>[
                if (range != null)
                  for (int i = range.first; i <= range.last; i++)
                    Positioned(
                      key: ValueKey<int>(i),
                      top: layout.top(i),
                      left: 0,
                      width: layout.width,
                      height: layout.heightOf(i),
                      child: _PdfPage(
                        image: _imageFor(i),
                        failed: _failed.contains((i, _bucket)),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One page: white paper, with the rendered image over it once there is one.
class _PdfPage extends StatelessWidget {
  const _PdfPage({required this.image, required this.failed});

  final ui.Image? image;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      child: ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: image != null
            ? RawImage(image: image, fit: BoxFit.fill)
            : failed
            ? Center(
                child: Text(
                  context.l10n.pdfPageFailed,
                  style: AppTheme.of(context).text.footnote
                      .copyWith(color: const Color(0xFF555555)),
                ),
              )
            : null,
      ),
    );
  }
}
