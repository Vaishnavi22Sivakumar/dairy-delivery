import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'account_screen.dart';

/// Edit name, address and the note the rider sees. Pops true when saved.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.profile});
  final Map profile;
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  static const presets = [
    (Icons.notifications_active_outlined, 'Ring the bell'),
    (Icons.door_front_door_outlined, 'Leave at the door'),
    (Icons.shopping_bag_outlined, 'Hang the bag on the gate'),
    (Icons.do_not_disturb_on_outlined, 'Do not ring, leave quietly'),
  ];
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: '${widget.profile['name'] ?? ''}');
  late final _address = TextEditingController(text: '${widget.profile['address'] ?? ''}');
  late final _instr = TextEditingController(text: '${widget.profile['delivery_instructions'] ?? ''}');
  bool _busy = false;
  bool _saved = false;

  bool get _dirty =>
      _name.text != '${widget.profile['name'] ?? ''}' ||
      _address.text != '${widget.profile['address'] ?? ''}' ||
      _instr.text != '${widget.profile['delivery_instructions'] ?? ''}';

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final r = await guard(context, () => Api.instance.put('/me/profile', {
          'name': _name.text.trim(),
          'address': _address.text.trim(),
          'delivery_instructions': _instr.text.trim(),
        }));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r == null) return;
    // Keep the cached user's name fresh for the home greeting.
    final u = Map<String, dynamic>.from(Api.instance.user ?? {})..['name'] = _name.text.trim();
    if (Api.instance.token != null) await Api.instance.saveSession(Api.instance.token!, u);
    setState(() => _saved = true);
    await Future.delayed(const Duration(milliseconds: 1300));
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty || _saved,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, 'Discard changes?', 'Your edits have not been saved.', ok: 'Discard') && context.mounted) {
          Navigator.of(context).pop(false);
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit profile')),
        body: Stack(children: [
          Form(
            key: _form,
            onChanged: () => setState(() {}),
            child: ListView(padding: safePad(context, const EdgeInsets.fromLTRB(20, 4, 20, 120)), children: [
              Center(
                child: Stack(clipBehavior: Clip.none, children: [
                  Hero(tag: 'avatar', child: Avatar(name: _name.text, size: 92)),
                  Positioned(
                    right: -6,
                    bottom: -6,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: Brand.ink, borderRadius: BorderRadius.circular(12), border: Border.all(color: Brand.cream, width: 3)),
                      child: const Icon(Icons.edit, size: 16, color: Colors.white),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 22),
              FadeIn(
                index: 1,
                child: TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.badge_outlined)),
                  validator: (v) => (v ?? '').trim().length < 2 ? 'Please enter your name' : null,
                ),
              ),
              const SizedBox(height: 12),
              FadeIn(
                index: 2,
                child: TextFormField(
                  initialValue: '+91 ${widget.profile['phone']}',
                  enabled: false,
                  decoration: const InputDecoration(labelText: 'Mobile (verified)', prefixIcon: Icon(Icons.verified_outlined, color: Brand.green)),
                ),
              ),
              const SizedBox(height: 12),
              FadeIn(
                index: 3,
                child: TextFormField(
                  controller: _address,
                  maxLines: 3,
                  minLines: 2,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Delivery address',
                    hintText: 'Flat / house no., street, area',
                    prefixIcon: Icon(Icons.home_outlined),
                    helperText: 'Include the flat number and a landmark.',
                  ),
                  validator: (v) => (v ?? '').trim().length < 8 ? 'Please enter your full address' : null,
                ),
              ),
              const SizedBox(height: 20),
              const FadeIn(index: 4, child: Text('Note for your rider', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              const SizedBox(height: 10),
              FadeIn(
                index: 5,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in presets)
                    ChoiceChip(
                      avatar: Icon(p.$1, size: 16, color: _instr.text == p.$2 ? Brand.blue : Brand.ink2),
                      label: Text(p.$2),
                      selected: _instr.text == p.$2,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _instr.text = p.$2),
                    ),
                ]),
              ),
              const SizedBox(height: 10),
              FadeIn(
                index: 6,
                child: TextFormField(
                  controller: _instr,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'Or write your own', prefixIcon: Icon(Icons.sticky_note_2_outlined)),
                ),
              ),
              const FadeIn(
                index: 7,
                child: Notice('Changes made after the evening cutoff apply from the day after tomorrow.', color: Colors.blue, icon: Icons.info_outline, margin: EdgeInsets.only(top: 6)),
              ),
            ]),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 20,
            child: SafeArea(
              child: AnimatedSwitcher(
                duration: Brand.medium,
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
                child: _saved
                    ? Container(
                        key: const ValueKey('ok'),
                        height: 56,
                        decoration: BoxDecoration(color: Brand.green, borderRadius: BorderRadius.circular(16)),
                        child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(Icons.check_circle, color: Colors.white),
                          SizedBox(width: 10),
                          Text('Saved. Your rider sees it next delivery.', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                        ]),
                      )
                    : FilledButton(
                        key: const ValueKey('save'),
                        onPressed: _busy || !_dirty ? null : _save,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                        child: _busy
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                            : Text(_dirty ? 'Save changes' : 'No changes yet'),
                      ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
