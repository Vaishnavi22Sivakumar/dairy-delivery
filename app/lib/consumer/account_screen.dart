import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/ui.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.onLogout});
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async => (await Api.instance.get('/me/profile')) as Map,
      builder: (context, p, reload) => ListView(children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text('${p['name']}'.isEmpty ? 'Add your name' : '${p['name']}'),
          subtitle: Text('+91 ${p['phone']}'),
        ),
        _ProfileForm(profile: p, onSaved: reload),
        const Divider(),
        ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: onLogout),
      ]),
    );
  }
}

class _ProfileForm extends StatefulWidget {
  const _ProfileForm({required this.profile, required this.onSaved});
  final Map profile;
  final VoidCallback onSaved;
  @override
  State<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<_ProfileForm> {
  static const presets = ['Ring the bell', 'Leave at the door', 'Hang the bag on the gate', 'Do not ring, leave quietly'];
  late final _name = TextEditingController(text: '${widget.profile['name'] ?? ''}');
  late final _address = TextEditingController(text: '${widget.profile['address'] ?? ''}');
  late final _instr = TextEditingController(text: '${widget.profile['delivery_instructions'] ?? ''}');

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _address, maxLines: 2, decoration: const InputDecoration(labelText: 'Delivery address', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        const Text('Delivery instructions', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in presets)
            ChoiceChip(label: Text(p), selected: _instr.text == p, onSelected: (_) => setState(() => _instr.text = p)),
        ]),
        const SizedBox(height: 8),
        TextField(
          controller: _instr,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Or write your own', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () async {
            final r = await guard(context, () => Api.instance.put('/me/profile', {
                  'name': _name.text,
                  'address': _address.text,
                  'delivery_instructions': _instr.text,
                }));
            if (r != null && context.mounted) {
              toast(context, 'Saved. Your rider sees this on their route.');
              widget.onSaved();
            }
          },
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
