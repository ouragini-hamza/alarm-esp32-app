import 'package:flutter/services.dart';

enum SmsMessageState { Sending, Sent, Delivered, Fail, None }

class SmsMessage {
  SmsMessage(this.address, this.body);

  final String? address;
  final String? body;
  SmsMessageState state = SmsMessageState.None;
}

class SimCard {
  const SimCard({required this.slot, this.imei});

  final int slot;
  final String? imei;
}

class SmsSender {
  static const MethodChannel _channel =
      MethodChannel('plugins.babariviere.com/sendSMS');

  Future<SmsMessage?> sendSms(SmsMessage? message, {SimCard? simCard}) async {
    if (message == null || message.address == null || message.body == null) {
      throw ArgumentError('An SMS recipient and message are required.');
    }
    if (simCard == null) {
      throw ArgumentError('A selected SIM subscription is required.');
    }
    message.state = SmsMessageState.Sending;
    await _channel.invokeMethod<void>('sendSMS', <String, Object?>{
      'address': message.address,
      'body': message.body,
      'subId': simCard.slot,
      'simCard': simCard.imei ?? '',
    });
    message.state = SmsMessageState.Sent;
    return message;
  }
}
