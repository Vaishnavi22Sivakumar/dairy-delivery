import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';

const _labels = {
  'spoilt': ('Spoilt milk', Icons.sentiment_very_dissatisfied_outlined),
  'leaked': ('Leaking packet', Icons.water_drop_outlined),
  'missed': ('Missed delivery', Icons.door_front_door_outlined),
  'other': ('Something else', Icons.chat_bubble_outline),
};

/// The customer's complaints and their outcome (refund or reply).
class ComplaintsScreen extends StatelessWidget {
  const ComplaintsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final key = GlobalKey<LoaderState<List>>();
    return Scaffold(
      appBar: AppBar(title: const Text('Problems & refunds')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.report_problem_outlined),
        label: const Text('Report a problem'),
        onPressed: () async {
          final sent = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const ReportProblemScreen()));
          if (sent == true) key.currentState?.reload();
        },
      ),
      body: Loader<List>(
        key: key,
        load: () async => (await Api.instance.get('/me/complaints')) as List,
        builder: (context, list, reload) {
          if (list.isEmpty) {
            return ListView(children: const [
              EmptyState(
                art: EmptyArt.bottle,
                title: 'No problems reported',
                message: 'If milk is spoilt, a packet leaks or a delivery is missed, report it here within 3 days. Refunds go to your wallet.',
              ),
            ]);
          }
          return ListView(
            // Room for the floating button and the system bar.
            padding: safePad(context, const EdgeInsets.only(top: 8, bottom: 96)),
            children: [for (final (i, c) in list.cast<Map>().indexed) FadeIn(index: i, child: _ComplaintCard(c: c))],
          );
        },
      ),
    );
  }
}

class _ComplaintCard extends StatelessWidget {
  const _ComplaintCard({required this.c});
  final Map c;
  @override
  Widget build(BuildContext context) {
    final (label, icon) = _labels[c['type']] ?? ('Problem', Icons.help_outline);
    final status = c['status'] as String;
    final refund = (c['refund_amount'] as num?) ?? 0;
    final pill = switch (status) {
      'resolved' => StatusPill(refund > 0 ? 'Refunded ${rupees(refund, decimals: true)}' : 'Resolved', fg: Brand.green, bg: Brand.greenBg, icon: Icons.check_circle),
      'rejected' => const StatusPill('Closed', fg: Brand.ink2, bg: Brand.cream2, icon: Icons.info_outline),
      _ => const StatusPill('We are checking', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.schedule),
    };
    return PaperCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: Brand.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              Text('Delivery on ${prettyDate(c['delivery_date'] as String)}', style: const TextStyle(color: Brand.muted, fontSize: 12.5)),
            ]),
          ),
          pill,
        ]),
        if ('${c['description'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('${c['description']}', style: const TextStyle(color: Brand.ink2)),
        ],
        if (c['has_photo'] == true) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.network(
              '$apiUrl/me/complaints/${c['id']}/photo',
              headers: {'authorization': 'Bearer ${Api.instance.token}'},
              height: 140,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ],
        if (c['resolution_note'] != null) ...[
          const SizedBox(height: 10),
          Notice('${c['resolution_note']}', color: status == 'resolved' ? Colors.green : Colors.blue, icon: Icons.support_agent, margin: EdgeInsets.zero),
        ],
      ]),
    );
  }
}

/// Pick a recent delivery, say what went wrong, add a photo, send.
class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({super.key, this.date});

  /// Pre-select the delivery on this date (from the order details screen).
  final String? date;

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  int? _deliveryId;
  String? _type;
  final _text = TextEditingController();
  XFile? _photo;
  Uint8List? _bytes;
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      // Compressed on the phone: about 1024 px and quality 70 keeps it under the 400 KB limit.
      final f = await ImagePicker().pickImage(source: source, maxWidth: 1024, maxHeight: 1024, imageQuality: 70);
      if (f == null) return;
      final b = await f.readAsBytes();
      if (b.length > 400 * 1024) {
        if (mounted) toast(context, 'That photo is too large. Try again with the camera.', error: true);
        return;
      }
      setState(() {
        _photo = f;
        _bytes = b;
      });
    } catch (_) {
      if (mounted) toast(context, 'Could not open the camera or gallery. Check app permissions.', error: true);
    }
  }

  Future<void> _send() async {
    if (_deliveryId == null || _type == null) {
      toast(context, 'Choose the delivery and what went wrong.', error: true);
      return;
    }
    if ((_type == 'spoilt' || _type == 'leaked') && _bytes == null) {
      toast(context, 'Add a photo so we can check it quickly.', error: true);
      return;
    }
    if (_type == 'other' && _text.text.trim().length < 10) {
      toast(context, 'Tell us a little more (at least 10 characters).', error: true);
      return;
    }
    setState(() => _sending = true);
    final ok = await guard(context, () => Api.instance.post('/me/complaints', {
          'delivery_id': _deliveryId,
          'type': _type,
          if (_text.text.trim().isNotEmpty) 'description': _text.text.trim(),
          if (_bytes != null) 'photo': base64Encode(_bytes!),
        }));
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok != null) {
      toast(context, 'Sent. We usually reply within a day.');
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report a problem')),
      body: Loader<Map>(
        load: () async => (await Api.instance.get('/me/complaints/deliveries')) as Map,
        builder: (context, data, reload) {
          final days = (data['deliveries'] as List).cast<Map>();
          final open = days.where((d) => d['complaint_id'] == null).toList();
          if (_deliveryId == null && widget.date != null) {
            _deliveryId = open.where((d) => d['delivery_date'] == widget.date).map((d) => d['id'] as int).firstOrNull;
          }
          if (open.isEmpty) {
            return ListView(children: [
              EmptyState(
                art: EmptyArt.calendar,
                title: 'Nothing to report',
                message: days.isEmpty
                    ? 'You can report a problem with a delivery from the last ${data['windowDays']} days.'
                    : 'You have already reported every recent delivery. See the status on the previous screen.',
              ),
            ]);
          }
          final selected = open.where((d) => d['id'] == _deliveryId).firstOrNull;
          final missedDay = selected?['status'] == 'not_delivered';
          final types = missedDay ? const ['missed', 'other'] : const ['spoilt', 'leaked', 'missed', 'other'];
          if (_type != null && !types.contains(_type)) _type = null;

          return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 32)), children: [
            const Section('Which delivery?'),
            for (final d in open)
              PaperCard(
                onTap: () => setState(() => _deliveryId = d['id'] as int),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: ListTile(
                  leading: Icon(
                    _deliveryId == d['id'] ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: _deliveryId == d['id'] ? Brand.ink : Brand.muted,
                  ),
                  title: Text(prettyDate(d['delivery_date'] as String), style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    (d['items'] as List).cast<Map>().map((i) => '${i['quantity']}× ${i['name']}').join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: StatusPill.forStatus(d['status'] as String),
                ),
              ),
            const Section('What went wrong?'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final t in types)
                  ChoiceChip(
                    avatar: Icon(_labels[t]!.$2, size: 18),
                    label: Text(_labels[t]!.$1),
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
              ]),
            ),
            const Section('Details', subtitle: 'Optional, unless you chose "Something else"'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _text,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'For example: packet was torn at the corner', border: OutlineInputBorder()),
              ),
            ),
            Section('Photo', subtitle: _type == 'spoilt' || _type == 'leaked' ? 'Needed for spoilt or leaking milk' : 'Optional'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _bytes == null
                  ? Row(children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Take photo'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: () => _pick(ImageSource.camera),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Gallery'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: () => _pick(ImageSource.gallery),
                        ),
                      ),
                    ])
                  : Stack(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.memory(_bytes!, height: 200, width: double.infinity, fit: BoxFit.cover),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: IconButton.filledTonal(
                          tooltip: 'Remove photo',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() {
                            _photo = null;
                            _bytes = null;
                          }),
                        ),
                      ),
                    ]),
            ),
            if (_photo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Text('${(_bytes!.length / 1024).round()} KB', style: const TextStyle(color: Brand.muted, fontSize: 12)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: FilledButton.icon(
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send),
                label: const Text('Send to Worli Dairy'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: _sending ? null : _send,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text('If we confirm the problem, the amount for that delivery is refunded to your wallet.',
                  textAlign: TextAlign.center, style: TextStyle(color: Brand.muted, fontSize: 12.5)),
            ),
          ]);
        },
      ),
    );
  }
}
