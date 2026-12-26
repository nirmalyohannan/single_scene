import 'dart:async';
import 'dart:io';

import 'ai_tool.dart';

/// What an AI tool reports while it works.
sealed class AgentEvent {}

class AgentText extends AgentEvent {
  AgentText(this.text);
  final String text;
}

/// The id needed to continue this conversation later.
class AgentSession extends AgentEvent {
  AgentSession(this.id);
  final String id;
}

/// The tokens of the whole turn so far.
class AgentUsage extends AgentEvent {
  AgentUsage({required this.read, required this.written});

  /// Includes those that were cached.
  final int read;
  final int written;
}

/// How much of the user's plan is used.
class AgentLimits extends AgentEvent {
  AgentLimits(this.windows);
  final List<({String label, double used, DateTime? resets})> windows;
}

class AgentRequest {
  AgentRequest({
    required this.prompt,
    required this.instructions,
    required this.mcpUrl,
    required this.mcpToken,
    required this.workDir,
    this.sessionId,
    this.model,
    this.effort,
  });

  final String prompt;
  final String instructions;
  final Uri mcpUrl;
  final String mcpToken;

  /// An empty folder for the AI tool to run in.
  final Directory workDir;

  /// Continues an earlier conversation when set.
  final String? sessionId;

  /// Ids from [AgentProvider.models], or null for the tool's own choice.
  final String? model;
  final String? effort;
}

/// Thrown when a turn fails. The message is shown to the user.
class AgentException implements Exception {
  AgentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Thrown when the tool no longer has the conversation to continue.
class AgentSessionLost extends AgentException {
  AgentSessionLost() : super('The AI no longer has this conversation');
}

abstract interface class AgentProvider {
  String get id;
  String get label;
  Future<bool> isInstalled();

  /// What the user can choose from. Can take some seconds. Throws an
  /// [AgentException] if the tool cannot be used, for example signed out.
  Future<List<AiModel>> models();

  /// Deletes what the tool keeps of a conversation that ran in [workDir].
  Future<void> forget(String sessionId, Directory workDir);

  /// Deletes logs of earlier runs in [workDir]. Only called between runs.
  Future<void> tidy(Directory workDir);

  /// Runs one prompt. Cancelling the subscription stops the AI tool.
  Stream<AgentEvent> run(AgentRequest request);
}

Future<bool> commandExists(String command) async =>
    (await Process.run('/usr/bin/which', [command])).exitCode == 0;

/// Starts a process for the life of a stream and stops it on cancel.
Stream<AgentEvent> runProcess(
  Future<Process> Function() start,
  Future<void> Function(Process process, void Function(AgentEvent) emit) body,
) {
  late final StreamController<AgentEvent> controller;
  Process? process;
  var cancelled = false;

  Future<void> stop() async {
    final p = process;
    if (p == null) return;
    p.kill();
    await p.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        return p.exitCode;
      },
    );
  }

  controller = StreamController(
    onListen: () async {
      try {
        process = await start();
        if (!cancelled) {
          await body(process!, (e) {
            if (!controller.isClosed) controller.add(e);
          });
        }
      } catch (e, stack) {
        if (!cancelled) controller.addError(e, stack);
      } finally {
        await stop();
        unawaited(controller.close());
      }
    },
    onCancel: () async {
      cancelled = true;
      await stop();
    },
  );
  return controller.stream;
}
