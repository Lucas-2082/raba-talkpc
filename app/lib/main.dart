// RABA TalkPC — talk to Gemini Live by voice; when real PC work is needed,
// Gemini calls the `ask_pc` tool and the PC agent (Claude Code or Gemini CLI) does it.
//
// mic (16 kHz PCM) -> Gemini Live (WebSocket) -> voice (24 kHz PCM) playback.
// While the reply is playing the mic is not sent (prevents the speaker feeding back into the mic).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:http/http.dart' as http;
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:web_socket_channel/io.dart';

const kUrl =
    'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';
const _vpn = MethodChannel('pcvoice/vpn');

// ---------------- settings ----------------

class Settings {
  String geminiKey = '';
  String model = 'gemini-4-live';
  String language = 'ko-KR';
  String pcUrl = ''; // e.g. http://100.101.102.103:8790
  String pcToken = '';
  String name = '비서'; // what you call the assistant
  String userName = ''; // how the assistant calls you
  String persona = ''; // extra instructions
  bool autoStart = true; // start talking as soon as the app opens
  bool tailscale = true; // turn Tailscale on when the app opens, off on quit
  bool shortAnswers = true;

  static Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    final s = Settings();
    s.geminiKey = p.getString('geminiKey') ?? s.geminiKey;
    s.model = p.getString('model') ?? s.model;
    s.language = p.getString('language') ?? s.language;
    s.pcUrl = p.getString('pcUrl') ?? s.pcUrl;
    s.pcToken = p.getString('pcToken') ?? s.pcToken;
    s.name = p.getString('name') ?? s.name;
    s.userName = p.getString('userName') ?? s.userName;
    s.persona = p.getString('persona') ?? s.persona;
    s.autoStart = p.getBool('autoStart') ?? s.autoStart;
    s.tailscale = p.getBool('tailscale') ?? s.tailscale;
    s.shortAnswers = p.getBool('shortAnswers') ?? s.shortAnswers;
    return s;
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('geminiKey', geminiKey.trim());
    await p.setString('model', model.trim());
    await p.setString('language', language.trim());
    await p.setString('pcUrl', pcUrl.trim().replaceAll(RegExp(r'/+$'), ''));
    await p.setString('pcToken', pcToken.trim());
    await p.setString('name', name.trim());
    await p.setString('userName', userName.trim());
    await p.setString('persona', persona.trim());
    await p.setBool('autoStart', autoStart);
    await p.setBool('tailscale', tailscale);
    await p.setBool('shortAnswers', shortAnswers);
  }

  String systemPrompt(String context) {
    final you = userName.isEmpty ? '사용자' : userName;
    final b = StringBuffer()
      ..write('너는 「$name」의 목소리다. $you와 말로 대화한다. ')
      ..write('말하듯이 자연스럽게 답한다. 평소 대화·인사·일반 상식은 네가 바로 답한다. ')
      ..write('$you의 PC·파일·작업·프로젝트에 관한 것, 그리고 PC에서 해야 하는 일(만들기·고치기·찾기·확인하기·실행하기)은 '
          '반드시 ask_pc 도구로 PC의 에이전트에게 맡기고, 그 답을 자연스럽게 전한다. 모르는 것은 지어내지 않는다. ')
      ..write('도구를 부르기 전에 「네, PC에 확인해 볼게요」처럼 아주 짧게 먼저 말한다. ')
      ..write('대화를 끝내자는 말에는 「네, 종료합니다」라고만 한다. ');
    if (shortAnswers) b.write('답은 한두 문장으로 짧게, 화면을 보라는 말·긴 목록·숫자 나열은 하지 않는다. ');
    if (persona.isNotEmpty) b.write('\n$persona');
    if (context.isNotEmpty) b.write('\n\n[PC가 알려 준 지금 상황]\n$context');
    return b.toString();
  }
}

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const LivePage(),
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(brightness: Brightness.dark, colorSchemeSeed: Colors.teal, useMaterial3: true),
    ));

// ---------------- main screen ----------------

class LivePage extends StatefulWidget {
  const LivePage({super.key});
  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  Settings _s = Settings();
  final _rec = AudioRecorder();
  IOWebSocketChannel? _ws;
  StreamSubscription? _micSub, _wsSub;
  bool _on = false;
  String _status = '꺼짐';
  final List<String> _lines = [];
  String _me = '', _bot = '', _ctx = '';
  int _pending = 0; // audio chunks not yet played (approx.)
  DateTime _quietUntil = DateTime(0);
  bool _endAfterTurn = false;

  bool get _speaking => _pending > 0 || DateTime.now().isBefore(_quietUntil);

  // "<name>야 끝", "대화 끝" … (spaces removed). Plain "종료해 줘" is NOT matched,
  // so asking the PC to "finish a job" does not close the app.
  RegExp get _endRe => RegExp('(${RegExp.escape(_s.name.replaceAll(' ', ''))}(야|아)?(끝|종료|그만)|대화(끝|종료))');

  @override
  void initState() {
    super.initState();
    FlutterPcmSound.setLogLevel(LogLevel.none);
    FlutterPcmSound.setFeedCallback((remaining) {
      if (remaining == 0) {
        _pending = 0;
        _quietUntil = DateTime.now().add(const Duration(milliseconds: 400));
      }
    });
    _boot();
  }

  Future<void> _boot() async {
    _s = await Settings.load();
    if (!mounted) return;
    setState(() {});
    if (_s.geminiKey.isEmpty) {
      _set('먼저 설정에서 Gemini API 키를 넣어 주세요');
      await _openSettings();
      return;
    }
    if (_s.tailscale) {
      _set('Tailscale 켜는 중…');
      try {
        await _vpn.invokeMethod('on');
      } catch (_) {}
      await Future.delayed(const Duration(seconds: 3));
    }
    if (mounted && _s.autoStart && !_on) _start();
  }

  Future<void> _openSettings() async {
    if (_on) await _stop();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsPage(s: _s)));
    _s = await Settings.load();
    _set(_s.geminiKey.isEmpty ? 'Gemini API 키가 없습니다' : '꺼짐');
  }

  // Quit: stop talking -> Tailscale off -> close the app
  Future<void> _quit() async {
    if (_on) await _stop();
    if (_s.tailscale) {
      try {
        await _vpn.invokeMethod('off');
      } catch (_) {}
    }
    await SystemNavigator.pop();
  }

  Future<void> _quitAfterSpeech() async {
    for (var i = 0; i < 40 && _speaking; i++) {
      await Future.delayed(const Duration(milliseconds: 250));
    }
    await _quit();
  }

  Future<void> _toggle() async => _on ? _stop() : _start();

  Map<String, String> get _pcHeaders => {
        'Content-Type': 'application/json',
        if (_s.pcToken.isNotEmpty) 'Authorization': 'Bearer ${_s.pcToken}',
      };

  Future<void> _start() async {
    if (_s.geminiKey.isEmpty) return _set('Gemini API 키가 없습니다');
    if (!await _rec.hasPermission()) return _set('마이크 권한이 필요합니다');
    setState(() => _on = true);
    WakelockPlus.enable();
    await FlutterPcmSound.setup(sampleRate: 24000, channelCount: 1);
    await FlutterPcmSound.setFeedThreshold(2400);
    await _connect();
    final stream = await _rec.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1, echoCancel: true, noiseSuppress: true));
    _micSub = stream.listen((chunk) {
      if (_ws == null || _speaking) return;
      _ws!.sink.add(jsonEncode({
        'realtimeInput': {
          'audio': {'data': base64Encode(chunk), 'mimeType': 'audio/pcm;rate=16000'}
        }
      }));
    });
  }

  Future<void> _connect() async {
    _set('연결 중…');
    _ctx = '';
    if (_s.pcUrl.isNotEmpty) {
      try {
        final r = await http.get(Uri.parse('${_s.pcUrl}/context'), headers: _pcHeaders).timeout(const Duration(seconds: 4));
        if (r.statusCode == 200) _ctx = (jsonDecode(utf8.decode(r.bodyBytes))['text'] ?? '') as String;
      } catch (_) {
        _ctx = '(PC에 연결되지 않음: PC 일은 지금 할 수 없다고 말할 것)';
      }
    }
    _ws = IOWebSocketChannel.connect(Uri.parse(kUrl), headers: {'x-goog-api-key': _s.geminiKey});
    _wsSub = _ws!.stream.listen(_onMsg, onDone: () {
      if (_on) {
        _set('다시 연결 중…');
        Future.delayed(const Duration(seconds: 1), () {
          if (_on) _connect();
        });
      }
    }, onError: (e) => _set('연결 오류: $e'));
    _ws!.sink.add(jsonEncode({
      'setup': {
        'model': 'models/${_s.model}',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {'languageCode': _s.language}
        },
        'systemInstruction': {
          'parts': [
            {'text': _s.systemPrompt(_ctx)}
          ]
        },
        if (_s.pcUrl.isNotEmpty)
          'tools': [
            {
              'functionDeclarations': [
                {
                  'name': 'ask_pc',
                  'description': '사용자의 PC에서 돌고 있는 AI 에이전트에게 질문이나 할 일을 맡기고, 결과를 받는다.',
                  'parameters': {
                    'type': 'object',
                    'properties': {
                      'request': {'type': 'string', 'description': '사용자가 원하는 것을 그대로'}
                    },
                    'required': ['request']
                  }
                }
              ]
            }
          ],
        'inputAudioTranscription': {},
        'outputAudioTranscription': {},
      }
    }));
  }

  void _onMsg(dynamic raw) {
    final m = jsonDecode(raw is String ? raw : utf8.decode(raw as List<int>)) as Map<String, dynamic>;
    if (m.containsKey('setupComplete')) return _set('듣고 있습니다 — 말씀하세요');
    if (m.containsKey('goAway')) return; // server will close soon -> reconnect in onDone
    final tc = m['toolCall'] as Map<String, dynamic>?;
    if (tc != null) {
      for (final fc in (tc['functionCalls'] as List? ?? [])) {
        _askPc(fc as Map<String, dynamic>);
      }
      return;
    }
    final sc = m['serverContent'] as Map<String, dynamic>?;
    if (sc == null) return;
    final it = sc['inputTranscription']?['text'];
    if (it is String && it.isNotEmpty) {
      _me += it;
      if (_endRe.hasMatch(_me.replaceAll(' ', ''))) _endAfterTurn = true;
    }
    final ot = sc['outputTranscription']?['text'];
    if (ot is String && ot.isNotEmpty) _bot += ot;
    for (final p in (sc['modelTurn']?['parts'] as List? ?? [])) {
      final d = p['inlineData']?['data'];
      if (d is String) {
        final bytes = base64Decode(d);
        _pending++;
        FlutterPcmSound.feed(PcmArrayInt16(bytes: ByteData.sublistView(bytes)));
        _status = '말하는 중…';
      }
    }
    if (sc['turnComplete'] == true) {
      if (_me.trim().isNotEmpty) _lines.add('나: ${_me.trim()}');
      if (_bot.trim().isNotEmpty) _lines.add('${_s.name}: ${_bot.trim()}');
      _me = _bot = '';
      _status = '듣고 있습니다';
      if (_endAfterTurn) {
        _endAfterTurn = false;
        _quitAfterSpeech(); // after "네, 종료합니다" has been spoken
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _askPc(Map<String, dynamic> fc) async {
    final q = (fc['args']?['request'] ?? '').toString();
    _lines.add('→ PC: $q');
    _set('PC가 일하는 중…');
    String ans;
    try {
      final r = await http
          .post(Uri.parse('${_s.pcUrl}/ask'), body: jsonEncode({'text': q}), headers: _pcHeaders)
          .timeout(const Duration(seconds: 180));
      ans = r.statusCode == 401
          ? 'PC 암호(토큰)가 맞지 않습니다.'
          : (jsonDecode(utf8.decode(r.bodyBytes))['text'] ?? '') as String;
    } catch (e) {
      ans = 'PC에 연결하지 못했습니다.';
    }
    _lines.add('← PC: $ans');
    _ws?.sink.add(jsonEncode({
      'toolResponse': {
        'functionResponses': [
          {
            'id': fc['id'],
            'name': fc['name'],
            'response': {'result': ans}
          }
        ]
      }
    }));
    if (mounted) setState(() {});
  }

  Future<void> _stop() async {
    setState(() => _on = false);
    await _micSub?.cancel();
    await _rec.stop();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = null;
    await FlutterPcmSound.release();
    _pending = 0;
    WakelockPlus.disable();
    _set('꺼짐');
  }

  void _set(String s) {
    if (mounted) setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('라바 톡PC'), actions: [
        IconButton(onPressed: _openSettings, icon: const Icon(Icons.settings), tooltip: '설정'),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: OutlinedButton.icon(
            onPressed: _quit,
            icon: const Icon(Icons.power_settings_new, size: 18),
            label: const Text('종료'),
          ),
        ),
      ]),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 110,
              child: FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: _on ? Colors.red.shade700 : cs.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
                onPressed: _toggle,
                child: Text(_on ? '끄기' : '대화 켜기', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 12),
            Text(_status, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20)),
            const Divider(height: 24),
            Expanded(
              child: ListView(
                reverse: true,
                children: _lines.reversed
                    .map((l) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(l,
                              style: TextStyle(
                                  fontSize: 17, color: l.startsWith('나:') ? Colors.white70 : cs.primary)),
                        ))
                    .toList(),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------- settings screen ----------------

class SettingsPage extends StatefulWidget {
  final Settings s;
  const SettingsPage({super.key, required this.s});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Settings s = widget.s;
  bool _showKey = false;

  Widget _field(String label, String value, ValueChanged<String> on,
      {String? hint, String? help, bool secret = false, int lines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        initialValue: value,
        obscureText: secret && !_showKey,
        maxLines: secret ? 1 : lines,
        decoration: InputDecoration(
            labelText: label, hintText: hint, helperText: help, helperMaxLines: 3, border: const OutlineInputBorder()),
        onChanged: on,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('설정'), actions: [
        TextButton(
          onPressed: () async {
            await s.save();
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('저장', style: TextStyle(fontSize: 18)),
        ),
      ]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          _field('Gemini API 키 (필수)', s.geminiKey, (v) => s.geminiKey = v,
              hint: 'aistudio.google.com 에서 받은 키',
              help: '대화하는 목소리(Gemini)를 쓰기 위한 열쇠. 남에게 보여 주지 마세요.', secret: true),
          CheckboxListTile(
              value: _showKey,
              onChanged: (v) => setState(() => _showKey = v ?? false),
              title: const Text('키 보이기'),
              contentPadding: EdgeInsets.zero),
          _field('PC 주소', s.pcUrl, (v) => s.pcUrl = v, hint: 'http://100.x.x.x:8790',
              help: 'PC의 Tailscale 주소 + :8790. 비워 두면 PC 일 없이 대화만 합니다.'),
          _field('PC 암호 (토큰)', s.pcToken, (v) => s.pcToken = v, hint: '예: blue-river-2026-xk',
              help: '남이 내 PC에 일을 시키지 못하게 막는 암호. PC 다리(PCVOICE_TOKEN)에 넣은 것과 똑같이 넣으세요.', secret: true),
          _field('비서 이름', s.name, (v) => s.name = v, help: '「○○야 끝」이라고 말하면 앱이 꺼집니다.'),
          _field('내 호칭', s.userName, (v) => s.userName = v, hint: '예: 지민님', help: '비서가 나를 부를 때 쓰는 말.'),
          _field('추가 지침 (선택)', s.persona, (v) => s.persona = v, hint: '예: 나는 디자이너다. 답은 존댓말로.', help: '비서가 늘 알고 있으면 좋은 것 (선택).', lines: 3),
          _field('모델', s.model, (v) => s.model = v, help: '보통은 그대로 두세요.'),
          _field('언어 코드', s.language, (v) => s.language = v, hint: 'ko-KR, en-US …', help: '비서가 말할 언어. 한국어는 ko-KR.'),
          SwitchListTile(
              value: s.autoStart,
              onChanged: (v) => setState(() => s.autoStart = v),
              title: const Text('앱을 열면 바로 대화 시작')),
          SwitchListTile(
              value: s.tailscale,
              onChanged: (v) => setState(() => s.tailscale = v),
              title: const Text('Tailscale 자동 켜기/끄기'),
              subtitle: const Text('앱을 열 때 켜고, 종료할 때 끔')),
          SwitchListTile(
              value: s.shortAnswers,
              onChanged: (v) => setState(() => s.shortAnswers = v),
              title: const Text('짧게 대답하기')),
        ]),
      ),
    );
  }
}
