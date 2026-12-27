import 'package:flutter/services.dart';

/// Keeps short secrets encrypted on the phone. Never log or show them.
class Secrets {
  const Secrets();
  static const _channel = MethodChannel('single_scene/secrets');

  Future<String?> load(String name) =>
      _channel.invokeMethod('load', {'name': name});
  Future<void> save(String name, String text) =>
      _channel.invokeMethod('save', {'name': name, 'text': text});
  Future<void> delete(String name) =>
      _channel.invokeMethod('delete', {'name': name});
}
