import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import 'ai/ai_session.dart';
import 'ai/background.dart';
import 'ai/chat.dart';
import 'ai/pair_page.dart';
import 'audio/audio_source.dart';
import 'audio/youtube.dart';
import 'data/project_store.dart';
import 'engine/media_engine.dart';
import 'projects/projects_page.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The system photo picker shows only media and needs no permission.
  if (ImagePickerPlatform.instance case final ImagePickerAndroid picker) {
    picker.useAndroidPhotoPicker = true;
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Phosphor Icons',
    ], await rootBundle.loadString('assets/icons/LICENSE.txt'));
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Fonts for text',
    ], await rootBundle.loadString('assets/fonts/LICENSE.txt'));
  });
  // Left over if the app was ended during a search.
  unawaited(
    YouTube(
      YouTubeOnPhone(),
      null,
    ).clear().onError<PlatformException>((_, _) {}),
  );
  final documents = await getApplicationDocumentsDirectory();
  final projects = Directory('${documents.path}/projects');
  final background = Background();
  final ai = AiSession(
    chats: ChatStore(projects),
    background: background,
    pairingFile: File('${documents.path}/pairing'),
    choicesFile: File('${documents.path}/ai_choices'),
    memories: Directory('${documents.path}/ai_memories'),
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
    theme: sceneTheme(),
    home: ProjectsPage(store: store, engine: engine, ai: ai),
  );
}
