import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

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
  runApp(
    SingleSceneApp(
      store: ProjectStore(Directory('${documents.path}/projects')),
      engine: MediaEngine(),
    ),
  );
}

class SingleSceneApp extends StatelessWidget {
  const SingleSceneApp({super.key, required this.store, required this.engine});
  final ProjectStore store;
  final MediaEngine engine;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Single Scene',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFFFC83D),
        brightness: Brightness.dark,
        surface: const Color(0xFF0E0F12),
      ),
    ),
    home: ProjectsPage(store: store, engine: engine),
  );
}
