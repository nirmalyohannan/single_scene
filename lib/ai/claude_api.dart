import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:scene_bridge/client.dart';

/// Claude with the user's own API key, straight from the phone.
const apiProvider = 'claude-api';

/// A problem in words for the user.
class ApiProblem implements Exception {
  const ApiProblem(this.message, {this.status = 0, this.retryAfter});
  final String message;
  final int status;

  /// Set if the same request may succeed later.
  final Duration? retryAfter;
  @override
  String toString() => message;
}

/// US dollars for a million tokens.
typedef _Price = ({double input, double read, double output});

/// Runs requests with the Messages API: sends the conversation, runs the tools
/// that Claude asks for, and goes on until it is done. There is no Dart library
/// from Anthropic, so this speaks HTTP itself.
class ClaudeApi {
  ClaudeApi({
    required this.key,
    required List<Map<String, Object?>> tools,
    required this.runTool,
    required this.folder,
    Uri? server,
    this.pause = Future<void>.delayed,
  }) : _server = server ?? Uri.parse(_address),
       _tools = jsonEncode([
         for (final t in tools)
           {
             'name': t['name'],
             'description': t['description'],
             'input_schema': t['inputSchema'],
           },
       ]);

  /// Another address is only for tests with a build made for them.
  static const _address = String.fromEnvironment(
    'CLAUDE_API',
    defaultValue: 'https://api.anthropic.com',
  );
  static const _version = '2026-10-21';
  static const standardModel = 'claude-opus-5-6';

  final String key;
  final PhoneToolRunner runTool;

  /// Conversations, each in a file with one line for each message. Lines are
  /// only added: Claude's thinking counts only in the conversation it is from.
  final Directory folder;
  final Uri _server;
  final String _tools;

  /// Waits before another try.
  final Future<void> Function(Duration) pause;

  final _events = StreamController<BridgeEvent>.broadcast();
  final _running = <String, _Run>{};

  Stream<BridgeEvent> get events => _events.stream;

  static final _system = jsonEncode([
    {
      'type': 'text',
      'text': aiInstructions,
      'cache_control': {'type': 'ephemeral'},
    },
  ]);

  /// Tells whether a conversation was held with the same tools and words.
  late final _prefix = '${sha256.convert(utf8.encode('$_tools$_system'))}';

  // What a conversation may grow to. Requests can have 32 MB.
  static const _mostBytes = 24 << 20;
  static const _mostTokens = 250000;

  /// Above this, a new question starts with a short account of the chat, since
  /// reading all of it again would cost more than looking again.
  static const _mostToResume = 60000;

  static const _prices = <String, _Price>{
    'claude-fable-5-2': (input: 8, read: 0.2, output: 40),
    'claude-opus-5-6': (input: 4, read: 0.2, output: 20),
    'claude-opus-5-5': (input: 4, read: 0.2, output: 20),
    'claude-opus-5': (input: 5, read: 0.5, output: 25),
    'claude-opus-4-8': (input: 5, read: 0.5, output: 25),
    'claude-sonnet-5-6': (input: 2, read: 0.1, output: 10),
    'claude-sonnet-5-5': (input: 2, read: 0.1, output: 10),
    'claude-haiku-5-5': (input: 0.1, read: 0.01, output: 0.5),
  };

  // Newer models may refuse options they do not know, so they get none.
  static final _hasFallback = RegExp(
    r'^claude-(fable-5(-[12])?|opus-5(-[56])?|sonnet-5-[56])$',
  );
  static final _tellsProgress = RegExp(
    r'^claude-(fable-5(-[12])?|opus-5-[56]|sonnet-5-[56])$',
  );

  HttpClient _client() =>
      HttpClient()..connectionTimeout = const Duration(seconds: 20);

  void _setHeaders(HttpClientRequest request, [List<String> betas = const []]) {
    request.headers
      ..set('x-api-key', key)
      ..set('anthropic-version', _version);
    if (betas.isNotEmpty) {
      request.headers.set('anthropic-beta', betas.join(','));
    }
  }

  /// The newest model of each family that this key may use. Costs nothing.
  Future<List<AiModel>> models() async {
    final client = _client();
    try {
      final request = await client.getUrl(
        _server.replace(path: '/v1/models', queryParameters: {'limit': '1000'}),
      );
      _setHeaders(request);
      final response = await request.close().timeout(_quiet);
      final text = await utf8.decodeStream(response).timeout(_quiet);
      if (response.statusCode != 200) throw _problem(response, text);
      final newest = <String, Map>{};
      for (final m in ((jsonDecode(text) as Map)['data'] as List).cast<Map>()) {
        final can = m['capabilities'];
        bool has(Object? feature) =>
            feature is Map && feature['supported'] == true;
        if (can is! Map ||
            !has(can['image_input']) ||
            !has(((can['thinking'] as Map?)?['types'] as Map?)?['adaptive'])) {
          continue;
        }
        final family = RegExp(r'^claude-([a-z]+)').firstMatch('${m['id']}')?[1];
        if (family == null) continue;
        final known = newest[family];
        if (known == null ||
            '${m['created_at']}'.compareTo('${known['created_at']}') > 0) {
          newest[family] = m;
        }
      }
      const order = ['opus', 'sonnet', 'haiku'];
      int place(String family) =>
          order.contains(family) ? order.indexOf(family) : order.length;
      final families = newest.keys.toList()
        ..sort((a, b) => place(a).compareTo(place(b)));
      return [
        for (final f in families)
          AiModel(
            newest[f]!['id'] as String,
            (newest[f]!['display_name'] as String).replaceFirst('Claude ', ''),
            efforts: [
              for (final e in const ['low', 'medium', 'high', 'xhigh', 'max'])
                if ((((newest[f]!['capabilities'] as Map)['effort'] as Map?)?[e]
                        as Map?)?['supported'] ==
                    true)
                  e,
            ],
          ),
      ];
    } on IOException {
      throw const ApiProblem('Claude cannot be reached. Is the phone online?');
    } on TimeoutException {
      throw const ApiProblem('Claude does not answer');
    } on FormatException {
      throw const ApiProblem('Claude gave an answer that makes no sense');
    } finally {
      client.close(force: true);
    }
  }

  void prompt({
    required String turnId,
    required String text,
    String? sessionId,
    String? model,
    String? effort,
  }) {
    final run = _running[turnId] = _Run(turnId);
    unawaited(
      _work(run, text, sessionId, model ?? standardModel, effort ?? 'medium')
          .catchError((Object e) {
            _done(
              run,
              e is ApiProblem ? e.message : 'Something went wrong: $e',
            );
          })
          .whenComplete(() => _running.remove(turnId)),
    );
  }

  void stop(String turnId) {
    final run = _running.remove(turnId);
    run?.stopped = true;
    run?.client?.close(force: true);
  }

  File _file(String sessionId) => File('${folder.path}/$sessionId');

  /// Deletes a conversation.
  void forget(String sessionId) {
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(sessionId)) return;
    unawaited(_file(sessionId).delete().then((_) {}, onError: (Object _) {}));
  }

  /// Deletes conversations that were not used for long.
  Future<void> tidy() async {
    if (!folder.existsSync()) return;
    await for (final file in folder.list()) {
      final age = DateTime.now().difference((await file.stat()).modified);
      if (age > sessionLife) await file.delete();
    }
  }

  void close() {
    _running.keys.toList().forEach(stop);
    unawaited(_events.close());
  }

  void _emit(_Run run, BridgeEvent event) {
    if (!run.stopped && !_events.isClosed) _events.add(event);
  }

  void _done(_Run run, String? error, {bool lost = false}) =>
      _emit(run, TurnDone(run.turnId, error, sessionLost: lost));

  static String _user(List<Object?> content) =>
      jsonEncode({'role': 'user', 'content': content});

  static String _newId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  Future<void> _work(
    _Run run,
    String text,
    String? resume,
    String model,
    String effort,
  ) async {
    await folder.create(recursive: true);
    var messages = <String>[];
    if (resume != null) {
      final old = await _read(resume);
      if (old == null) {
        forget(resume);
        return _done(run, null, lost: true);
      }
      messages = old;
    }
    final id = resume ?? _newId();
    final file = _file(id);
    if (resume == null) await _write(file, [_header]);

    Future<void> add(List<String> lines) async {
      messages.addAll(lines);
      await _write(file, lines, append: true);
    }

    await add([
      _user([
        {'type': 'text', 'text': text},
      ]),
    ]);
    final said = StringBuffer();
    var dollars = 0.0;
    double? known = 0;
    var told = false;
    // Far more than any edit needs. It only ends a loop that goes nowhere.
    for (var round = 0; round < 150; round++) {
      if (run.stopped) return;
      final _Answer answer;
      try {
        answer = await _ask(run, messages, model, effort);
      } on ApiProblem catch (e) {
        if (run.stopped) return;
        // Such as one from a version of the app with other rules.
        if (e.status == 400 && resume != null && round == 0) {
          forget(id);
          return _done(run, null, lost: true);
        }
        if (e.status != 413 || messages.length < 3) rethrow;
        messages = await _startAgain(file, text, said, messages);
        continue;
      }
      if (run.stopped) return;
      final price = _dollars(answer);
      known = price == null || known == null ? null : dollars += price;
      if (known != null) _emit(run, TurnCost(run.turnId, dollars));

      final words = answer.words;
      if (words.isNotEmpty) {
        _emit(run, TurnText(run.turnId, '${said.isEmpty ? '' : '\n\n'}$words'));
        said.write('${said.isEmpty ? '' : '\n\n'}$words');
      }
      switch (answer.stopReason) {
        case 'tool_use':
          break;
        case 'end_turn' || 'stop_sequence':
          await add([
            if (answer.toSend.isNotEmpty) answer.message,
            jsonEncode({'tokens': answer.tokens}),
          ]);
          _emit(run, TurnSession(run.turnId, id));
          return _done(run, null);
        case 'refusal':
          // What was refused would be refused again.
          forget(id);
          return _done(
            run,
            'Claude declined this request. Try to word it differently',
          );
        case 'max_tokens' || 'model_context_window_exceeded':
          forget(id);
          return _done(run, 'The answer got too long and was cut off');
        default:
          forget(id);
          return _done(run, 'Claude stopped early (${answer.stopReason})');
      }

      // Together, so that a stopped request never leaves a call without its
      // result.
      final results = <Object?>[];
      for (final call in answer.calls) {
        if (run.stopped) return;
        results.add(await _runCall(run, call));
      }
      if (run.stopped) return;
      await add([answer.message, _user(results)]);
      if (!told) {
        told = true;
        _emit(run, TurnSession(run.turnId, id));
      }
      if (answer.tokens > _mostTokens ||
          messages.fold(0, (sum, m) => sum + m.length) > _mostBytes) {
        messages = await _startAgain(file, text, said, messages);
      }
    }
    _done(run, 'It took too many steps');
  }

  Future<Object?> _runCall(_Run run, Map<String, Object?> call) async {
    List<Map<String, Object?>> content;
    var failed = false;
    try {
      content = await runTool(
        call['name'] as String,
        (call['input'] as Map).cast<String, Object?>(),
        turnId: run.turnId,
        callId: call['id'] as String,
      );
    } catch (e) {
      failed = true;
      content = [
        {'type': 'text', 'text': '$e'},
      ];
    }
    _emit(run, TurnTool(run.turnId, call['name'] as String, ok: !failed));
    return {
      'type': 'tool_result',
      'tool_use_id': call['id'],
      if (failed) 'is_error': true,
      'content': [
        for (final c in content)
          if (c['type'] == 'image')
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': c['mimeType'],
                'data': c['data'],
              },
            }
          else
            {'type': 'text', 'text': c['text']},
      ],
    };
  }

  /// Goes on in a new conversation, because this one got too large.
  Future<List<String>> _startAgain(
    File file,
    String text,
    StringBuffer said,
    List<String> old,
  ) async {
    final all = '$said';
    final next = [
      _user([
        {'type': 'text', 'text': text},
        {
          'type': 'text',
          'text':
              '[From the app: you have already worked on this request, but the '
              'conversation got too long, so its earlier part was removed. All '
              'edits you made are in the project. Read it, and go on from '
              'there instead of starting anew.'
              '${all.isEmpty ? '' : ' You told the user so far:\n${all.substring(max(0, all.length - 6000))}'}]',
        },
      ]),
    ];
    await _write(file, [_header, ...next]);
    return next;
  }

  String get _header => jsonEncode({'prefix': _prefix});

  static Future<void> _write(
    File file,
    List<String> lines, {
    bool append = false,
  }) => file.writeAsString(
    [for (final l in lines) '$l\n'].join(),
    mode: append ? FileMode.append : FileMode.write,
    flush: true,
  );

  /// The messages of a conversation, or null if it cannot go on.
  Future<List<String>?> _read(String sessionId) async {
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(sessionId)) return null;
    try {
      final lines = await _file(sessionId).readAsLines();
      if (lines.isEmpty || lines.first != _header) return null;
      var tokens = 0;
      final messages = <String>[];
      for (final line in lines.skip(1)) {
        if (line.startsWith('{"tokens":')) {
          tokens = (jsonDecode(line) as Map)['tokens'] as int;
        } else {
          messages.add(line);
        }
      }
      if (messages.isEmpty || tokens > _mostToResume) return null;
      jsonDecode(messages.last); // Fails if it was only half written.
      // A request that was stopped has no count.
      final size = messages.fold(0, (sum, m) => sum + m.length);
      return size > _mostBytes ~/ 4 ? null : messages;
    } on Object {
      return null;
    }
  }

  /// Sends the conversation, again if the network or the service fails.
  Future<_Answer> _ask(
    _Run run,
    List<String> messages,
    String model,
    String effort,
  ) async {
    final progress = _tellsProgress.hasMatch(model);
    final fallback = _hasFallback.hasMatch(model);
    final head = jsonEncode({
      'model': model,
      'max_tokens': 64000,
      'stream': true,
      'cache_control': {'type': 'ephemeral'},
      'thinking': {'type': 'adaptive', if (progress) 'display': 'updates'},
      'output_config': {'effort': effort},
      if (fallback) 'fallbacks': 'default',
    });
    // The rest is text already, which is much faster than to encode pictures
    // again each time.
    final body = utf8.encode(
      '${head.substring(0, head.length - 1)},"system":$_system,'
      '"tools":$_tools,"messages":[${messages.join(',')}]}',
    );
    const waits = [2, 4, 8, 16, 30, 30, 30];
    for (var attempt = 0; ; attempt++) {
      ApiProblem problem;
      try {
        return await _send(run, body, [
          if (progress) 'thinking-display-updates-2026-08-18',
          if (fallback) 'server-side-fallback-2026-07-01',
        ]);
      } on ApiProblem catch (e) {
        if (e.retryAfter == null) rethrow;
        problem = e;
      } on IOException {
        problem = const ApiProblem(
          'Claude cannot be reached. Is the phone online?',
          retryAfter: Duration.zero,
        );
      } on TimeoutException {
        problem = const ApiProblem(
          'Claude does not answer',
          retryAfter: Duration.zero,
        );
      } on FormatException {
        problem = const ApiProblem(
          'Claude gave an answer that makes no sense',
          retryAfter: Duration.zero,
        );
      }
      if (run.stopped || attempt >= waits.length) throw problem;
      final asked = problem.retryAfter!;
      if (asked > const Duration(minutes: 3)) throw problem;
      final usual = Duration(seconds: waits[attempt]);
      await pause(asked > usual ? asked : usual);
      if (run.stopped) throw problem;
    }
  }

  /// How long nothing at all may arrive. The service sends signs of life while
  /// Claude thinks.
  static const _quiet = Duration(minutes: 2);

  Future<_Answer> _send(_Run run, List<int> body, List<String> betas) async {
    final client = run.client = _client();
    try {
      final request = await client.postUrl(
        _server.replace(path: '/v1/messages'),
      );
      _setHeaders(request, betas);
      request.headers.contentType = ContentType.json;
      request.contentLength = body.length;
      request.add(body);
      // Sending pictures over a slow network takes its time.
      final response = await request.close().timeout(
        const Duration(minutes: 5),
      );
      if (response.statusCode != 200) {
        throw _problem(
          response,
          await utf8.decodeStream(response).timeout(_quiet),
        );
      }
      final answer = _Answer();
      await for (final line
          in response
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(_quiet)) {
        if (!line.startsWith('data:')) continue;
        final event = (jsonDecode(line.substring(5)) as Map)
            .cast<String, Object?>();
        if (event['type'] == 'error') {
          final error = event['error'] as Map;
          throw ApiProblem(
            '${error['message']}',
            retryAfter:
                const {
                  'overloaded_error',
                  'api_error',
                  'rate_limit_error',
                  'timeout_error',
                }.contains(error['type'])
                ? Duration.zero
                : null,
          );
        }
        answer.take(event);
        if (event['type'] == 'message_stop') return answer;
      }
      throw const HttpException('The answer ended early');
    } finally {
      client.close(force: true);
      run.client = null;
    }
  }

  static ApiProblem _problem(HttpClientResponse response, String text) {
    final status = response.statusCode;
    var message = '';
    String? code;
    try {
      final error = (jsonDecode(text) as Map)['error'] as Map;
      message = '${error['message']}';
      code = (error['details'] as Map?)?['error_code'] as String?;
    } on Object {
      // A page from something between the phone and the service.
    }
    final wait = Duration(
      seconds: int.tryParse(response.headers.value('retry-after') ?? '') ?? 0,
    );
    if (message.contains('credit balance') || status == 402) {
      return ApiProblem(
        'Your API account has no credit left. Add some in the Claude Console',
        status: 402,
      );
    }
    if (code == 'enforced_spend_limit_reached') {
      return ApiProblem(
        'Your API account reached its spending limit',
        status: status,
      );
    }
    return switch (status) {
      401 => ApiProblem('The API key is not accepted', status: status),
      403 => ApiProblem(
        'The API key may not do this${message.isEmpty ? '' : ': $message'}',
        status: status,
      ),
      429 => ApiProblem(
        'Your API account is at its limit for now. Try again later',
        status: status,
        retryAfter: wait,
      ),
      408 || 409 || >= 500 => ApiProblem(
        'Claude is overloaded. Try again later',
        status: status,
        retryAfter: wait,
      ),
      _ => ApiProblem(
        message.isEmpty ? 'Claude refused it ($status)' : message,
        status: status,
      ),
    };
  }

  static double? _dollars(_Answer answer) {
    final price = _prices[answer.model];
    if (price == null) return null;
    int count(String name) => (answer.usage[name] as num? ?? 0).toInt();
    // Haiku costs more for long conversations.
    final times =
        answer.model!.startsWith('claude-haiku') && answer.tokens > 100000
        ? 5
        : 1;
    return times *
        (count('input_tokens') * price.input +
            count('cache_creation_input_tokens') * price.input * 1.25 +
            count('cache_read_input_tokens') * price.read +
            count('output_tokens') * price.output) /
        1e6;
  }
}

class _Run {
  _Run(this.turnId);
  final String turnId;
  HttpClient? client;
  var stopped = false;
}

/// Puts the pieces of a streamed answer together.
class _Answer {
  final _blocks = <int, Map<String, Object?>>{};
  final _inputs = <int, StringBuffer>{};
  final usage = <String, Object?>{};
  String? model;
  String? stopReason;

  void take(Map<String, Object?> event) {
    final i = event['index'] as int?;
    switch (event['type']) {
      case 'message_start':
        final message = event['message'] as Map;
        model = message['model'] as String?;
        usage.addAll((message['usage'] as Map? ?? const {}).cast());
      case 'content_block_start':
        _blocks[i!] = (event['content_block'] as Map).cast<String, Object?>();
      case 'content_block_delta':
        final block = _blocks[i!]!;
        final delta = event['delta'] as Map;
        void grow(String name) =>
            block[name] = '${block[name] ?? ''}${delta[name] ?? ''}';
        switch (delta['type']) {
          case 'text_delta':
            grow('text');
          case 'thinking_delta':
            grow('thinking');
          case 'signature_delta':
            grow('signature');
          case 'input_json_delta':
            (_inputs[i] ??= StringBuffer()).write(delta['partial_json']);
        }
      case 'content_block_stop':
        final text = '${_inputs[i] ?? ''}';
        if (text.isNotEmpty) _blocks[i]!['input'] = jsonDecode(text);
      case 'message_delta':
        stopReason = (event['delta'] as Map)['stop_reason'] as String?;
        usage.addAll((event['usage'] as Map? ?? const {}).cast());
    }
  }

  List<Map<String, Object?>> get _all => [
    for (final i in _blocks.keys.toList()..sort()) _blocks[i]!,
  ];

  /// What belongs in the conversation, unchanged. If another model took over
  /// in the middle, the unfinished thoughts and calls before that do not.
  List<Map<String, Object?>> get toSend {
    final all = _all;
    final last = all.lastIndexWhere((b) => b['type'] == 'fallback');
    return [
      for (final (i, b) in all.indexed)
        if (b['type'] == 'text'
            ? '${b['text']}'.isNotEmpty
            : i >= last || b['type'] == 'fallback')
          b,
    ];
  }

  String get message => jsonEncode({'role': 'assistant', 'content': toSend});

  List<Map<String, Object?>> get calls => [
    for (final b in toSend)
      if (b['type'] == 'tool_use') b,
  ];

  /// What it says to the user, also between its steps.
  String get words => [
    for (final b in toSend)
      if (switch (b['type']) {
            'text' => b['text'],
            'thinking' => b['thinking'],
            _ => null,
          }
          case final String text when text.trim().isNotEmpty)
        text.trim(),
  ].join('\n\n');

  /// The length of the conversation with this answer.
  int get tokens => [
    'input_tokens',
    'cache_creation_input_tokens',
    'cache_read_input_tokens',
    'output_tokens',
  ].fold(0, (sum, name) => sum + (usage[name] as num? ?? 0).toInt());
}
