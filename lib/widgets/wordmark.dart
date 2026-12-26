import 'package:flutter/material.dart';

/// The logo with the name of the app, set like Single Shot's.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Single Scene',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset('assets/branding/logo_256.png', width: 32, height: 32),
        const SizedBox(width: 12),
        const Text.rich(
          TextSpan(
            style: TextStyle(letterSpacing: -0.2),
            children: [
              TextSpan(
                text: 'Single',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(
                text: ' Scene',
                style: TextStyle(fontWeight: FontWeight.w300),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
