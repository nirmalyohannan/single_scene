/// How long an AI tool's memory of a conversation is kept after its last use.
/// The computer deletes it then, and the phone starts a new one.
const sessionLife = Duration(days: 30);

/// An AI tool on the computer, such as Claude Code, and what can be chosen.
class AiTool {
  const AiTool({required this.id, required this.label, this.models = const []});

  final String id;
  final String label;

  /// Empty if it offers no choice, or did not answer yet.
  final List<AiModel> models;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'models': [for (final m in models) m.toJson()],
  };

  factory AiTool.fromJson(Map<String, Object?> j) => AiTool(
    id: j['id'] as String,
    label: j['label'] as String,
    models: [
      for (final m in j['models'] as List? ?? const [])
        AiModel.fromJson((m as Map).cast<String, Object?>()),
    ],
  );
}

class AiModel {
  const AiModel(this.id, this.label, {this.efforts = const []});

  final String id;
  final String label;

  /// How hard it can think, from least to most.
  final List<String> efforts;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'efforts': efforts,
  };

  factory AiModel.fromJson(Map<String, Object?> j) => AiModel(
    j['id'] as String,
    j['label'] as String,
    efforts: (j['efforts'] as List).cast<String>(),
  );
}
