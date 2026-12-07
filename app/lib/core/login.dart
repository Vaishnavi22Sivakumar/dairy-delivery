import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'ui.dart';

/// Phone + OTP sign-in. The OTP is a fixed mock code (123456).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.onSignedIn});
  final VoidCallback onSignedIn;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  bool _otpSent = false;
  bool _busy = false;

  Future<void> _requestOtp() async {
    setState(() => _busy = true);
    final ok = await guard(context, () => Api.instance.post('/auth/otp/request', {'phone': _phone.text}));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok != null) _otpSent = true;
    });
  }

  Future<void> _verify() async {
    setState(() => _busy = true);
    final res = await guard(context, () => Api.instance.post('/auth/otp/verify', {'phone': _phone.text, 'otp': _otp.text}));
    if (res != null) {
      await Api.instance.saveSession(res['token'] as String, Map<String, dynamic>.from(res['user'] as Map));
      widget.onSignedIn();
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(padding: const EdgeInsets.all(24), shrinkWrap: true, children: [
              const Icon(Icons.local_drink, size: 64, color: Color(0xFF1565C0)),
              const SizedBox(height: 12),
              Text('Fresh Dairy', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
              const Text('Milk at your door by 7 AM', textAlign: TextAlign.center),
              const SizedBox(height: 32),
              TextField(
                controller: _phone,
                enabled: !_otpSent,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                decoration: const InputDecoration(labelText: 'Phone number', prefixText: '+91 ', border: OutlineInputBorder()),
              ),
              if (_otpSent) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _otp,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'OTP', helperText: 'Test mode: use 123456', border: OutlineInputBorder()),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : (_otpSent ? _verify : _requestOtp),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_otpSent ? 'Verify and sign in' : 'Send OTP'),
              ),
              if (_otpSent)
                TextButton(onPressed: () => setState(() => _otpSent = false), child: const Text('Change number')),
            ]),
          ),
        ),
      ),
    );
  }
}
