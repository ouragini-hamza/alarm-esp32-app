import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens.dart';
import 'services.dart';
import 'setup_screens.dart';

const appBackground = Color(0xFF0F1419);
const appSurface = Color(0xFF1A2029);
const appBlue = Color(0xFF0066FF);
const appGreen = Color(0xFF00D68F);
const appRed = Color(0xFFFF4D4F);
const appOrange = Color(0xFFFFB800);
const appPurple = Color(0xFF7C3AED);

enum AppStage { splash, setup, locked, dashboard }

class AlarmeApp extends StatefulWidget {
  const AlarmeApp({
    super.key,
    required this.preferences,
    required this.passwords,
    required this.sms,
  });

  final SharedPreferences preferences;
  final PasswordStore passwords;
  final SmsGateway sms;

  @override
  State<AlarmeApp> createState() => _AlarmeAppState();
}

class _AlarmeAppState extends State<AlarmeApp> with WidgetsBindingObserver {
  AppStage _stage = AppStage.splash;
  late bool _darkMode;
  DateTime _lastInteraction = DateTime.now();
  Timer? _lockTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _darkMode = widget.preferences.getBool('dark_mode') ?? true;
    _lockTimer = Timer.periodic(const Duration(seconds: 20), (_) => _checkLock());
    if (widget.preferences.getBool('onboarding_complete') == true) {
      _stage = AppStage.locked;
      _verifyReturningUser();
    }
  }

  Future<void> _verifyReturningUser() async {
    if (!await widget.passwords.hasPassword && mounted) {
      setState(() => _stage = AppStage.setup);
    }
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkLock();
  }

  void _checkLock() {
    if (_stage != AppStage.dashboard) return;
    final timeout = widget.preferences.getInt('lock_timeout_minutes') ?? 5;
    if (DateTime.now().difference(_lastInteraction) >=
        Duration(minutes: timeout)) {
      setState(() => _stage = AppStage.locked);
    }
  }

  void _touch() => _lastInteraction = DateTime.now();

  Future<void> _splashFinished() async {
    final hasPassword = await widget.passwords.hasPassword;
    if (!mounted) return;
    setState(() {
      _stage = widget.preferences.getBool('onboarding_complete') == true &&
              hasPassword
          ? AppStage.locked
          : AppStage.setup;
    });
  }

  Future<void> _setupFinished() async {
    await widget.preferences.setBool('onboarding_complete', true);
    if (!mounted) return;
    _lastInteraction = DateTime.now();
    setState(() => _stage = AppStage.dashboard);
  }

  Future<void> _resetApp() async {
    await widget.sms.resetLocalData();
    await widget.passwords.clear();
    await widget.preferences.clear();
    if (!mounted) return;
    setState(() {
      _darkMode = true;
      _stage = AppStage.setup;
    });
  }

  Future<void> _setDarkMode(bool value) async {
    setState(() => _darkMode = value);
    await widget.preferences.setBool('dark_mode', value);
  }

  ThemeData _theme(bool dark) {
    final base = ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: appBlue,
        brightness: dark ? Brightness.dark : Brightness.light,
        surface: dark ? appSurface : const Color(0xFFF4F6F9),
      ),
      scaffoldBackgroundColor:
          dark ? appBackground : const Color(0xFFF4F6F9),
    );
    return base.copyWith(
      textTheme: GoogleFonts.interTextTheme(base.textTheme),
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? appBackground : const Color(0xFFF4F6F9),
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: dark ? appSurface : Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? appSurface : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Alarme ESP32',
        debugShowCheckedModeBanner: false,
        theme: _theme(_darkMode),
        home: Listener(
          onPointerDown: (_) => _touch(),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: child),
            child: switch (_stage) {
              AppStage.splash => SplashScreen(
                  key: const ValueKey('splash'),
                  onFinished: _splashFinished,
                ),
              AppStage.setup => SetupScreen(
                  key: const ValueKey('setup'),
                  preferences: widget.preferences,
                  passwords: widget.passwords,
                  sms: widget.sms,
                  onFinished: _setupFinished,
                ),
              AppStage.locked => UnlockScreen(
                  key: const ValueKey('locked'),
                  preferences: widget.preferences,
                  passwords: widget.passwords,
                  onUnlocked: () {
                    _lastInteraction = DateTime.now();
                    setState(() => _stage = AppStage.dashboard);
                  },
                  onReset: _resetApp,
                ),
              AppStage.dashboard => MainShell(
                  key: const ValueKey('dashboard'),
                  preferences: widget.preferences,
                  passwords: widget.passwords,
                  sms: widget.sms,
                  darkMode: _darkMode,
                  onDarkModeChanged: _setDarkMode,
                  onLock: () => setState(() => _stage = AppStage.locked),
                  onReset: _resetApp,
                ),
            },
          ),
        ),
      );
}
