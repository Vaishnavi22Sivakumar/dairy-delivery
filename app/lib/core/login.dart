import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'media.dart';
import 'theme.dart';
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
  final _otpFocus = FocusNode();
  bool _otpSent = false;
  bool _busy = false;
  String? _phoneError;

  Future<void> _requestOtp() async {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 10) {
      setState(() => _phoneError = 'Enter your 10-digit mobile number');
      return;
    }
    setState(() {
      _busy = true;
      _phoneError = null;
    });
    final ok = await guard(context, () => Api.instance.post('/auth/otp/request', {'phone': digits}));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok != null) _otpSent = true;
    });
    if (ok != null) Future.delayed(const Duration(milliseconds: 350), () => _otpFocus.requestFocus());
  }

  Future<void> _verify() async {
    if (_otp.text.length != 6) return;
    setState(() => _busy = true);
    final res = await guard(context, () => Api.instance.post('/auth/otp/verify', {'phone': _phone.text.replaceAll(RegExp(r'\D'), ''), 'otp': _otp.text}));
    if (res != null) {
      await Api.instance.saveSession(res['token'] as String, Map<String, dynamic>.from(res['user'] as Map));
      widget.onSignedIn();
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;
    final form = _form(context);
    if (wide) {
      // Web / desktop: video on the left, form on the right.
      return Scaffold(
        body: Row(children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              const LoopVideo('rider'),
              const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00283593), Color(0xCC283593)]))),
              Positioned(
                left: 48,
                right: 48,
                bottom: 56,
                child: Text('Fresh milk at your door\nby 7 AM, every morning.', style: Brand.display(40, color: Colors.white)),
              ),
            ]),
          ),
          SizedBox(width: 520, child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(48), child: form))),
        ]),
      );
    }
    return Scaffold(
      body: SingleChildScrollView(
        child: Column(children: [
          SizedBox(
            height: size.height * .42,
            child: Stack(fit: StackFit.expand, children: [
              const LoopVideo('rider'),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x33283593), Color(0x00F5F5F5), Brand.cream],
                    stops: [0, 0.55, 1],
                  ),
                ),
              ),
            ]),
          ),
          Transform.translate(offset: const Offset(0, -30), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: form)),
        ]),
      ),
    );
  }

  Widget _form(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FadeIn(child: Align(alignment: Alignment.centerLeft, child: BrandLogo(height: 54))),
        const SizedBox(height: 18),
        FadeIn(index: 1, child: Text(_otpSent ? 'Enter the code' : 'Welcome to Worli Dairy', style: Brand.display(30))),
        const SizedBox(height: 6),
        FadeIn(
          index: 2,
          child: Text(
            _otpSent ? 'We sent a 6-digit code to +91 ${_phone.text}.' : 'Sign in with your mobile number. No password needed.',
            style: const TextStyle(color: Brand.ink2, fontSize: 15, height: 1.4),
          ),
        ),
        const SizedBox(height: 22),
        AnimatedSwitcher(
          duration: Brand.medium,
          switchInCurve: Brand.ease,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(.15, 0), end: Offset.zero).animate(a), child: c),
          ),
          child: _otpSent ? _otpStep() : _phoneStep(),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : (_otpSent ? _verify : _requestOtp),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          child: AnimatedSwitcher(
            duration: Brand.fast,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Text(_otpSent ? 'Verify and continue' : 'Send code', key: ValueKey(_otpSent)),
          ),
        ),
        if (_otpSent)
          TextButton(
            onPressed: () => setState(() {
              _otpSent = false;
              _otp.clear();
            }),
            child: const Text('Change number'),
          ),
        const SizedBox(height: 10),
        const Notice('Demo mode: the code is always 123456. Admin 9000000001 · Rider 9000000011 · Customer 9100000001.',
            color: Colors.blue, icon: Icons.info_outline, margin: EdgeInsets.zero),
        const SizedBox(height: 20),
      ]),
    );
  }

  Widget _phoneStep() => TextField(
        key: const ValueKey('phone'),
        controller: _phone,
        keyboardType: TextInputType.phone,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 1),
        onSubmitted: (_) => _requestOtp(),
        decoration: InputDecoration(
          labelText: 'Mobile number',
          prefixText: '+91  ',
          errorText: _phoneError,
          prefixIcon: const Icon(Icons.phone_iphone),
        ),
      );

  Widget _otpStep() => Stack(key: const ValueKey('otp'), children: [
        // Invisible field that owns the keyboard; the boxes just draw its value.
        Opacity(
          opacity: 0,
          child: TextField(
            controller: _otp,
            focusNode: _otpFocus,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            onChanged: (v) {
              setState(() {});
              if (v.length == 6) _verify();
            },
          ),
        ),
        GestureDetector(
          onTap: () => _otpFocus.requestFocus(),
          child: Row(children: [
            for (var i = 0; i < 6; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: AnimatedContainer(
                  duration: Brand.fast,
                  height: 58,
                  transform: Matrix4.translationValues(0, i < _otp.text.length ? -3 : 0, 0),
                  decoration: BoxDecoration(
                    color: Brand.paper,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: i == _otp.text.length ? Brand.blue : (i < _otp.text.length ? Brand.ink : Brand.line),
                      width: i == _otp.text.length ? 2 : 1.5,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(i < _otp.text.length ? _otp.text[i] : '', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ]),
        ),
      ]);
}
