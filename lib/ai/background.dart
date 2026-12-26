import 'package:flutter/services.dart';

/// Android's side of an AI request: the service that keeps the app alive, and
/// pairing links opened from the camera.
class Background {
  Background() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'stop':
          onStop?.call();
        case 'link':
          onLink?.call(call.arguments as String);
      }
    });
  }

  static const _channel = MethodChannel('single_scene/background');

  /// The user pressed Stop in the notification.
  void Function()? onStop;
  void Function(String link)? onLink;

  Future<void> begin(String project) => _channel.invokeMethod('begin', project);
  Future<void> end() => _channel.invokeMethod('end');

  /// Whether Android lets the app work for long with the screen off.
  Future<bool> isAllowed() async =>
      await _channel.invokeMethod<bool>('mayRunInBackground') ?? true;

  /// Shows Android's question about it.
  Future<void> askToBeAllowed() =>
      _channel.invokeMethod('askToRunInBackground');

  /// What the user calls this phone, or its model.
  Future<String?> deviceName() => _channel.invokeMethod('deviceName');

  /// The link that started the app, if any.
  Future<String?> takeLink() => _channel.invokeMethod('takeLink');
}
