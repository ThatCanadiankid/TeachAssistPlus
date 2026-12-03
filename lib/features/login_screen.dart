import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/theme.dart';
import '../app/widgets.dart';
import '../ta/ta_client.dart';

/// Login. Shown when signed out after setup, or pushed on top of the course
/// list when TeachAssist ended the session ([isReauth]).
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, this.isReauth = false});
  final bool isReauth;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final colors = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: Blobs(style: BlobStyle.login)),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isReauth)
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                      const SizedBox(height: 24),
                      const AppLogo(),
                      const SizedBox(height: 28),
                      Text(isReauth ? 'Welcome back' : 'Your marks,\nminus the mess.', style: text.headlineMedium),
                      const SizedBox(height: 10),
                      Text(
                        'Log in with your YRDSB TeachAssist student number and password.',
                        style: text.bodyMedium?.copyWith(color: colors.muted),
                      ),
                      if (app.loginMessage != null && isReauth) ...[
                        const SizedBox(height: 16),
                        LoginNotice(app.loginMessage!),
                      ],
                      const SizedBox(height: 28),
                      LoginForm(
                        rememberByDefault: isReauth ? app.passwordRemembered : true,
                        showDemo: !isReauth,
                        onSuccess: () {
                          if (isReauth) Navigator.of(context).pop();
                        },
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Unofficial app, not affiliated with YRDSB or the TeachAssist Foundation. '
                        'Your password only ever goes to TeachAssist.',
                        style: text.bodySmall?.copyWith(color: colors.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Student number, password, "Remember me" and the login button.
class LoginForm extends StatefulWidget {
  const LoginForm({
    super.key,
    this.onSuccess,
    this.onDemo,
    this.showDemo = true,
    this.rememberByDefault = true,
  });

  final VoidCallback? onSuccess;

  /// Called after switching to the demo account (defaults to just switching).
  final VoidCallback? onDemo;
  final bool showDemo;
  final bool rememberByDefault;

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _passFocus = FocusNode();
  late bool _remember = widget.rememberByDefault;
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final app = AppScope.read(context);
    _user.text = app.savedUsername ?? app.previousUsername ?? '';
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final user = _user.text.trim();
    final pass = _pass.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Enter your student number and password.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.read(context).login(user, pass, remember: _remember);
      widget.onSuccess?.call();
    } on TaException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _user,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            decoration: const InputDecoration(
              labelText: 'Student number',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
            onSubmitted: (_) => _passFocus.requestFocus(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _pass,
            focusNode: _passFocus,
            enabled: !_busy,
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 14),
          _RememberMe(
            value: _remember,
            onChanged: _busy ? null : (v) => setState(() => _remember = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                  )
                : const Text('Log in'),
          ),
          if (widget.showDemo) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        await AppScope.read(context).startDemo();
                        widget.onDemo?.call();
                      },
                child: const Text('Just looking? Try the demo'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RememberMe extends StatelessWidget {
  const _RememberMe({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      radius: 18,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Remember me', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  'Keeps your password encrypted on this phone so the app can log back in '
                  'when TeachAssist signs you out, and check for new marks.',
                  style: TextStyle(fontSize: 12, color: colors.muted, height: 1.35),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class LoginNotice extends StatelessWidget {
  const LoginNotice(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Palette.coral.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline_rounded, color: Palette.coral, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(message, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );
}
