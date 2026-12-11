import 'package:alarme_esp32/services.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestDefaultBinaryMessengerBinding.ensureInitialized();
  const plusChannel = MethodChannel('plugins.babariviere.com/sendSMS');
  const nativeChannel = MethodChannel('com.alarmesp32/native_sms');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(plusChannel, null);
    messenger.setMockMethodCallHandler(nativeChannel, null);
  });

  test('flutter_sms_plus adapter routes to the selected subscription', () async {
    Map<dynamic, dynamic>? sentArguments;
    messenger.setMockMethodCallHandler(plusChannel, (call) async {
      sentArguments = call.arguments as Map<dynamic, dynamic>;
      return null;
    });
    final gateway = SmsGateway();

    await gateway.send(
      command: 'ETAT',
      number: '+21612345678',
      body: 'ETAT',
      subscriptionId: 37,
      transport: 'flutter_sms_plus',
    );

    expect(sentArguments?['subId'], 37);
    expect(sentArguments?['address'], '+21612345678');
    expect(gateway.cooldownSeconds('ETAT'), greaterThan(0));
    await expectLater(
      gateway.send(
        command: 'ETAT',
        number: '+21612345678',
        body: 'ETAT',
        subscriptionId: 37,
        transport: 'flutter_sms_plus',
      ),
      throwsA(isA<SmsCooldownException>()),
    );
  });

  test('native transport passes the selected subscription ID', () async {
    Map<dynamic, dynamic>? sentArguments;
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      if (call.method == 'sendSms') {
        sentArguments = call.arguments as Map<dynamic, dynamic>;
      }
      return null;
    });
    final gateway = SmsGateway();

    await gateway.send(
      command: 'SOLDE',
      number: '+21612345678',
      body: 'SOLDE',
      subscriptionId: 91,
      transport: 'native',
    );

    expect(sentArguments?['subscriptionId'], 91);
  });
}
