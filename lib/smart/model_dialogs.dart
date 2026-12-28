import 'package:flutter/material.dart';

import '../data/project_store.dart';
import '../engine/media_engine.dart';
import '../widgets/scene_icons.dart';
import 'smart_models.dart';

/// Makes sure that [model] is on the phone. Asks before downloading it, and
/// returns whether it is there now.
Future<bool> needModel(
  BuildContext context,
  SmartModels models,
  SmartModel model,
) async {
  if (models.has(model)) return true;
  final got = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Download(models: models, model: model),
  );
  return got ?? false;
}

class _Download extends StatefulWidget {
  const _Download({required this.models, required this.model});
  final SmartModels models;
  final SmartModel model;

  @override
  State<_Download> createState() => _DownloadState();
}

class _DownloadState extends State<_Download> {
  String? _problem;

  Future<void> _start() async {
    setState(() => _problem = null);
    try {
      final got = await widget.models.download(widget.model);
      if (mounted) Navigator.pop(context, got);
    } on FormatException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.models,
    builder: (context, _) {
      final busy = widget.models.loading != null;
      return PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: Text(
            busy ? 'Downloading' : 'Download "${widget.model.title}"?',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Text(
                _problem ??
                    'This tool needs a model of ${widget.model.size}, once. '
                        'It comes from huggingface.co. After that it works '
                        'without internet, and your footage stays on this '
                        'phone.',
              ),
              if (busy) LinearProgressIndicator(value: widget.models.part),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  busy ? widget.models.cancel() : Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            if (!busy)
              FilledButton(
                onPressed: _start,
                child: Text(_problem == null ? 'Download' : 'Try again'),
              ),
          ],
        ),
      );
    },
  );
}

/// All models, to download them ahead or to free their room.
class ModelList extends StatelessWidget {
  const ModelList({super.key, required this.models});
  final SmartModels models;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListenableBuilder(
      listenable: models,
      builder: (context, _) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: const Text('Smart tools'),
            subtitle: Text(
              models.possible
                  ? 'These run on this phone. Each needs a download, once.'
                  : models.problem!,
            ),
          ),
          if (models.possible)
            for (final m in SmartModel.values)
              ListTile(
                leading: Icon(
                  models.has(m) ? SceneIcons.checkCircle : SceneIcons.download,
                ),
                title: Text(m.title),
                subtitle: Text('${m.use}. ${m.size}'),
                onTap: models.has(m)
                    ? null
                    : () => needModel(context, models, m),
                trailing: models.has(m)
                    ? IconButton(
                        tooltip: 'Delete ${m.title}',
                        onPressed: () => models.delete(m),
                        icon: const Icon(SceneIcons.delete),
                      )
                    : null,
              ),
        ],
      ),
    ),
  );
}

/// Opens [ModelList] outside of a project.
Future<void> showModels(
  BuildContext context,
  ProjectStore store,
  MediaEngine engine,
) async {
  final models = SmartModels(store.modelsFolder, engine);
  await models.check();
  if (context.mounted) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ModelList(models: models),
    );
  }
  models.dispose();
}
