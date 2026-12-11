import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'protocol.dart';
import 'services.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onFinished});
  final VoidCallback onFinished;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..forward();

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) widget.onFinished();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ScaleTransition(
            scale: CurvedAnimation(parent: _controller, curve: Curves.elasticOut),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: appBlue.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: const Icon(Icons.shield_rounded,
                      size: 56, color: appBlue),
                ),
                const SizedBox(height: 18),
                Text('Alarme ESP32',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Text('Sécurité par SMS'),
              ],
            ),
          ),
        ),
      );
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.preferences,
    required this.passwords,
    required this.sms,
    required this.onFinished,
  });

  final SharedPreferences preferences;
  final PasswordStore passwords;
  final SmsGateway sms;
  final VoidCallback onFinished;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _phone = TextEditingController(text: '+216');
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _phoneForm = GlobalKey<FormState>();
  List<SimInfo> _sims = <SimInfo>[];
  int? _selectedSimId;
  int _step = 0;
  bool _busy = false;
  bool _showPassword = false;
  String? _permissionMessage;
  String? _simMessage;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _loadSims() async {
    setState(() {
      _busy = true;
      _simMessage = null;
    });
    try {
      if (!await Permission.phone.isGranted) {
        final permission = await Permission.phone.request();
        if (!permission.isGranted) {
          setState(() {
            _simMessage = 'La permission Téléphone est nécessaire pour afficher les opérateurs et choisir la SIM.';
            _busy = false;
          });
          return;
        }
      }
      final sims = await widget.sms.getSims();
      if (!mounted) return;
      setState(() {
        final current = _selectedSimId;
        _sims = sims;
        if (sims.isNotEmpty &&
            !sims.any((sim) => sim.subscriptionId == current)) {
          _selectedSimId = sims.first.subscriptionId;
        }
        _busy = false;
        if (sims.isEmpty) _simMessage = 'Aucune SIM active détectée sur cet appareil.';
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _simMessage = error.message ?? 'Lecture des SIM impossible.';
          _busy = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _simMessage = 'Lecture des SIM impossible : $error';
          _busy = false;
        });
      }
    }
  }

  void _showError(String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _next() async {
    if (_busy) return;
    if (_step == 1) {
      final error = PasswordStore.validatePassword(_password.text);
      if (error != null) return _showError(error);
      if (_password.text != _confirm.text) {
        return _showError('Les mots de passe ne correspondent pas.');
      }
      setState(() => _busy = true);
      try {
        await widget.passwords.setPassword(_password.text);
      } catch (error) {
        _showError("Impossible d'enregistrer le mot de passe : $error");
        setState(() => _busy = false);
        return;
      }
      setState(() => _busy = false);
    }
    if (_step == 2) {
      if (!_phoneForm.currentState!.validate()) return;
      final number = normalizeEsp32Number(_phone.text);
      await widget.preferences.setString('esp32_number', number);
      await widget.sms.setTrustedNumber(number);
    }
    if (_step == 3 && _selectedSimId != null) {
      await widget.preferences.setInt('sim_subscription_id', _selectedSimId!);
    }
    if (_step == 4) {
      await _requestPermissions();
      if (_permissionMessage != null) return;
    }
    if (_step == 5) {
      widget.onFinished();
      return;
    }
    setState(() => _step++);
  }

  Future<void> _requestPermissions() async {
    setState(() => _busy = true);
    try {
      final smsStatus = await Permission.sms.request();
      final phoneStatus = await Permission.phone.request();
      await Permission.notification.request();
      if (!smsStatus.isGranted || !phoneStatus.isGranted) {
        setState(() {
          _permissionMessage =
              'Les permissions SMS et téléphone sont nécessaires pour envoyer les commandes et choisir la SIM.';
          _busy = false;
        });
        return;
      }
      setState(() {
        _permissionMessage = null;
        _busy = false;
      });
      await _loadSims();
    } catch (error) {
      setState(() {
        _permissionMessage = 'Demande de permission impossible : $error';
        _busy = false;
      });
    }
  }

  Widget _stepBody() {
    switch (_step) {
      case 0:
        return _IntroStep(onStart: _next);
      case 1:
        return _PasswordStep(
          password: _password,
          confirm: _confirm,
          visible: _showPassword,
          onToggle: () => setState(() => _showPassword = !_showPassword),
        );
      case 2:
        return _PhoneStep(controller: _phone, formKey: _phoneForm);
      case 3:
        return _SimStep(
          sims: _sims,
          selectedId: _selectedSimId,
          onSelected: (id) => setState(() => _selectedSimId = id),
          onRefresh: _loadSims,
          message: _simMessage,
          busy: _busy,
        );
      case 4:
        return _PermissionsStep(
          message: _permissionMessage,
          onRequest: _requestPermissions,
          busy: _busy,
        );
      default:
        return _ConfirmStep(
          number: _phone.text,
          sim: _sims.where((item) => item.subscriptionId == _selectedSimId)
              .firstOrNull,
        );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: _step == 0
            ? null
            : AppBar(
                leading: IconButton(
                  onPressed: _step == 1 ? null : () => setState(() => _step--),
                  icon: const Icon(Icons.arrow_back),
                ),
                title: Text('Configuration ${_step + 1}/6'),
              ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    if (_step > 0) ...[
                      LinearProgressIndicator(
                        value: (_step + 1) / 6,
                        color: appBlue,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      const SizedBox(height: 24),
                    ],
                    Expanded(child: SingleChildScrollView(child: _stepBody())),
                    const SizedBox(height: 18),
                    if (_step > 0)
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _busy ? null : _next,
                          child: _busy
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : Text(_step == 5 ? "Commencer" : "Continuer"),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _IntroStep extends StatelessWidget {
  const _IntroStep({required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.shield_rounded, color: appBlue, size: 70),
          const SizedBox(height: 20),
          Text('Bienvenue', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          const Text(
            'Pilotez votre alarme ESP32 par SMS, avec une protection locale par mot de passe.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 30),
          FilledButton(onPressed: onStart, child: const Text('Configurer')),
        ],
      );
}

class _PasswordStep extends StatelessWidget {
  const _PasswordStep({
    required this.password,
    required this.confirm,
    required this.visible,
    required this.onToggle,
  });
  final TextEditingController password;
  final TextEditingController confirm;
  final bool visible;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Créer un mot de passe',
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('Au moins 4 caractères. Il reste sur cet appareil.'),
          const SizedBox(height: 22),
          TextField(
            controller: password,
            obscureText: !visible,
            decoration: InputDecoration(
              labelText: 'Mot de passe',
              suffixIcon: IconButton(
                onPressed: onToggle,
                icon: Icon(visible ? Icons.visibility_off : Icons.visibility),
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: confirm,
            obscureText: !visible,
            decoration: const InputDecoration(labelText: 'Confirmer'),
          ),
        ],
      );
}

class _PhoneStep extends StatelessWidget {
  const _PhoneStep({required this.controller, required this.formKey});
  final TextEditingController controller;
  final GlobalKey<FormState> formKey;

  @override
  Widget build(BuildContext context) => Form(
        key: formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Numéro de l’ESP32',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text('Entrez le numéro de la SIM Tunisie Telecom installée dans le SIM800L.'),
            const SizedBox(height: 22),
            TextFormField(
              controller: controller,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[+\d\s-]'))],
              decoration: const InputDecoration(
                labelText: 'Numéro tunisien',
                hintText: '+21612345678',
              ),
              validator: (value) => validateEsp32Number(value ?? ''),
            ),
          ],
        ),
      );
}

class _SimStep extends StatelessWidget {
  const _SimStep({
    required this.sims,
    required this.selectedId,
    required this.onSelected,
    required this.onRefresh,
    required this.message,
    required this.busy,
  });
  final List<SimInfo> sims;
  final int? selectedId;
  final ValueChanged<int?> onSelected;
  final VoidCallback onRefresh;
  final String? message;
  final bool busy;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choisir la SIM', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('Les SMS seront envoyés depuis l’abonnement sélectionné.'),
          const SizedBox(height: 18),
          if (sims.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    const Icon(Icons.sim_card_alert_outlined, color: appOrange),
                    const SizedBox(height: 8),
                    const Text('Aucune SIM détectée. Vous pourrez réessayer dans les paramètres.'),
                    TextButton.icon(
                      onPressed: busy ? null : onRefresh,
                      icon: busy
                          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh),
                      label: Text(busy ? 'Recherche…' : 'Autoriser / rechercher'),
                    ),
                    if (message != null)
                      Text(message!, textAlign: TextAlign.center, style: const TextStyle(color: appOrange)),
                  ],
                ),
              ),
            )
          else
            ...sims.map((sim) => RadioListTile<int>(
                  value: sim.subscriptionId,
                  groupValue: selectedId,
                  onChanged: sim.ready ? onSelected : null,
                  title: Text('SIM ${sim.slot} · ${sim.operatorName}'),
                  subtitle: Text('${sim.displayName} · ${sim.ready ? "Prête" : "Non disponible"}'),
                )),
        ],
      );
}

class _PermissionsStep extends StatelessWidget {
  const _PermissionsStep({
    required this.message,
    required this.onRequest,
    required this.busy,
  });
  final String? message;
  final VoidCallback onRequest;
  final bool busy;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Permissions SMS', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 10),
          const Text('Android demandera les permissions nécessaires pour envoyer les commandes, sélectionner une SIM et recevoir les réponses de l’ESP32.'),
          const SizedBox(height: 22),
          const ListTile(
            leading: Icon(Icons.sms_outlined, color: appBlue),
            title: Text('SMS et état des SIM'),
            subtitle: Text('Utilisés uniquement pour cette communication.'),
          ),
          if (message != null) ...[
            const SizedBox(height: 12),
            Text(message!, style: const TextStyle(color: appRed)),
            TextButton(
              onPressed: openAppSettings,
              child: const Text('Ouvrir les paramètres Android'),
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : onRequest,
            icon: const Icon(Icons.security),
            label: const Text('Autoriser les permissions'),
          ),
        ],
      );
}

class _ConfirmStep extends StatelessWidget {
  const _ConfirmStep({required this.number, required this.sim});
  final String number;
  final SimInfo? sim;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Tout est prêt', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 18),
          Card(
            child: Column(
              children: [
                ListTile(title: const Text('Alarme ESP32'), subtitle: Text(number)),
                ListTile(
                  title: const Text('SIM sélectionnée'),
                  subtitle: Text(sim == null
                      ? 'À configurer lorsqu’une SIM sera disponible'
                      : 'SIM ${sim!.slot} · ${sim!.operatorName}'),
                ),
                const ListTile(
                  title: Text('Réseau'),
                  subtitle: Text('Tunisie Telecom · commandes par SMS'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text('Aucun SMS ne sera envoyé avant que vous choisissiez une commande.'),
        ],
      );
}

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({
    super.key,
    required this.preferences,
    required this.passwords,
    required this.onUnlocked,
    required this.onReset,
  });
  final SharedPreferences preferences;
  final PasswordStore passwords;
  final VoidCallback onUnlocked;
  final Future<void> Function() onReset;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _password = TextEditingController();
  final _auth = LocalAuthentication();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometrics());
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final verified = await widget.passwords.verify(_password.text);
      if (verified) {
        widget.onUnlocked();
      } else {
        setState(() => _error = 'Mot de passe incorrect.');
      }
    } catch (error) {
      setState(() => _error = 'Déverrouillage impossible : $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tryBiometrics() async {
    if (widget.preferences.getBool('biometric_enabled') != true) return;
    try {
      if (!await _auth.isDeviceSupported()) return;
      final authenticated = await _auth.authenticate(
        localizedReason: 'Déverrouiller Alarme ESP32',
        options: const AuthenticationOptions(biometricOnly: true),
      );
      if (authenticated && mounted) widget.onUnlocked();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = 'Biométrie indisponible : ${error.message}');
    }
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Réinitialiser complètement ?'),
        content: const Text('Cette action efface le mot de passe, le numéro ESP32, la SIM choisie et tout l’historique local. Elle est irréversible.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: appRed),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Tout effacer'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await widget.onReset();
      } catch (error) {
        if (mounted) {
          setState(() => _error = 'Réinitialisation impossible : $error');
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.all(26),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_rounded, size: 64, color: appBlue),
                  const SizedBox(height: 18),
                  Text('Alarme ESP32',
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  const Text('Entrez votre mot de passe pour continuer.'),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    onSubmitted: (_) => _unlock(),
                    decoration: const InputDecoration(labelText: 'Mot de passe'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: appRed)),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy ? null : _unlock,
                      child: _busy
                          ? const CircularProgressIndicator()
                          : const Text('Déverrouiller'),
                    ),
                  ),
                  if (widget.preferences.getBool('biometric_enabled') == true)
                    TextButton.icon(
                      onPressed: _tryBiometrics,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Utiliser la biométrie'),
                    ),
                  TextButton(
                    onPressed: _reset,
                    child: const Text('Réinitialiser complètement'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
