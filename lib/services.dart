import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_sms_plus/flutter_sms_plus.dart' as sms_plus;
import 'package:shared_preferences/shared_preferences.dart';

extension FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}

class PasswordStore {
  PasswordStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _hashKey = 'password_hash';
  static const _saltKey = 'password_salt';
  final FlutterSecureStorage _storage;

  Future<bool> get hasPassword async =>
      (await _storage.read(key: _hashKey)) != null;

  static String? validatePassword(String value) =>
      value.length >= 4 ? null : 'Le mot de passe doit contenir 4 caractères minimum.';

  Future<void> setPassword(String password) async {
    final error = validatePassword(password);
    if (error != null) throw FormatException(error);
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final saltHex = salt.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    await _storage.write(key: _saltKey, value: saltHex);
    await _storage.write(key: _hashKey, value: _hash(password, saltHex));
  }

  Future<bool> verify(String password) async {
    final salt = await _storage.read(key: _saltKey);
    final expected = await _storage.read(key: _hashKey);
    if (salt == null || expected == null) return false;
    return _constantTimeEquals(_hash(password, salt), expected);
  }

  Future<void> clear() => _storage.deleteAll();

  String _hash(String password, String salt) =>
      sha256.convert(utf8.encode('$salt:$password')).toString();

  bool _constantTimeEquals(String first, String second) {
    var difference = first.length ^ second.length;
    final length = min(first.length, second.length);
    for (var index = 0; index < length; index++) {
      difference |= first.codeUnitAt(index) ^ second.codeUnitAt(index);
    }
    return difference == 0;
  }
}

class SimInfo {
  const SimInfo({
    required this.subscriptionId,
    required this.slot,
    required this.operatorName,
    required this.displayName,
    required this.ready,
  });

  final int subscriptionId;
  final int slot;
  final String operatorName;
  final String displayName;
  final bool ready;

  factory SimInfo.fromMap(Map<dynamic, dynamic> map) => SimInfo(
        subscriptionId: map['subscriptionId'] as int,
        slot: map['slot'] as int,
        operatorName: map['operatorName'] as String? ?? 'Opérateur inconnu',
        displayName: map['displayName'] as String? ?? 'SIM',
        ready: map['ready'] as bool? ?? false,
      );
}

class IncomingSms {
  const IncomingSms(this.address, this.body, this.timestamp);
  final String address;
  final String body;
  final DateTime timestamp;

  factory IncomingSms.fromMap(Map<dynamic, dynamic> map) => IncomingSms(
        map['address'] as String,
        map['body'] as String,
        DateTime.fromMillisecondsSinceEpoch(map['timestamp'] as int),
      );
}

class SmsGateway {
  static const _native = MethodChannel('com.alarmesp32/native_sms');
  static const _events = EventChannel('com.alarmesp32/sms_events');
  final sms_plus.SmsSender _plusSender = sms_plus.SmsSender();
  final Map<String, DateTime> _cooldowns = <String, DateTime>{};

  int cooldownSeconds(String command) {
    final until = _cooldowns[_cooldownKey(command)];
    if (until == null) return 0;
    final milliseconds = until.difference(DateTime.now()).inMilliseconds;
    if (milliseconds <= 0) return 0;
    final seconds = (milliseconds + 999) ~/ 1000;
    return seconds > 15 ? 15 : seconds;
  }

  Stream<IncomingSms> get incoming => _events
      .receiveBroadcastStream()
      .map((event) => IncomingSms.fromMap(event as Map<dynamic, dynamic>));

  Future<List<SimInfo>> getSims() async {
    final result = await _native.invokeListMethod<dynamic>('getSimCards');
    return (result ?? <dynamic>[])
        .map((item) => SimInfo.fromMap(item as Map<dynamic, dynamic>))
        .toList();
  }

  Future<void> setTrustedNumber(String number) =>
      _native.invokeMethod<void>('setTrustedNumber', number);

  Future<List<IncomingSms>> takePendingSms() async {
    final messages = await _native.invokeListMethod<dynamic>('takePendingSms');
    return (messages ?? <dynamic>[])
        .map((item) => IncomingSms.fromMap(item as Map<dynamic, dynamic>))
        .toList();
  }

  Future<void> clearPendingSms() =>
      _native.invokeMethod<void>('clearPendingSms');

  Future<void> resetLocalData() =>
      _native.invokeMethod<void>('resetLocalData');

  Future<void> setNotificationOptions({
    required bool enabled,
    required bool vibrate,
    required bool sound,
  }) =>
      _native.invokeMethod<void>('setNotificationOptions', <String, bool>{
        'enabled': enabled,
        'vibrate': vibrate,
        'sound': sound,
      });

  Future<void> send({
    required String command,
    required String number,
    required String body,
    required int subscriptionId,
    required String transport,
  }) async {
    final remaining = cooldownSeconds(command);
    if (remaining > 0) throw SmsCooldownException(remaining);
    if (transport == 'flutter_sms_plus') {
      final result = await _plusSender.sendSms(
        sms_plus.SmsMessage(number, body),
        simCard: sms_plus.SimCard(slot: subscriptionId),
      );
      if (result == null) {
        throw StateError("L'adaptateur flutter_sms_plus n'a pas envoyé le SMS.");
      }
    } else {
      await _native.invokeMethod<void>('sendSms', <String, Object?>{
        'number': number,
        'body': body,
        'subscriptionId': subscriptionId,
      });
    }
    _cooldowns[_cooldownKey(command)] =
        DateTime.now().add(const Duration(seconds: 15));
  }

  String _cooldownKey(String command) => command.startsWith('R:') ? 'R:' : command;
}

class SmsCooldownException implements Exception {
  const SmsCooldownException(this.remainingSeconds);
  final int remainingSeconds;

  @override
  String toString() => 'Patientez encore $remainingSeconds s avant cette action.';
}

class SmsHistory {
  SmsHistory(this.preferences);
  final SharedPreferences preferences;
  static const _key = 'sms_history_v1';

  List<Map<String, Object?>> get records {
    final raw = preferences.getString(_key);
    if (raw == null) return <Map<String, Object?>>[];
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((entry) => Map<String, Object?>.from(entry as Map))
        .toList()
      ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
  }

  Future<void> add({
    required String number,
    required String body,
    required bool outgoing,
    required String category,
    required DateTime date,
    int? simSlot,
  }) async {
    final items = records;
    items.insert(0, <String, Object?>{
      'id': '${date.microsecondsSinceEpoch}',
      'number': number,
      'body': body,
      'outgoing': outgoing,
      'category': category,
      'date': date.toIso8601String(),
      'simSlot': simSlot,
    });
    if (!await preferences.setString(
        _key, jsonEncode(items.take(500).toList()))) {
      throw StateError("Impossible d'enregistrer l'historique SMS.");
    }
  }

  Future<void> clear() async {
    if (preferences.containsKey(_key) && !await preferences.remove(_key)) {
      throw StateError("Impossible d'effacer l'historique SMS.");
    }
  }
}
