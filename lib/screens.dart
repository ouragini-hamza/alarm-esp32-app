import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app.dart';
import 'protocol.dart';
import 'services.dart';
import 'setup_screens.dart';

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    required this.preferences,
    required this.passwords,
    required this.sms,
    required this.darkMode,
    required this.onDarkModeChanged,
    required this.onLock,
    required this.onReset,
  });

  final SharedPreferences preferences;
  final PasswordStore passwords;
  final SmsGateway sms;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;
  final VoidCallback onLock;
  final Future<void> Function() onReset;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: IndexedStack(
            index: _tab,
            children: [
              DashboardScreen(
                preferences: widget.preferences,
                sms: widget.sms,
                onHistory: () => setState(() => _tab = 1),
                onSettings: () => setState(() => _tab = 2),
                onLock: widget.onLock,
              ),
              HistoryScreen(
                preferences: widget.preferences,
                onBack: () => setState(() => _tab = 0),
              ),
              SettingsScreen(
                preferences: widget.preferences,
                passwords: widget.passwords,
                sms: widget.sms,
                darkMode: widget.darkMode,
                onDarkModeChanged: widget.onDarkModeChanged,
                onLock: widget.onLock,
                onReset: widget.onReset,
              ),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (index) => setState(() => _tab = index),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Accueil'),
            NavigationDestination(icon: Icon(Icons.history), label: 'Historique'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Paramètres'),
          ],
        ),
      );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.preferences,
    required this.sms,
    required this.onHistory,
    required this.onSettings,
    required this.onLock,
  });
  final SharedPreferences preferences;
  final SmsGateway sms;
  final VoidCallback onHistory;
  final VoidCallback onSettings;
  final VoidCallback onLock;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

void _afficherPopup(
  BuildContext context,
  String titre,
  String message,
  IconData icone,
  Color couleur,
) {
  showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: const Color(0xFF1A2029),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icone, size: 60, color: couleur),
            const SizedBox(height: 16),
            Text(
              titre,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: couleur,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: couleur),
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('OK'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DashboardScreenState extends State<DashboardScreen> {
  StreamSubscription<IncomingSms>? _smsSubscription;
  AlarmStatus _status = AlarmStatus.unknown;
  DateTime? _statusUpdated;
  bool _sending = false;
  bool _waitingForStatus = false;
  List<SimInfo> _sims = <SimInfo>[];
  Timer? _ticker;
  late SmsHistory _records;

  @override
  void initState() {
    super.initState();
    _records = SmsHistory(widget.preferences);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _smsSubscription = widget.sms.incoming.listen(
      _handleIncoming,
      onError: (Object error) {
        if (mounted) _show('Réception SMS indisponible : $error', appRed);
      },
    );
    _initialize();
  }

  Future<void> _initialize() async {
    final number = widget.preferences.getString('esp32_number') ?? '';
    try {
      await widget.sms.setTrustedNumber(number);
      final pending = await widget.sms.takePendingSms();
      for (final sms in pending) {
        await _handleIncoming(sms);
      }
      final sims = await widget.sms.getSims();
      if (mounted) setState(() => _sims = sims);
    } catch (error) {
      if (mounted) _show('Initialisation SMS impossible : $error', appRed);
    }
  }

  @override
  void dispose() {
    _smsSubscription?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  void _show(String message, [Color color = appBlue]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: color,
      ));
  }

  String _digits(String value) => value.replaceAll(RegExp(r'\D'), '');

  bool _fromEsp32(String sender) {
    final expected = _digits(widget.preferences.getString('esp32_number') ?? '');
    final actual = _digits(sender);
    return expected.isNotEmpty &&
        actual.isNotEmpty &&
        (actual.endsWith(expected) || expected.endsWith(actual));
  }

  Future<void> _handleIncoming(IncomingSms sms) async {
    if (!_fromEsp32(sms.address)) return;
    final parsed = SmsProtocol.parse(sms.body);
    try {
      await _records.add(
        number: sms.address,
        body: sms.body,
        outgoing: false,
        category: _category(parsed),
        date: sms.timestamp,
      );
    } catch (error) {
      if (mounted) _show(error.toString(), appRed);
    }
    try {
      if (parsed.kind == ReplyKind.balance || parsed.kind == ReplyKind.alert) {
        await widget.preferences.setString('last_balance', sms.body);
      }
      if (parsed.kind == ReplyKind.recharge) {
        await widget.preferences.setString('last_recharge', sms.body);
      }
    } catch (error) {
      if (mounted) _show('Impossible de sauvegarder la réponse SMS : $error', appRed);
    }
    if (!mounted) return;
    setState(() {
      if (parsed.status != null) {
        _status = parsed.status!;
        _statusUpdated = sms.timestamp;
        _waitingForStatus = false;
      }
    });
    final upperBody = sms.body.toUpperCase();
    if (parsed.kind == ReplyKind.recharge) {
      final succeeded = upperBody.contains('RECHARGE OK');
      _afficherPopup(
        context,
        succeeded ? 'Recharge réussie' : 'Recharge échouée',
        sms.body,
        succeeded ? Icons.check_circle : Icons.error,
        succeeded ? appGreen : appRed,
      );
    } else if (parsed.kind == ReplyKind.status) {
      final active = parsed.status == AlarmStatus.active;
      _afficherPopup(
        context,
        active ? 'Alarme activée' : 'Alarme désactivée',
        sms.body,
        active ? Icons.shield : Icons.gpp_bad,
        active ? appGreen : appRed,
      );
    } else if (parsed.kind == ReplyKind.balance) {
      _afficherPopup(
        context,
        'Solde',
        sms.body,
        Icons.account_balance_wallet,
        const Color(0xFF7C3AED),
      );
    } else if (parsed.kind == ReplyKind.alert &&
        (widget.preferences.getBool('notifications_enabled') ?? true)) {
      if (widget.preferences.getBool('vibration_enabled') ?? true) {
        HapticFeedback.heavyImpact();
      }
      _show(sms.body, appRed);
    }
  }

  String _category(SmsReply reply) => switch (reply.kind) {
        ReplyKind.status => 'Commande',
        ReplyKind.balance => 'Solde',
        ReplyKind.recharge => 'Recharge',
        ReplyKind.alert => 'Alerte',
        ReplyKind.help => 'Aide',
        ReplyKind.unknown => 'SMS',
      };

  Future<void> _send(String command) async {
    final cooldown = widget.sms.cooldownSeconds(command);
    if (cooldown > 0) {
      _show('Patientez encore $cooldown s avant cette action.', appOrange);
      return;
    }
    final number = widget.preferences.getString('esp32_number') ?? '';
    final subscriptionId =
        widget.preferences.getInt('sim_subscription_id') ?? -1;
    if (validateEsp32Number(number) != null) {
      _show('Le numéro de l’ESP32 doit être configuré dans les paramètres.', appOrange);
      return;
    }
    final sim = _sims.where((item) => item.subscriptionId == subscriptionId).firstOrNull;
    if (sim == null || !sim.ready) {
      _show('Aucune SIM active sélectionnée. Vérifiez la SIM dans les paramètres.', appOrange);
      return;
    }
    setState(() {
      _sending = true;
      if (command == 'ETAT') {
        _waitingForStatus = true;
        _status = AlarmStatus.unknown;
      }
    });
    try {
      await widget.sms.send(
        command: command,
        number: number,
        body: command,
        subscriptionId: subscriptionId,
        transport: widget.preferences.getString('sms_transport') ?? 'flutter_sms_plus',
      );
      if (command == 'ETAT') {
        Future<void>.delayed(const Duration(seconds: 15), () {
          if (mounted && _waitingForStatus) {
            setState(() {
              _waitingForStatus = false;
              _status = AlarmStatus.unknown;
            });
            _show('Aucune réponse de l’ESP32 après 15 secondes.', appOrange);
          }
        });
      }
      try {
        await _records.add(
          number: number,
          body: command,
          outgoing: true,
          category: 'Commande',
          date: DateTime.now(),
          simSlot: sim.slot,
        );
      } catch (error) {
        _show('SMS envoyé, mais impossible de garder l’historique : $error', appRed);
      }
      if (command == 'ACTIVER' ||
          command == 'DESACTIVER' ||
          command.startsWith('R:')) {
        HapticFeedback.mediumImpact();
      }
      _show('SMS envoyé via SIM ${sim.slot}.');
    } on PlatformException catch (error) {
      if (command == 'ETAT') _waitingForStatus = false;
      _show(error.message ?? "Échec de l'envoi SMS.", appRed);
    } on SmsCooldownException catch (error) {
      if (command == 'ETAT') _waitingForStatus = false;
      _show(error.toString(), appOrange);
    } catch (error) {
      if (command == 'ETAT') _waitingForStatus = false;
      _show("Échec de l'envoi SMS : $error", appRed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _requestRecharge() async {
    final code = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Code de recharge'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: code,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: '8 à 20 chiffres'),
            validator: (value) => SmsProtocol.validateRechargeCode(value ?? ''),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Continuer'),
          ),
        ],
      ),
    );
    if (accepted != true) {
      code.dispose();
      return;
    }
    final command = SmsProtocol.rechargeCommand(code.text);
    code.dispose();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer la recharge'),
        content: Text('Envoyer la commande $command à ${widget.preferences.getString('esp32_number')} ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Envoyer'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _send(command);
  }

  int _remaining(String command) {
    return widget.sms.cooldownSeconds(command);
  }

  String get _statusText => switch (_status) {
        AlarmStatus.active => 'ACTIVE',
        AlarmStatus.inactive => 'DÉSACTIVÉE',
        AlarmStatus.unknown => 'INCONNU',
      };

  Color get _statusColor => switch (_status) {
        AlarmStatus.active => appGreen,
        AlarmStatus.inactive => appOrange,
        AlarmStatus.unknown => Colors.grey,
      };

  @override
  Widget build(BuildContext context) {
    final number = widget.preferences.getString('esp32_number') ?? 'Numéro non défini';
    final recent = _records.records.take(5).toList();
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          floating: true,
          title: const Text('Alarme ESP32'),
          actions: [
            IconButton(tooltip: 'Paramètres', onPressed: widget.onSettings, icon: const Icon(Icons.settings_outlined)),
            IconButton(tooltip: 'Verrouiller', onPressed: widget.onLock, icon: const Icon(Icons.lock_outline)),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          sliver: SliverList.list(children: [
            Text('Centrale : $number', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 16),
            _StatusCard(
              status: _statusText,
              color: _statusColor,
              waiting: _waitingForStatus,
              updated: _statusUpdated,
            ),
            const SizedBox(height: 18),
            Text('Commandes', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.65,
              children: [
                _CommandTile(label: 'État', icon: Icons.sync, color: appBlue, cooldown: _remaining('ETAT'), busy: _sending, onTap: () => _send('ETAT')),
                _CommandTile(label: 'Solde', icon: Icons.account_balance_wallet_outlined, color: appPurple, cooldown: _remaining('SOLDE'), busy: _sending, onTap: () => _send('SOLDE')),
                _CommandTile(label: 'Activer', icon: Icons.shield_outlined, color: appGreen, cooldown: _remaining('ACTIVER'), busy: _sending, onTap: () => _send('ACTIVER')),
                _CommandTile(label: 'Désactiver', icon: Icons.shield_moon_outlined, color: appRed, cooldown: _remaining('DESACTIVER'), busy: _sending, onTap: () => _send('DESACTIVER')),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _requestRecharge,
              icon: const Icon(Icons.add_card),
              label: const Text('Recharger'),
            ),
            TextButton.icon(
              onPressed: () => _send('HELP'),
              icon: const Icon(Icons.help_outline),
              label: const Text('Envoyer HELP'),
            ),
            const SizedBox(height: 18),
            _InfoCard(
              title: 'Dernier solde',
              text: widget.preferences.getString('last_balance') ?? 'Aucune réponse reçue',
              icon: Icons.account_balance_wallet,
              color: appPurple,
            ),
            const SizedBox(height: 10),
            _InfoCard(
              title: 'Dernière recharge',
              text: widget.preferences.getString('last_recharge') ?? 'Aucune recharge enregistrée',
              icon: Icons.receipt_long,
              color: appOrange,
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('SMS récents', style: Theme.of(context).textTheme.titleLarge),
                TextButton(onPressed: widget.onHistory, child: const Text('Tout voir')),
              ],
            ),
            if (recent.isEmpty)
              const Card(child: ListTile(title: Text('Aucun SMS pour le moment')))
            else
              ...recent.map((record) => _MessageTile(record: record)),
          ]),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.color,
    required this.waiting,
    required this.updated,
  });
  final String status;
  final Color color;
  final bool waiting;
  final DateTime? updated;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Row(
            children: [
              _PulseDot(color: color, active: status == 'ACTIVE'),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(status, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(waiting
                        ? 'En attente de réponse · 15 s maximum'
                        : updated == null
                            ? 'Dernière mise à jour : aucune'
                            : 'Mis à jour ${TimeOfDay.fromDateTime(updated!).format(context)}'),
                  ],
                ),
              ),
              if (waiting)
                const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
              else
                Icon(Icons.radio_button_checked, color: color),
            ],
          ),
        ),
      );
}

class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color, required this.active});
  final Color color;
  final bool active;
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: widget.active
            ? Tween<double>(begin: .45, end: 1).animate(_controller)
            : const AlwaysStoppedAnimation<double>(1),
        child: Container(width: 18, height: 18, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle, boxShadow: [BoxShadow(color: widget.color.withValues(alpha: .35), blurRadius: 16)])),
      );
}

class _CommandTile extends StatelessWidget {
  const _CommandTile({required this.label, required this.icon, required this.color, required this.cooldown, required this.busy, required this.onTap});
  final String label;
  final IconData icon;
  final Color color;
  final int cooldown;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _CommandTileStateful(
        label: label,
        icon: icon,
        color: color,
        cooldown: cooldown,
        busy: busy,
        onTap: onTap,
      );
}

class _CommandTileStateful extends StatefulWidget {
  const _CommandTileStateful({
    required this.label,
    required this.icon,
    required this.color,
    required this.cooldown,
    required this.busy,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final Color color;
  final int cooldown;
  final bool busy;
  final VoidCallback onTap;

  @override
  State<_CommandTileStateful> createState() => _CommandTileStatefulState();
}

class _CommandTileStatefulState extends State<_CommandTileStateful> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: widget.busy || widget.cooldown > 0 ? null : widget.onTap,
          onHighlightChanged: (value) => setState(() => _pressed = value),
          child: AnimatedScale(
            scale: _pressed ? .96 : 1,
            duration: const Duration(milliseconds: 120),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(widget.icon, color: widget.color, size: 28),
                  const SizedBox(width: 10),
                  Expanded(child: Text(widget.cooldown > 0 ? '${widget.label} · ${widget.cooldown}s' : widget.label, style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (widget.busy) const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.text, required this.icon, required this.color});
  final String title;
  final String text;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: Icon(icon, color: color),
          title: Text(title),
          subtitle: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      );
}

class _MessageTile extends StatelessWidget {
  const _MessageTile({required this.record});
  final Map<String, Object?> record;
  @override
  Widget build(BuildContext context) {
    final outgoing = record['outgoing'] == true;
    final date = DateTime.tryParse(record['date'] as String? ?? '');
    return Card(
      child: ListTile(
        leading: Icon(outgoing ? Icons.call_made : Icons.call_received, color: outgoing ? appBlue : appGreen),
        title: Text(record['body'] as String? ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${outgoing ? "Envoyé" : "Reçu"} · ${date == null ? "" : TimeOfDay.fromDateTime(date).format(context)}'),
      ),
    );
  }
}

enum HistoryFilter { all, sent, received, commands, alerts }

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.preferences, required this.onBack});
  final SharedPreferences preferences;
  final VoidCallback onBack;
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late final SmsHistory _history = SmsHistory(widget.preferences);
  HistoryFilter _filter = HistoryFilter.all;
  String _query = '';
  bool _loading = false;

  List<Map<String, Object?>> get _filtered {
    final q = _query.toLowerCase();
    return _history.records.where((entry) {
      final outgoing = entry['outgoing'] == true;
      final category = (entry['category'] as String? ?? '').toLowerCase();
      final matchesFilter = switch (_filter) {
        HistoryFilter.all => true,
        HistoryFilter.sent => outgoing,
        HistoryFilter.received => !outgoing,
        HistoryFilter.commands => category == 'commande',
        HistoryFilter.alerts => category == 'alerte',
      };
      return matchesFilter &&
          (q.isEmpty ||
              (entry['number'] as String? ?? '').toLowerCase().contains(q) ||
              (entry['body'] as String? ?? '').toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _export() async {
    try {
      final rows = <String>['date,direction,numero,type,message'];
      for (final item in _filtered) {
        final cells = <Object?>[
          item['date'],
          item['outgoing'] == true ? 'envoye' : 'recu',
          item['number'],
          item['category'],
          item['body'],
        ].map((value) {
          final text = '$value'.replaceAll('"', '""');
          return '"$text"';
        });
        rows.add(cells.join(','));
      }
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}${Platform.pathSeparator}alarme-esp32-historique.csv');
      await file.writeAsString(rows.join('\r\n'), flush: true);
      await Share.shareXFiles([XFile(file.path)], subject: 'Historique Alarme ESP32');
    } catch (error) {
      _showError('Export impossible : $error');
    }
  }

  Future<void> _clear() async {
    final okay = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Effacer l’historique ?'),
        content: const Text('Tous les SMS enregistrés localement seront supprimés.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Effacer')),
        ],
      ),
    );
    if (okay != true) return;
    try {
      await _history.clear();
      setState(() {});
    } catch (error) {
      _showError(error.toString());
    }
  }

  void _showError(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final records = _filtered;
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _loading = true);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (mounted) setState(() => _loading = false);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverAppBar(
            floating: true,
            title: const Text('Historique'),
            actions: [
              IconButton(tooltip: 'Exporter CSV', onPressed: _export, icon: const Icon(Icons.file_download_outlined)),
              IconButton(tooltip: 'Effacer', onPressed: _clear, icon: const Icon(Icons.delete_outline)),
            ],
          ),
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverList.list(children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Rechercher par numéro ou texte'),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: HistoryFilter.values.map((filter) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(switch (filter) {
                        HistoryFilter.all => 'Tous',
                        HistoryFilter.sent => 'Envoyés',
                        HistoryFilter.received => 'Reçus',
                        HistoryFilter.commands => 'Commandes',
                        HistoryFilter.alerts => 'Alertes',
                      }),
                      selected: filter == _filter,
                      onSelected: (_) => setState(() => _filter = filter),
                    ),
                  )).toList(),
                ),
              ),
              const SizedBox(height: 12),
              if (_loading) const LinearProgressIndicator(),
              if (records.isEmpty)
                const Card(child: ListTile(title: Text('Aucun SMS ne correspond à ce filtre.')))
              else
                ...records.map((record) => _HistoryTile(record: record)),
            ]),
          ),
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.record});
  final Map<String, Object?> record;
  @override
  Widget build(BuildContext context) {
    final outgoing = record['outgoing'] == true;
    final date = DateTime.tryParse(record['date'] as String? ?? '');
    final isAlert = record['category'] == 'Alerte';
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: (isAlert ? appRed : outgoing ? appBlue : appGreen).withValues(alpha: .15),
          child: Icon(isAlert ? Icons.warning_amber : outgoing ? Icons.call_made : Icons.call_received, color: isAlert ? appRed : outgoing ? appBlue : appGreen),
        ),
        title: Text(record['body'] as String? ?? ''),
        subtitle: Text('${outgoing ? "Envoyé" : "Reçu"} · ${record['number'] ?? ""}\n${date == null ? "" : date.toLocal()}'),
        isThreeLine: true,
        trailing: Chip(label: Text(record['category'] as String? ?? 'SMS')),
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.preferences,
    required this.passwords,
    required this.sms,
    required this.darkMode,
    required this.onDarkModeChanged,
    required this.onLock,
    required this.onReset,
  });
  final SharedPreferences preferences;
  final PasswordStore passwords;
  final SmsGateway sms;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;
  final VoidCallback onLock;
  final Future<void> Function() onReset;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<SimInfo> _sims = <SimInfo>[];

  @override
  void initState() {
    super.initState();
    _loadSims();
  }

  Future<void> _loadSims() async {
    try {
      final sims = await widget.sms.getSims();
      if (mounted) setState(() => _sims = sims);
    } catch (error) {
      if (mounted) _message('Lecture des SIM impossible : $error', appRed);
    }
  }

  void _message(String text, [Color color = appBlue]) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: color));

  Future<void> _editNumber() async {
    final controller = TextEditingController(text: widget.preferences.getString('esp32_number') ?? '');
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Numéro de l’ESP32'),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            keyboardType: TextInputType.phone,
            validator: (value) => validateEsp32Number(value ?? ''),
            decoration: const InputDecoration(labelText: '+216XXXXXXXX'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, true);
          }, child: const Text('Enregistrer')),
        ],
      ),
    );
    if (saved == true) {
      try {
          final number = normalizeEsp32Number(controller.text);
          await widget.preferences.setString('esp32_number', number);
          await widget.sms.setTrustedNumber(number);
        if (mounted) setState(() {});
      } catch (error) {
        _message('Enregistrement impossible : $error', appRed);
      }
    }
    controller.dispose();
  }

  Future<void> _changePassword() async {
    final oldPassword = TextEditingController();
    final newPassword = TextEditingController();
    final confirm = TextEditingController();
    final form = GlobalKey<FormState>();
    final changed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Changer le mot de passe'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(controller: oldPassword, obscureText: true, decoration: const InputDecoration(labelText: 'Mot de passe actuel')),
              TextFormField(controller: newPassword, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau mot de passe'), validator: (value) => PasswordStore.validatePassword(value ?? '')),
              TextFormField(controller: confirm, obscureText: true, decoration: const InputDecoration(labelText: 'Confirmer'), validator: (value) => value == newPassword.text ? null : 'Les mots de passe ne correspondent pas.'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, true);
          }, child: const Text('Modifier')),
        ],
      ),
    );
    if (changed == true) {
      try {
        if (!await widget.passwords.verify(oldPassword.text)) {
          _message('Mot de passe actuel incorrect.', appRed);
        } else {
          await widget.passwords.setPassword(newPassword.text);
          _message('Mot de passe modifié.');
        }
      } catch (error) {
        _message('Modification impossible : $error', appRed);
      }
    }
    oldPassword.dispose();
    newPassword.dispose();
    confirm.dispose();
  }

  Future<void> _setBiometrics(bool enabled) async {
    if (!enabled) {
      await widget.preferences.setBool('biometric_enabled', false);
      setState(() {});
      return;
    }
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported() || !await auth.canCheckBiometrics) {
        _message('Aucun capteur biométrique disponible sur cet appareil.', appOrange);
        return;
      }
      final ok = await auth.authenticate(
        localizedReason: 'Activer le déverrouillage biométrique',
        options: const AuthenticationOptions(biometricOnly: true),
      );
      if (ok) {
        await widget.preferences.setBool('biometric_enabled', true);
        setState(() {});
      }
    } on PlatformException catch (error) {
      _message('Configuration biométrique impossible : ${error.message}', appRed);
    }
  }

  Future<void> _testConnection() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tester la connexion'),
        content: const Text('Envoyer ETAT par SMS à la carte SIM du module ESP32 ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Envoyer ETAT')),
        ],
      ),
    );
    if (confirmed != true) return;
    final number = widget.preferences.getString('esp32_number') ?? '';
    final id = widget.preferences.getInt('sim_subscription_id') ?? -1;
    final sim = _sims.where((item) => item.subscriptionId == id).firstOrNull;
    if (sim == null || !sim.ready) {
      _message('Sélectionnez une SIM active avant le test.', appOrange);
      return;
    }
    try {
      await widget.sms.send(
        command: 'ETAT',
        number: number,
        body: 'ETAT',
        subscriptionId: id,
        transport: widget.preferences.getString('sms_transport') ?? 'flutter_sms_plus',
      );
      await SmsHistory(widget.preferences).add(
        number: number,
        body: 'ETAT',
        outgoing: true,
        category: 'Commande',
        date: DateTime.now(),
        simSlot: sim.slot,
      );
      _message('SMS ETAT envoyé. Attente de la réponse sur le tableau de bord.');
    } on SmsCooldownException catch (error) {
      _message(error.toString(), appOrange);
    } catch (error) {
      _message('Envoi du test impossible : $error', appRed);
    }
  }

  Future<void> _clearHistory() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Effacer les SMS ?'),
        content: const Text('L’historique local sera supprimé.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Effacer')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await SmsHistory(widget.preferences).clear();
      _message('Historique effacé.');
      setState(() {});
    } catch (error) {
      _message('Échec : $error', appRed);
    }
  }

  Future<void> _reset() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Réinitialisation complète'),
        content: const Text('Le mot de passe, les paramètres, les préférences et tous les SMS seront supprimés. Cette action est irréversible.'),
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
    if (yes == true) {
      try {
        await widget.onReset();
      } catch (error) {
        _message('Réinitialisation impossible : $error', appRed);
      }
    }
  }

  Future<void> _sendBugReport() async {
    final uri = Uri.parse('https://github.com/ouragini-hamza/alarm-esp32-app/issues');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _message('Impossible d’ouvrir le formulaire de signalement.', appRed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedId = widget.preferences.getInt('sim_subscription_id') ?? -1;
    final selectedSim = _sims.where((item) => item.subscriptionId == selectedId).firstOrNull;
    final timeout = widget.preferences.getInt('lock_timeout_minutes') ?? 5;
    return CustomScrollView(
      slivers: [
        const SliverAppBar(floating: true, title: Text('Paramètres')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 26),
          sliver: SliverList.list(children: [
            _SectionTitle('Compte'),
            Card(
              child: Column(children: [
                ListTile(leading: const Icon(Icons.password), title: const Text('Changer le mot de passe'), onTap: _changePassword),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: const Text('Déverrouillage biométrique'),
                  value: widget.preferences.getBool('biometric_enabled') ?? false,
                  onChanged: _setBiometrics,
                ),
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Verrouillage automatique'),
                  trailing: DropdownButton<int>(
                    value: timeout,
                    items: const [1, 5, 10, 15].map((value) => DropdownMenuItem(value: value, child: Text('$value min'))).toList(),
                    onChanged: (value) async {
                      if (value == null) return;
                      await widget.preferences.setInt('lock_timeout_minutes', value);
                      setState(() {});
                    },
                  ),
                ),
                ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Verrouiller maintenant'), onTap: widget.onLock),
              ]),
            ),
            _SectionTitle('Apparence'),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.dark_mode_outlined),
                title: const Text('Thème sombre'),
                value: widget.darkMode,
                onChanged: widget.onDarkModeChanged,
              ),
            ),
            _SectionTitle('Système'),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.phone_android),
                  title: const Text('Numéro ESP32'),
                  subtitle: Text(widget.preferences.getString('esp32_number') ?? 'Non défini'),
                  trailing: const Icon(Icons.edit),
                  onTap: _editNumber,
                ),
                ListTile(
                  leading: const Icon(Icons.sim_card),
                  title: const Text('SIM sortante'),
                  subtitle: Text(selectedSim == null ? 'Aucune SIM sélectionnée' : 'SIM ${selectedSim.slot} · ${selectedSim.operatorName}'),
                  trailing: const Icon(Icons.expand_more),
                  onTap: _chooseSim,
                ),
                ListTile(
                  leading: const Icon(Icons.send_outlined),
                  title: const Text('Moteur SMS'),
                  subtitle: Text(widget.preferences.getString('sms_transport') == 'native' ? 'Canal natif Android' : 'Adaptateur flutter_sms_plus'),
                  trailing: const Icon(Icons.expand_more),
                  onTap: _chooseTransport,
                ),
                ListTile(
                  leading: const Icon(Icons.network_check),
                  title: const Text('Tester la connexion'),
                  subtitle: const Text('Envoie ETAT après confirmation'),
                  onTap: _testConnection,
                ),
              ]),
            ),
            _SectionTitle('Notifications'),
            Card(
              child: Column(children: [
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_outlined),
                  title: const Text('Alertes SMS'),
                  value: widget.preferences.getBool('notifications_enabled') ?? true,
                  onChanged: (value) async {
                    await widget.preferences.setBool('notifications_enabled', value);
                    await _updateNativeNotifications();
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.vibration),
                  title: const Text('Vibration'),
                  value: widget.preferences.getBool('vibration_enabled') ?? true,
                  onChanged: (value) async {
                    await widget.preferences.setBool('vibration_enabled', value);
                    await _updateNativeNotifications();
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: const Text('Son'),
                  value: widget.preferences.getBool('sound_enabled') ?? true,
                  onChanged: (value) async {
                    await widget.preferences.setBool('sound_enabled', value);
                    await _updateNativeNotifications();
                    setState(() {});
                  },
                ),
              ]),
            ),
            _SectionTitle('Données'),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.sms),
                  title: const Text('Messages enregistrés'),
                  trailing: Text('${SmsHistory(widget.preferences).records.length}'),
                ),
                ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Effacer l’historique SMS'), onTap: _clearHistory),
                ListTile(
                  leading: const Icon(Icons.restart_alt, color: appRed),
                  title: const Text('Réinitialisation complète'),
                  subtitle: const Text('Efface toutes les données locales'),
                  onTap: _reset,
                ),
              ]),
            ),
            _SectionTitle('À propos'),
            Card(
              child: Column(children: [
                const ListTile(leading: Icon(Icons.info_outline), title: Text('Alarme ESP32'), subtitle: Text('Version 1.0.0 · build de test')),
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: const Text('Copier le numéro de l’ESP32'),
                  subtitle: Text(widget.preferences.getString('esp32_number') ?? ''),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: widget.preferences.getString('esp32_number') ?? ''));
                    _message('Numéro copié.');
                  },
                ),
                ListTile(leading: const Icon(Icons.bug_report_outlined), title: const Text('Signaler un problème'), onTap: _sendBugReport),
              ]),
            ),
          ]),
        ),
      ],
    );
  }

  Future<void> _chooseSim() async {
    await _loadSims();
    if (!mounted) return;
    if (_sims.isEmpty) {
      _message('Aucune SIM détectée. Vérifiez les permissions et la carte SIM.', appOrange);
      return;
    }
    final selected = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _sims.map((sim) => RadioListTile<int>(
            value: sim.subscriptionId,
            groupValue: widget.preferences.getInt('sim_subscription_id'),
            title: Text('SIM ${sim.slot} · ${sim.operatorName}'),
            subtitle: Text('${sim.displayName} · ${sim.ready ? "Prête" : "Non disponible"}'),
            onChanged: sim.ready ? (value) => Navigator.pop(context, value) : null,
          )).toList(),
        ),
      ),
    );
    if (selected == null) return;
    await widget.preferences.setInt('sim_subscription_id', selected);
    if (mounted) setState(() {});
  }

  Future<void> _chooseTransport() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RadioListTile<String>(
              value: 'flutter_sms_plus',
              groupValue: widget.preferences.getString('sms_transport') ?? 'flutter_sms_plus',
              title: const Text('Adaptateur flutter_sms_plus'),
              subtitle: const Text('Envoi via le canal du plugin'),
              onChanged: (value) => Navigator.pop(context, value),
            ),
            RadioListTile<String>(
              value: 'native',
              groupValue: widget.preferences.getString('sms_transport') ?? 'flutter_sms_plus',
              title: const Text('Canal natif Android'),
              subtitle: const Text('SmsManager avec l’abonnement sélectionné'),
              onChanged: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
      ),
    );
    if (selected == null) return;
    await widget.preferences.setString('sms_transport', selected);
    if (mounted) setState(() {});
  }

  Future<void> _updateNativeNotifications() async {
    try {
      await widget.sms.setNotificationOptions(
        enabled: widget.preferences.getBool('notifications_enabled') ?? true,
        vibrate: widget.preferences.getBool('vibration_enabled') ?? true,
        sound: widget.preferences.getBool('sound_enabled') ?? true,
      );
    } catch (error) {
      _message('Impossible de mettre à jour les notifications : $error', appRed);
    }
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: appBlue, fontWeight: FontWeight.w700)),
      );
}
