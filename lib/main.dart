import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import 'ai/ai_session.dart';
import 'ai/background.dart';
import 'ai/chat.dart';
import 'ai/pair_page.dart';
import 'data/project_store.dart';
import 'engine/media_engine.dart';
import 'projects/projects_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The system photo picker shows only media and needs no permission.
  if (ImagePickerPlatform.instance case final ImagePickerAndroid picker) {
    picker.useAndroidPhotoPicker = true;
  }
  final documents = await getApplicationDocumentsDirectory();
  final projects = Directory('${documents.path}/projects');
  final background = Background();
  final ai = AiSession(
    chats: ChatStore(projects),
    background: background,
    pairingFile: File('${documents.path}/pairing'),
  );
  await ai.load();

  final navigator = GlobalKey<NavigatorState>();
  void openLink(String link) => navigator.currentState?.push(
    MaterialPageRoute<void>(
      builder: (_) => PairPage(session: ai, code: link),
    ),
  );
  background.onLink = openLink;
  runApp(
    SingleSceneApp(
      navigatorKey: navigator,
      store: ProjectStore(projects),
      engine: MediaEngine(),
      ai: ai,
    ),
  );
  final link = await background.takeLink();
  // Android can repeat an old link when it opens the app again.
  if (link != null && !ai.isPairedWith(link)) {
    WidgetsBinding.instance.addPostFrameCallback((_) => openLink(link));
    WidgetsBinding.instance.scheduleFrame();
  }
}

class SingleSceneApp extends StatelessWidget {
  const SingleSceneApp({
    super.key,
    required this.navigatorKey,
    required this.store,
    required this.engine,
    required this.ai,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final ProjectStore store;
  final MediaEngine engine;
  final AiSession ai;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Single Scene',
    navigatorKey: navigatorKey,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFFFC83D),
        brightness: Brightness.dark,
        surface: const Color(0xFF0E0F12),
      ),
    ),
    home: ProjectsPage(store: store, engine: engine, ai: ai),
  );
}
