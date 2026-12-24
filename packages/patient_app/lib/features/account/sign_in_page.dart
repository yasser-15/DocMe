import 'dart:ui' show PlatformDispatcher;

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../app/text_field.dart';

/// Sign in, or create an account.
class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.auth});

  final AuthRepository auth;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _email.text.trim();
    final password = _password.text;
    final name = _name.text.trim();
    if (email.isEmpty || password.isEmpty || (_creating && name.isEmpty)) {
      setState(() => _error = 'Fill in every field.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = _creating
        ? await widget.auth.signUp(
            email: email,
            password: password,
            fullName: name,
            countryCode: PlatformDispatcher.instance.locale.countryCode ?? 'UG',
          )
        : await widget.auth.signIn(email: email, password: password);
    // On success the app has already replaced this page.
    if (result case Ok()) TextInput.finishAutofillContext();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _error = failure.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final error = _error;
    return GlassScaffold(
      background: const DocMeBackdrop(),
      backgroundColor: tokens.canvas,
      statusBarStyle: GlassStatusBarStyle.auto,
      body: DocMePage(
        maxWidth: 440,
        children: [
          const SizedBox(height: 48),
          Semantics(
            header: true,
            child: Text(
              _creating ? 'Create your account' : 'Welcome to DocMe',
              style: TextStyle(
                fontSize: 32,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: -1.2,
                color: tokens.ink,
              ),
            ),
          ),
          const SizedBox(height: 28),
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                if (_creating)
                  DocMeTextField(
                    controller: _name,
                    label: 'Full name',
                    autofill: AutofillHints.name,
                    keyboard: TextInputType.name,
                    capitalization: TextCapitalization.words,
                  ),
                DocMeTextField(
                  controller: _email,
                  label: 'Email',
                  autofill: AutofillHints.email,
                  keyboard: TextInputType.emailAddress,
                ),
                DocMeTextField(
                  controller: _password,
                  label: 'Password',
                  autofill: _creating
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                  obscure: true,
                  onSubmitted: _submit,
                ),
              ],
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(
                    fontSize: 15,
                    color: tokens.accent(DocMeAccent.emergency),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
          DocMeButton(
            label: _busy
                ? 'One moment…'
                : _creating
                ? 'Create account'
                : 'Sign in',
            onTap: _busy ? null : _submit,
          ),
          const SizedBox(height: 12),
          DocMeButton.quiet(
            context,
            label: _creating
                ? 'I already have an account'
                : 'Create an account',
            onTap: _busy
                ? null
                : () => setState(() {
                    _creating = !_creating;
                    _error = null;
                  }),
          ),
        ],
      ),
    );
  }
}
