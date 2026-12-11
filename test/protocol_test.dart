import 'package:alarme_esp32/protocol.dart';
import 'package:alarme_esp32/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SmsProtocol', () {
    test('builds a recharge command only for 8-20 digits', () {
      expect(SmsProtocol.rechargeCommand('12345678'), 'R:12345678');
      expect(SmsProtocol.validateRechargeCode('1234567'), isNotNull);
      expect(SmsProtocol.validateRechargeCode('123456789012345678901'), isNotNull);
      expect(SmsProtocol.validateRechargeCode('12 345678'), isNotNull);
    });

    test('parses active and inactive status replies', () {
      expect(
        SmsProtocol.parse('ETAT : Detection ACTIVE (surveillance ON)').status,
        AlarmStatus.active,
      );
      expect(
        SmsProtocol.parse('ETAT : Detection DESACTIVEE (surveillance OFF)').status,
        AlarmStatus.inactive,
      );
      expect(SmsProtocol.parse('OK : Detection ACTIVE').status, AlarmStatus.active);
    });

    test('classifies balance, recharge, and automatic alerts', () {
      expect(SmsProtocol.parse('SOLDE : 4.20 DT').kind, ReplyKind.balance);
      expect(SmsProtocol.parse('RECHARGE OK : valide').kind, ReplyKind.recharge);
      expect(SmsProtocol.parse('RECHARGE ECHOUEE : invalide').kind, ReplyKind.recharge);
      expect(SmsProtocol.parse('ALERTE SOLDE CRITIQUE : 1.00 DT').kind, ReplyKind.alert);
      expect(SmsProtocol.parse('SYSTEME ALARME : demarrage').kind, ReplyKind.alert);
      expect(SmsProtocol.parse('message non reconnu').kind, ReplyKind.unknown);
    });

    test('validates Tunisian international numbers', () {
      expect(validateEsp32Number('+21612345678'), isNull);
      expect(normalizeEsp32Number('+216 12-345-678'), '+21612345678');
      expect(validateEsp32Number('+216 12-345-678'), isNull);
      expect(validateEsp32Number('21612345678'), isNotNull);
      expect(validateEsp32Number('+2161234567'), isNotNull);
    });

    test('recognizes the HELP menu response', () {
      expect(SmsProtocol.parse('HELP : ETAT, ACTIVER, SOLDE').kind, ReplyKind.help);
    });
  });

  group('PasswordStore', () {
    test('requires at least four characters', () {
      expect(PasswordStore.validatePassword('123'), isNotNull);
      expect(PasswordStore.validatePassword('1234'), isNull);
    });
  });
}
