import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';

class AdminColumn {
  const AdminColumn(this.label, this.text, {this.cell, this.numeric = false, this.sortKey, this.flex = 2});
  final String label;

  /// Plain text for search, sorting fallback and the PDF.
  final String Function(Map row) text;

  /// Optional richer widget for the screen.
  final Widget Function(Map row)? cell;
  final bool numeric;
  final Comparable Function(Map row)? sortKey;
  final int flex;
}

/// A searchable, filterable, sortable, paginated table with PDF export.
/// On narrow screens rows turn into cards.
class AdminTable extends StatefulWidget {
  const AdminTable({
    super.key,
    required this.title,
    required this.rows,
    required this.columns,
    this.subtitle,
    this.searchHint = 'Search…',
    this.filters = const [],
    this.onRowTap,
    this.actions = const [],
    this.pageSizes = const [10, 25, 50],
    this.emptyTitle = 'Nothing here yet',
    this.emptyMessage = 'New records will appear here.',
    this.header,
    this.footer,
  });

  final String title;
  final String? subtitle;
  final List<Map> rows;
  final List<AdminColumn> columns;
  final String searchHint;
  final List<(String, bool Function(Map))> filters;
  final void Function(Map row)? onRowTap;
  final List<Widget> actions;
  final List<int> pageSizes;
  final String emptyTitle;
  final String emptyMessage;
  final Widget? header;
  final Widget? footer;

  @override
  State<AdminTable> createState() => _AdminTableState();
}

class _AdminTableState extends State<AdminTable> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _q = '';
  int _filter = 0;
  int? _sortCol;
  bool _asc = true;
  int _page = 0;
  late int _size = widget.pageSizes.first;
  bool _exporting = false;

  List<Map> get _filtered {
    var list = widget.rows.where((r) {
      if (widget.filters.isNotEmpty && _filter > 0 && !widget.filters[_filter - 1].$2(r)) return false;
      if (_q.isEmpty) return true;
      final hay = widget.columns.map((c) => c.text(r)).join(' ').toLowerCase();
      return _q.toLowerCase().split(' ').where((w) => w.isNotEmpty).every(hay.contains);
    }).toList();
    if (_sortCol != null) {
      final c = widget.columns[_sortCol!];
      list.sort((a, b) {
        final ka = c.sortKey?.call(a) ?? c.text(a).toLowerCase();
        final kb = c.sortKey?.call(b) ?? c.text(b).toLowerCase();
        final r = Comparable.compare(ka, kb);
        return _asc ? r : -r;
      });
    }
    return list;
  }

  void _setQuery(String v) => setState(() {
        _q = v.trim();
        _page = 0;
      });

  Future<void> _export(List<Map> rows) async {
    setState(() => _exporting = true);
    try {
      final logo = pw.MemoryImage((await rootBundle.load('assets/worli-logo.png')).buffer.asUint8List());
      // The PDF base font has no rupee glyph, so write it as Rs.
      String clean(String s) => s.replaceAll('₹', 'Rs\u00a0').replaceAll('+91 ', '+91\u00a0').replaceAll('−', '-').replaceAll('×', 'x').replaceAll('·', '-');
      final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
      final stamp = '${prettyDate(istDate(DateTime.now()))} ${now.year}, ${istTime(DateTime.now().toUtc().toIso8601String())} IST';
      final ink = PdfColor.fromInt(0xFF283593);
      final doc = pw.Document(title: 'Worli Dairy - ${widget.title}');
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
            pw.Image(logo, height: 34),
            pw.SizedBox(width: 14),
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(clean(widget.title), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: ink)),
                pw.Text(clean([
                  '${rows.length} rows',
                  if (_q.isNotEmpty) 'search "$_q"',
                  if (_filter > 0) 'filter: ${widget.filters[_filter - 1].$1}',
                ].join(' - ')), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
              ]),
            ),
            pw.Text(clean(stamp), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          ]),
          pw.SizedBox(height: 8),
          pw.Container(height: 2, color: ink),
          pw.SizedBox(height: 10),
        ]),
        footer: (ctx) => pw.Row(children: [
          pw.Text('Worli Dairy admin export', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          pw.Spacer(),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
        ]),
        build: (ctx) => [
          pw.TableHelper.fromTextArray(
            headers: [for (final c in widget.columns) clean(c.label)],
            data: [
              for (final r in rows) [for (final c in widget.columns) clean(c.text(r))],
            ],
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: pw.BoxDecoration(color: ink),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F5F5)),
            cellAlignments: {
              for (var i = 0; i < widget.columns.length; i++) i: widget.columns[i].numeric ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
            },
            border: null,
            columnWidths: {for (var i = 0; i < widget.columns.length; i++) i: pw.FlexColumnWidth(widget.columns[i].flex.toDouble())},
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          ),
        ],
      ));
      final bytes = await doc.save();
      final name = '${widget.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}-${istDate(DateTime.now())}.pdf';
      await Printing.sharePdf(bytes: bytes, filename: name);
      if (mounted) toast(context, '$name is ready');
    } catch (e) {
      if (mounted) toast(context, 'Could not create the PDF: $e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _filtered;
    final pages = (all.length / _size).ceil().clamp(1, 1 << 30);
    final page = _page.clamp(0, pages - 1);
    final from = page * _size;
    final slice = all.skip(from).take(_size).toList();
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.slash): () => _searchFocus.requestFocus()},
      child: Focus(
        autofocus: true,
        child: ListView(padding: safePad(context, EdgeInsets.all(wide ? 24 : 12)), children: [
          Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.title, style: Brand.display(wide ? 30 : 24)),
              if (widget.subtitle != null) Text(widget.subtitle!, style: const TextStyle(color: Brand.muted, fontWeight: FontWeight.w600)),
            ]),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ...widget.actions,
              FilledButton.icon(
                onPressed: _exporting || all.isEmpty ? null : () => _export(all),
                icon: _exporting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: Text(_exporting ? 'Preparing…' : 'Export PDF'),
              ),
            ]),
          ]),
          if (widget.header != null) ...[const SizedBox(height: 16), widget.header!],
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: wide ? 380 : double.infinity,
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: _setQuery,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: widget.searchHint,
                  suffixIcon: _q.isEmpty
                      ? (wide ? const Padding(padding: EdgeInsets.all(12), child: Text('/', style: TextStyle(color: Brand.muted, fontWeight: FontWeight.w800))) : null)
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _search.clear();
                            _setQuery('');
                          },
                        ),
                ),
              ),
            ),
            if (widget.filters.isNotEmpty)
              for (var i = 0; i <= widget.filters.length; i++)
                ChoiceChip(
                  label: Text(i == 0 ? 'All' : widget.filters[i - 1].$1),
                  selected: _filter == i,
                  showCheckmark: false,
                  selectedColor: Brand.ink,
                  labelStyle: TextStyle(color: _filter == i ? Colors.white : Brand.ink, fontWeight: FontWeight.w700),
                  onSelected: (_) => setState(() {
                    _filter = i;
                    _page = 0;
                  }),
                ),
          ]),
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: Brand.medium,
            child: KeyedSubtree(
              key: ValueKey('$_q|$_filter|$page|$_size|$_sortCol|$_asc'),
              child: all.isEmpty
                  ? PaperCard(
                      margin: EdgeInsets.zero,
                      child: EmptyState(
                        compact: true,
                        art: _q.isEmpty ? EmptyArt.calendar : EmptyArt.search,
                        title: _q.isEmpty ? widget.emptyTitle : 'No matches for "$_q"',
                        message: _q.isEmpty ? widget.emptyMessage : 'Try fewer letters, a phone number, or clear the filter.',
                      ),
                    )
                  : (wide ? _table(slice) : Column(children: [for (final (i, r) in slice.indexed) FadeIn(index: i, child: _card(r))])),
            ),
          ),
          const SizedBox(height: 12),
          if (all.isNotEmpty) _pager(all.length, from, slice.length, page, pages, wide),
          if (widget.footer != null) ...[const SizedBox(height: 24), widget.footer!],
        ]),
      ),
    );
  }

  Widget _table(List<Map> rows) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
      child: Column(children: [
        Container(
          color: const Color(0xFFF5F5F5),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            for (final (i, c) in widget.columns.indexed)
              Expanded(
                flex: c.flex,
                child: InkWell(
                  onTap: () => setState(() {
                    _asc = _sortCol == i ? !_asc : true;
                    _sortCol = i;
                  }),
                  child: Row(mainAxisAlignment: c.numeric ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
                    Flexible(
                      child: Text(c.label.toUpperCase(),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Brand.muted, letterSpacing: .5)),
                    ),
                    if (_sortCol == i) Icon(_asc ? Icons.arrow_upward : Icons.arrow_downward, size: 14, color: Brand.ink),
                  ]),
                ),
              ),
          ]),
        ),
        for (final (i, r) in rows.indexed)
          FadeIn(
            index: i,
            dy: 8,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onRowTap == null ? null : () => widget.onRowTap!(r),
                hoverColor: const Color(0x0A283593),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
                  child: Row(children: [
                    for (final c in widget.columns)
                      Expanded(
                        flex: c.flex,
                        child: Align(
                          alignment: c.numeric ? Alignment.centerRight : Alignment.centerLeft,
                          child: c.cell?.call(r) ?? _highlight(c.text(r), numeric: c.numeric),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _card(Map r) {
    final first = widget.columns.first;
    return PaperCard(
      margin: const EdgeInsets.symmetric(vertical: 4),
      onTap: widget.onRowTap == null ? null : () => widget.onRowTap!(r),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        first.cell?.call(r) ?? _highlight(first.text(r), bold: true),
        const SizedBox(height: 6),
        for (final c in widget.columns.skip(1))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(c.label, style: const TextStyle(color: Brand.muted, fontSize: 12, fontWeight: FontWeight.w600))),
              Expanded(child: c.cell?.call(r) ?? _highlight(c.text(r))),
            ]),
          ),
      ]),
    );
  }

  /// Draws text with the search match highlighted.
  Widget _highlight(String s, {bool numeric = false, bool bold = false}) {
    final style = TextStyle(fontWeight: bold || numeric ? FontWeight.w700 : FontWeight.w600, fontSize: 13.5, color: Brand.ink);
    if (_q.isEmpty) return Text(s, style: style, overflow: TextOverflow.ellipsis, maxLines: 2);
    final i = s.toLowerCase().indexOf(_q.toLowerCase());
    if (i < 0) return Text(s, style: style, overflow: TextOverflow.ellipsis, maxLines: 2);
    return Text.rich(
      TextSpan(style: style, children: [
        TextSpan(text: s.substring(0, i)),
        TextSpan(text: s.substring(i, i + _q.length), style: const TextStyle(backgroundColor: Color(0xFFFFE3A3))),
        TextSpan(text: s.substring(i + _q.length)),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _pager(int total, int from, int count, int page, int pages, bool wide) {
    final nums = <int?>[];
    for (var p = 0; p < pages; p++) {
      if (p == 0 || p == pages - 1 || (p - page).abs() <= 1) {
        nums.add(p);
      } else if (nums.isNotEmpty && nums.last != null) {
        nums.add(null);
      }
    }
    Widget box(Widget child, {bool on = false, VoidCallback? tap}) => Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Pressable(
            onTap: tap,
            child: AnimatedContainer(
              duration: Brand.fast,
              constraints: const BoxConstraints(minWidth: 36),
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? Brand.ink : Brand.paper,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: on ? Brand.ink : Brand.line, width: 1.5),
              ),
              child: DefaultTextStyle.merge(style: TextStyle(color: on ? Colors.white : Brand.ink, fontWeight: FontWeight.w800, fontSize: 13), child: child),
            ),
          ),
        );
    return Wrap(spacing: 12, runSpacing: 10, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text('Showing ${from + 1}–${from + count} of $total', style: const TextStyle(color: Brand.ink2, fontWeight: FontWeight.w600)),
        const SizedBox(width: 14),
        const Text('Rows', style: TextStyle(color: Brand.muted)),
        const SizedBox(width: 6),
        DropdownButton<int>(
          value: _size,
          underline: const SizedBox.shrink(),
          borderRadius: BorderRadius.circular(12),
          items: [for (final s in widget.pageSizes) DropdownMenuItem(value: s, child: Text('$s'))],
          onChanged: (v) => setState(() {
            _size = v!;
            _page = 0;
          }),
        ),
      ]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        box(const Icon(Icons.chevron_left, size: 18), tap: page > 0 ? () => setState(() => _page = page - 1) : null),
        for (final n in nums)
          n == null ? box(const Text('…')) : box(Text('${n + 1}'), on: n == page, tap: () => setState(() => _page = n)),
        box(const Icon(Icons.chevron_right, size: 18), tap: page < pages - 1 ? () => setState(() => _page = page + 1) : null),
      ]),
    ]);
  }
}

/// Lays tiles out in equal columns: two per row on a phone, up to [maxCols]
/// on wider screens.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children, this.minTileWidth = 150, this.maxCols = 4, this.spacing = 12});
  final List<Widget> children;
  final double minTileWidth;
  final int maxCols;
  final double spacing;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        var cols = ((c.maxWidth + spacing) / (minTileWidth + spacing)).floor().clamp(1, maxCols);
        if (cols > children.length) cols = children.length;
        var w = (c.maxWidth - spacing * (cols - 1)) / cols;
        if (c.maxWidth >= 600 && w > 280) w = 280; // don't stretch two tiles across a desktop
        return Wrap(spacing: spacing, runSpacing: spacing, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}

/// KPI tile used across admin pages.
class Kpi extends StatelessWidget {
  const Kpi({super.key, required this.label, required this.value, this.note, this.noteColor = Brand.green, this.icon, this.money});
  final String label;

  /// Show the value (paise) as rupees. Defaults to true for revenue and wallet labels.
  final bool? money;
  final num value;
  final String? note;
  final Color noteColor;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: const TextStyle(color: Brand.muted, fontWeight: FontWeight.w600, fontSize: 12.5))),
            if (icon != null) Icon(icon, size: 18, color: Brand.blue),
          ]),
          const SizedBox(height: 4),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value.toDouble()),
            duration: const Duration(milliseconds: 1100),
            curve: Brand.ease,
            builder: (_, v, _) => Text(money ?? (label.toLowerCase().contains('revenue') || label.toLowerCase().contains('wallet')) ? rupees(v.round()) : '${v.round()}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (note != null) Text(note!, style: TextStyle(color: noteColor, fontWeight: FontWeight.w700, fontSize: 12)),
        ]),
      );
}
