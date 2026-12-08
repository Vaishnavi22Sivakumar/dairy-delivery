import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'admin_table.dart';

const _typeLabels = {'spoilt': 'Spoilt milk', 'leaked': 'Leaking packet', 'missed': 'Missed delivery', 'other': 'Other'};

StatusPill _statusPill(Map c) => switch (c['status']) {
      'resolved' => StatusPill(
          (c['refund_amount'] as num) > 0 ? 'Refunded ${rupees(c['refund_amount'] as num, decimals: true)}' : 'Resolved',
          fg: Brand.green,
          bg: Brand.greenBg,
          icon: Icons.check_circle,
        ),
      'rejected' => const StatusPill('Rejected', fg: Brand.ink2, bg: Brand.cream2, icon: Icons.block),
      _ => const StatusPill('Open', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.schedule),
    };

/// Complaint queue: open first (oldest at the top), with photo, resolve with refund, or reject.
class ComplaintsPage extends StatelessWidget {
  const ComplaintsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      load: () async => (await Api.instance.get('/admin/complaints?status=all')) as List,
      builder: (context, list, reload) {
        final rows = list.cast<Map>();
        final open = rows.where((c) => c['status'] == 'open').length;
        final refunded = rows.fold<num>(0, (a, c) => a + (c['refund_amount'] as num));
        final withPhoto = rows.where((c) => c['status'] == 'open' && c['has_photo'] == true).length;
        return AdminTable(
          title: 'Complaints',
          subtitle: '$open open · tap a row to see the photo and resolve',
          searchHint: 'Search customer, type, rider or note',
          rows: rows,
          emptyTitle: 'No complaints',
          emptyMessage: 'Spoilt, leaking or missed deliveries that customers report show up here.',
          header: TileGrid(children: [
            Kpi(label: 'Open', value: open, icon: Icons.inbox_outlined, note: open == 0 ? 'All clear' : 'Waiting for you', noteColor: open == 0 ? Brand.green : Brand.red),
            Kpi(label: 'Open with photo', value: withPhoto, icon: Icons.photo_camera_outlined, note: 'Check before refunding', noteColor: Brand.ink2),
            Kpi(label: 'Refunded to wallets', value: refunded, money: true, icon: Icons.undo, note: '${rows.length} complaints in total', noteColor: Brand.ink2),
          ]),
          filters: [
            ('Open', (c) => c['status'] == 'open'),
            ('Resolved', (c) => c['status'] == 'resolved'),
            ('Rejected', (c) => c['status'] == 'rejected'),
          ],
          columns: [
            AdminColumn('Raised', (c) => istDate(DateTime.parse(c['created_at'] as String)), flex: 2,
                cell: (c) => Text(prettyDate(istDate(DateTime.parse(c['created_at'] as String))))),
            AdminColumn('Customer', (c) => '${c['customer_name']}', flex: 2),
            AdminColumn('Problem', (c) => '${_typeLabels[c['type']] ?? c['type']}${c['has_photo'] == true ? ' (photo)' : ''}', flex: 2,
                cell: (c) => Row(children: [
                      Flexible(child: Text('${_typeLabels[c['type']] ?? c['type']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                      if (c['has_photo'] == true) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.photo_camera_outlined, size: 16, color: Brand.blue)),
                    ])),
            AdminColumn('Delivery', (c) => '${prettyDate(c['delivery_date'] as String)} · ${c['rider_name'] ?? 'no rider'}', flex: 3),
            AdminColumn('Status', (c) => '${c['status']}', cell: _statusPill, flex: 2),
            AdminColumn('Charged', (c) => c['delivery_status'] == 'delivered' ? rupees(c['delivery_amount'] as num, decimals: true) : 'Not charged',
                numeric: true, sortKey: (c) => c['delivery_amount'] as num, flex: 2),
          ],
          onRowTap: (c) async {
            final changed = await showModalBottomSheet<bool>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => SafeArea(top: false, child: _ComplaintSheet(c: c)),
            );
            if (changed == true) reload();
          },
        );
      },
    );
  }
}

class _ComplaintSheet extends StatefulWidget {
  const _ComplaintSheet({required this.c});
  final Map c;
  @override
  State<_ComplaintSheet> createState() => _ComplaintSheetState();
}

class _ComplaintSheetState extends State<_ComplaintSheet> {
  late final bool _charged = widget.c['delivery_status'] == 'delivered';
  late final _refund = TextEditingController(text: _charged ? ((widget.c['delivery_amount'] as num) / 100).toStringAsFixed(2) : '0');
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _refund.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _close(String action) async {
    if (action == 'reject' && _note.text.trim().length < 3) {
      toast(context, 'Write a short reason for the customer before rejecting.', error: true);
      return;
    }
    final refund = action == 'resolve' ? double.tryParse(_refund.text.trim().isEmpty ? '0' : _refund.text.trim()) : 0;
    if (refund == null || refund < 0) {
      toast(context, 'Refund must be an amount in rupees, 0 or more.', error: true);
      return;
    }
    if (action == 'resolve' && refund > 0 &&
        !await confirm(context, 'Refund ${rupees((refund * 100).round(), decimals: true)}?',
            'This is credited to ${widget.c['customer_name']}\'s wallet straight away and cannot be undone here.', ok: 'Refund')) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final r = await guard(context, () => Api.instance.post('/admin/complaints/${widget.c['id']}/resolve', {
          'action': action,
          if (action == 'resolve') 'refund': refund,
          if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
        }));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) {
      toast(context, action == 'resolve' ? 'Resolved. The customer has been notified.' : 'Rejected. The customer has been notified.');
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final open = c['status'] == 'open';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('${_typeLabels[c['type']] ?? c['type']}', style: Theme.of(context).textTheme.titleLarge)),
          _statusPill(c),
        ]),
        const SizedBox(height: 4),
        Text('${c['customer_name']} · +91 ${c['phone']}', style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('${c['address']}', style: const TextStyle(color: Brand.ink2)),
        const SizedBox(height: 8),
        Text(
          'Delivery ${prettyDate(c['delivery_date'] as String)} by ${c['rider_name'] ?? 'no rider'} · '
          '${c['delivery_status'] == 'delivered' ? 'delivered, charged ${rupees(c['delivery_amount'] as num, decimals: true)}' : 'not delivered (${humanize(c['delivery_reason'] as String?)}), not charged'}',
          style: const TextStyle(color: Brand.muted),
        ),
        if ('${c['description'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 10),
          Notice('"${c['description']}"', color: Colors.blue, icon: Icons.format_quote, margin: EdgeInsets.zero),
        ],
        if (c['has_photo'] == true) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.network(
              '$apiUrl/admin/complaints/${c['id']}/photo',
              headers: {'authorization': 'Bearer ${Api.instance.token}'},
              height: 260,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(16), child: Text('Photo could not be loaded')),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (open) ...[
          TextField(
            controller: _refund,
            enabled: _charged,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Refund to wallet (₹)',
              helperText: _charged
                  ? 'Up to ${rupees(c['delivery_amount'] as num, decimals: true)}, what this delivery cost. Use 0 to resolve without a refund.'
                  : 'Nothing was charged for this day, so there is nothing to refund.',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _note,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Note to the customer', hintText: 'Required to reject', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Brand.red, minimumSize: const Size.fromHeight(50)),
                onPressed: _busy ? null : () => _close('reject'),
                child: const Text('Reject'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                icon: const Icon(Icons.check),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: _busy ? null : () => _close('resolve'),
                label: const Text('Resolve'),
              ),
            ),
          ]),
        ] else if (c['resolution_note'] != null)
          Notice('${c['resolution_note']}', color: Colors.green, icon: Icons.support_agent, margin: EdgeInsets.zero),
      ]),
    );
  }
}
