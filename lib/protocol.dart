enum AlarmStatus { active, inactive, unknown }

enum ReplyKind { status, balance, recharge, alert, help, unknown }

class SmsReply {
  const SmsReply(this.kind, this.text, {this.status, this.value});

  final ReplyKind kind;
  final String text;
  final AlarmStatus? status;
  final String? value;
}

class SmsProtocol {
  static String? validateRechargeCode(String input) =>
      RegExp(r'^\d{8,20}$').hasMatch(input.trim())
          ? null
          : 'Le code doit contenir de 8 à 20 chiffres.';

  static String rechargeCommand(String input) {
    final error = validateRechargeCode(input);
    if (error != null) throw FormatException(error);
    return 'R:${input.trim()}';
  }

  static SmsReply parse(String input) {
    final text = input.trim();
    final upper = text.toUpperCase();
    if (upper.contains('ETAT : DETECTION ACTIVE') ||
        upper.contains('OK : DETECTION ACTIVE')) {
      return SmsReply(ReplyKind.status, text, status: AlarmStatus.active);
    }
    if (upper.contains('ETAT : DETECTION DESACTIVEE') ||
        upper.contains('OK : DETECTION DESACTIVEE')) {
      return SmsReply(ReplyKind.status, text, status: AlarmStatus.inactive);
    }
    if (upper.startsWith('ALERTE SOLDE CRITIQUE') ||
        upper.startsWith('SYSTEME ALARME')) {
      return SmsReply(ReplyKind.alert, text);
    }
    if (upper.startsWith('SOLDE :')) {
      return SmsReply(ReplyKind.balance, text,
          value: text.substring(text.indexOf(':') + 1).trim());
    }
    if (upper.startsWith('RECHARGE OK :') ||
        upper.startsWith('RECHARGE ECHOUEE :')) {
      return SmsReply(ReplyKind.recharge, text,
          value: text.substring(text.indexOf(':') + 1).trim());
    }
    if (upper.startsWith('HELP') || upper.contains('COMMANDES')) {
      return SmsReply(ReplyKind.help, text);
    }
    return SmsReply(ReplyKind.unknown, text);
  }
}

String? validateEsp32Number(String input) {
  final number = normalizeEsp32Number(input);
  return RegExp(r'^\+216\d{8}$').hasMatch(number)
      ? null
      : 'Entrez un numéro tunisien au format +216XXXXXXXX.';
}

String normalizeEsp32Number(String input) =>
    input.trim().replaceAll(RegExp(r'[\s-]'), '');
