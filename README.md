<p align="center"><img src="docs/icon/icon_512.png" width="140" alt="RABA TalkPC icon"></p>

# 라바 톡PC (RABA TalkPC) — 밖에서도 PC 클로드와 음성대화하기

폰으로 AI 비서와 **사람처럼 자연스럽게 말로 대화**하고, 필요할 때는 **집 PC의 AI 에이전트가 실제 일**(파일 찾기·고치기·프로그램 실행·작업 확인)까지 하게 만드는 오픈소스 앱입니다.

- **말하는 입 = Gemini Live** — 첫 소리까지 약 0.4초. 끼어들 틈 없이 자연스럽게 대화합니다.
- **일하는 손 = PC의 에이전트** — **Claude Code** 또는 **Gemini CLI** 중에서 고릅니다.
- **어디서나** — Tailscale(무료 개인 VPN)로 집 밖에서도 내 PC에 안전하게 연결됩니다.

> English summary is at the bottom.

---

## 왜 둘을 연결하나요?

| | 말로 대화 | 내 PC 조작 | 하던 일 기억 |
|---|---|---|---|
| Gemini Live 혼자 | ⭕ 빠르고 자연스러움 | ❌ | ❌ (대화 끄면 잊음) |
| Claude Code / Gemini CLI 혼자 | ❌ (실시간 음성 없음) | ⭕ | ⭕ (프로젝트·메모리) |
| **라바 톡PC (둘을 연결)** | ⭕ | ⭕ | ⭕ |

평소 대화·상식 질문은 Gemini가 바로 답하고, PC가 필요한 말(「어제 만든 파일 어디 있어?」, 「빌드 다시 돌려 줘」)이 나오면 Gemini가 `ask_pc` 도구로 PC 에이전트에게 일을 넘긴 뒤, 받은 결과를 자기 목소리로 들려줍니다.

## 어떻게 이어져 있나

```
[폰 앱]  --마이크 소리-->  [Gemini Live]  --목소리-->  [폰 앱]
                               |
                     ask_pc 도구 호출 (PC 일이 필요할 때)
                               v
[폰 앱]  --Tailscale VPN-->  [PC 다리 pc_voice_bridge.py :8790]
                               |
              Claude Code 채널  또는  Gemini CLI 명령 실행
                               v
                     [PC 에이전트가 일하고 한두 문장으로 답]
                               |
          답 --> 폰 앱 --> Gemini가 목소리로 말해 줌
```

1. 폰 앱이 마이크 소리(16 kHz)를 Gemini Live로 보내고, Gemini의 목소리(24 kHz)를 받아 재생합니다.
2. 대화를 시작할 때 PC에서 「지금 상황」(할 일 목록 등, 선택)을 받아 Gemini에게 알려 줍니다.
3. PC 일이 필요하면 Gemini가 `ask_pc`를 부릅니다. 부르기 전에 「PC에 확인해 볼게요」라고 먼저 말합니다.
4. 폰 앱이 요청을 Tailscale을 거쳐 PC 다리(`POST /ask`)로 보냅니다.
5. PC 다리가 요청을 PC 에이전트에게 넘깁니다.
6. 에이전트의 답이 폰 앱으로 돌아오고, Gemini가 그 답을 말해 줍니다.

---

## 준비물

| 무엇 | 어디서 | 비용 |
|---|---|---|
| 안드로이드 폰 | — | — |
| 윈도우 PC (켜 둔 상태) | — | — |
| Gemini API 키 | https://aistudio.google.com/apikey | 무료 등급으로 시작 가능 |
| Tailscale | https://tailscale.com (PC·폰 둘 다 설치, 같은 계정) | 개인 무료 |
| Python 3.9 이상 | https://www.python.org | 무료 |
| PC 에이전트 (둘 중 하나) | **Claude Code** (https://claude.com/claude-code) 또는 **Gemini CLI** (https://github.com/google-gemini/gemini-cli) | 각 서비스 요금제 |

---

## 처음 보는 말 쉽게 알기

| 말 | 쉽게 말하면 | 어디에 넣나 |
|---|---|---|
| **Gemini API 키** | 구글 AI 목소리(Gemini)를 쓰기 위한 **열쇠**. 남에게 보이면 남이 내 사용량을 씁니다. | 폰 앱 설정 「Gemini API 키」 |
| **Tailscale** | 내 폰과 내 PC만 연결되는 **무료 비밀 통로**(VPN). 집 밖에서도 PC에 닿게 해 줍니다. | PC·폰에 앱 설치 후 같은 계정 로그인 |
| **PC 주소** | Tailscale이 PC에 붙여 준 주소(`100.`으로 시작) + `:8790` | 폰 앱 설정 「PC 주소」 |
| **PC 다리** | 폰의 부탁을 받아 PC의 AI에게 전해 주는 작은 프로그램 (`bridge/pc_voice_bridge.py`) | PC에서 켜 둠 |
| **PC 암호 (토큰)** | 아래 상자 참고 | PC 다리 + 폰 앱, **두 곳에 똑같이** |
| **PC 에이전트** | PC에서 실제로 일하는 AI. Claude Code 또는 Gemini CLI | PC에 설치 |

> ### 🔑 PC 암호(토큰)란?
> - **무엇:** 내가 정하는 비밀 글자입니다. 12자 이상 아무 글자나 됩니다. 예: `blue-river-2026-xk`
> - **왜 필요:** PC 다리는 "말 한마디로 PC에 일을 시키는 문"입니다. 회사·카페 와이파이처럼 같은 망에 남이 있을 때, 암호가 없으면 남이 내 PC에 명령을 보낼 수도 있습니다. 암호가 맞는 요청만 받도록 막아 줍니다.
> - **어디에 넣나 (두 곳, 똑같이):**
>   1. **PC:** PC 다리 설정의 `PCVOICE_TOKEN` (`.mcp.json` 또는 `start_gemini_cli.bat`)
>   2. **폰:** 라바 톡PC 앱 설정의 「PC 암호 (토큰)」 칸
> - 두 곳이 다르면 앱이 「PC 암호(토큰)가 맞지 않습니다」라고 알려 줍니다.

---

## 설치 순서

### 1단계 — Gemini API 키 받기
1. **PC의 브라우저에서** https://aistudio.google.com/apikey 에 들어가 「API 키 만들기」를 누릅니다.
2. 키를 복사해 둡니다. **남에게 보여 주거나 인터넷에 올리지 마세요.**

### 2단계 — Tailscale 설치 (PC와 폰)
1. **PC에서** https://tailscale.com/download 로 설치하고 로그인합니다.
2. **폰의 Play 스토어에서** 「Tailscale」을 설치하고 **같은 계정**으로 로그인합니다.
3. **PC의 작업 표시줄 Tailscale 아이콘**을 눌러 PC 주소(`100.x.x.x`)를 확인해 둡니다.

### 3단계 — 이 저장소 받기
**PC에서** 오른쪽 위 초록색 「Code」 → 「Download ZIP」으로 받아 압축을 풉니다. 예: `C:\raba-talkpc`
(git을 쓰면 `git clone` 해도 됩니다.)

### 4단계 — PC 다리 켜기 (둘 중 하나)

먼저 **나만의 암호(토큰)**를 하나 정합니다. 12자 이상 아무 글자나 됩니다. 예: `blue-river-2026-xk`
폰 앱에도 같은 암호를 넣게 됩니다.

#### 방법 A — Claude Code를 일꾼으로 (추천: 하던 일을 그대로 이어서 함)
1. Claude Code로 일하는 **내 프로젝트 폴더**에 `.mcp.json` 파일을 만듭니다. 내용은 `bridge/mcp.json.example`을 복사해서:
   - `args`의 경로를 실제 `pc_voice_bridge.py` 위치로 바꾸고,
   - `PCVOICE_TOKEN`을 내 암호로 바꿉니다.
   - (선택) `PCVOICE_CONTEXT_FILE`에 할 일 목록 같은 메모 파일 경로를 넣으면, 대화를 시작할 때 Gemini가 그 내용을 알고 시작합니다.
   - `python`이 안 잡히면 `command`에 python.exe 전체 경로를 넣습니다.
2. Claude Code를 **채널 기능을 켜서** 시작합니다:
   ```
   claude --dangerously-load-development-channels server:pc_voice
   ```
   처음 한 번 `.mcp.json` 서버를 허용할지 물으면 허용합니다. 매번 치기 번거로우면 `bridge/start_claude.bat`의 폴더 경로만 고쳐서 바탕화면에 두고 두 번 누르세요.
3. 이 Claude Code 창은 **켜 둔 채로** 두면 됩니다. 폰에서 온 요청이 이 창에 들어와 처리됩니다.

> ⚠ Claude Code 안에서 `/mcp` → 다시 연결을 하면 채널이 살아나지 않습니다. 채널이 안 되면 Claude Code를 **종료하고 위 명령으로 다시 시작**하세요.

#### 방법 B — Gemini CLI를 일꾼으로 (Gemini만으로 전부)
1. Gemini CLI를 설치하고 한 번 실행해 로그인해 둡니다.
2. `bridge/start_gemini_cli.bat`를 열어 `PCVOICE_TOKEN`(내 암호)과 `cd` 폴더(Gemini가 일할 폴더)를 바꿉니다.
3. 그 파일을 두 번 누르면 PC 다리가 켜집니다. 창은 켜 둡니다.
   - 내부적으로 요청마다 `gemini -y -p "<요청>"`을 실행합니다. `-y`는 확인 없이 실행하는 옵션이니, 일할 폴더를 꼭 정해 두세요.
   - 다른 CLI 에이전트도 됩니다: `--cmd "claude -p"` 처럼 바꾸면 Claude Code를 한 번씩 실행하는 방식으로도 쓸 수 있습니다.

### 5단계 — PC 방화벽 열기 (Tailscale 대역만)
**PC의 시작 메뉴에서 「PowerShell」을 오른쪽 클릭 → 관리자로 실행**하고 아래 한 줄을 붙여 넣습니다:
```
New-NetFirewallRule -DisplayName PCVoice8790 -Direction Inbound -Protocol TCP -LocalPort 8790 -RemoteAddress 100.64.0.0/10 -Action Allow
```
공유기 포트포워딩은 **하지 않습니다.** Tailscale로 연결된 내 기기만 들어올 수 있습니다.

### 6단계 — 폰에 앱 설치
- **쉬운 방법:** **폰의 브라우저에서** 아래 링크를 열어 `raba_talkpc.apk`를 받아 설치합니다.
  👉 https://github.com/Lucas-2082/raba-talkpc/raw/main/release/raba_talkpc.apk
  (출처를 알 수 없는 앱 설치 허용이 필요할 수 있습니다.) 이 APK에는 아무 키도 들어 있지 않습니다.
- **직접 빌드:** Flutter를 설치한 PC에서
  ```
  cd app
  flutter pub get
  flutter build apk --release
  ```
  `app/build/app/outputs/flutter-apk/app-release.apk`가 만들어집니다.

### 7단계 — 앱 설정
**폰의 라바 톡PC 앱에서** 처음 열면 설정 화면이 나옵니다:

| 칸 | 넣을 것 |
|---|---|
| Gemini API 키 | 1단계에서 받은 키 |
| PC 주소 | `http://<PC의 Tailscale 주소>:8790` 예: `http://100.101.102.103:8790` (비우면 대화만 함) |
| PC 암호 (토큰) | 4단계에서 정한 암호 |
| 비서 이름 | 부를 이름. 「○○야 끝」이라고 하면 앱이 종료됩니다 |
| 내 호칭 | 비서가 나를 부를 말 (예: 지민님) |
| 추가 지침 | 비서에게 알려 둘 것 (선택) |
| 모델 / 언어 코드 | 기본값 그대로 (`gemini-4-live`, `ko-KR`) |
| 스위치 | 앱 열면 바로 대화 시작 / Tailscale 자동 켜기·끄기 / 짧게 대답하기 |

오른쪽 위 「저장」을 누르면 끝입니다.

<img src="docs/shots/01_settings_empty.png" width="260" alt="설정 화면 1"> <img src="docs/shots/02_settings_bottom.png" width="260" alt="설정 화면 2">

설정 화면의 칸마다 아래에 무엇을 넣는지 설명이 붙어 있습니다.

---

## 사용법

- **앱을 열면** Tailscale이 켜지고 3초 뒤 대화가 저절로 시작됩니다. 그냥 말하면 됩니다.
- **평소 대화:** 「오늘 날씨 어때?」, 「이 단어 영어로 뭐야?」 → Gemini가 바로 답합니다.
- **PC 일:** 「PC에서 어제 만든 파일 찾아 줘」, 「오늘 할 일 뭐 남았어?」 → 「PC에 확인해 볼게요」 하고 PC 에이전트의 답을 들려줍니다. 일에 따라 몇 초~몇 분 걸립니다 (최대 약 3분 기다림).
- **끝내기:** 오른쪽 위 작은 **종료** 버튼, 또는 「○○야 끝」, 「대화 끝」이라고 말하면 대화·Tailscale·앱이 함께 꺼집니다.
- 화면의 큰 버튼으로 대화를 잠깐 끄고 켤 수 있고, ⚙ 버튼으로 설정을 바꿀 수 있습니다.

---

## 문제 해결

| 증상 | 원인 / 해결 |
|---|---|
| 「PC에 연결하지 못했습니다」 | PC 다리가 꺼져 있음, PC 주소 틀림, 방화벽(5단계) 안 열림, 폰 Tailscale 꺼짐 |
| 「PC 암호(토큰)가 맞지 않습니다」 | 앱의 암호와 PC 다리의 `PCVOICE_TOKEN`이 다름 |
| 「PC가 아직 답하지 못했습니다」 | Claude Code 창이 다른 일 중이거나, 채널 플래그 없이 켜짐 → 4단계 명령으로 다시 시작 |
| Claude Code 창에 요청이 안 들어옴 | `/mcp` 재연결로는 안 됨. Claude Code를 종료하고 `--dangerously-load-development-channels server:pc_voice`로 다시 시작 |
| 옆 TV·라디오 소리에 반응 | Gemini가 주변 말도 사용자 말로 알아들을 수 있음. 조용한 곳에서 쓰거나 소리를 줄이세요 |
| 연결 오류 / 대답 없음 | Gemini API 키 확인, 무료 등급 하루 사용량 한도 확인 |

PC 다리 기록은 `bridge/pc_voice_bridge.log`에 남습니다.

## 보안 · 주의할 점
- **API 키·암호를 코드에 넣어 공유하지 마세요.** 이 앱은 키를 폰 안 설정에만 저장합니다.
- PC 다리는 **암호(토큰)가 맞고**, **내 PC·공유기 내부·Tailscale 주소**에서 온 요청만 받습니다.
- 폰에서 말 한마디로 PC 에이전트가 일을 하므로, Claude Code의 권한 설정(무엇을 묻지 않고 해도 되는지)과 Gemini CLI의 `-y` 옵션을 신중히 정하세요.
- Gemini Live 무료 등급에는 사용량 한도가 있습니다.

## 폴더 구성
```
app/      안드로이드 앱 (Flutter)  — lib/main.dart 하나에 화면·대화·설정이 다 있음
bridge/   PC 다리 (Python 표준 라이브러리만 사용) + 실행 예시
docs/     사용설명 자료
```

## 기술 메모 (만들고 싶은 분께)
- Gemini Live: `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`, setup에 `responseModalities: [AUDIO]`, `speechConfig.languageCode`, `systemInstruction`, `tools.functionDeclarations`(ask_pc), `inputAudioTranscription`/`outputAudioTranscription`. 소리는 `realtimeInput.audio`(pcm 16 kHz)로 보내고, `toolCall` → `toolResponse.functionResponses`로 답합니다.
- 답을 말하는 동안에는 마이크를 보내지 않습니다(스피커 소리가 다시 들어가는 것 방지).
- Claude Code 채널: MCP 서버가 `capabilities.experimental["claude/channel"]`을 알리고 `notifications/claude/channel`을 보내면 대화창에 메시지로 들어옵니다. 답은 `reply` 도구로 받습니다.
- Tailscale 켜기·끄기: `com.tailscale.ipn.CONNECT_VPN` / `DISCONNECT_VPN` 방송을 `com.tailscale.ipn/.IPNReceiver`로 보냅니다 (매니페스트에 `<queries><package android:name="com.tailscale.ipn"/></queries>` 필요).
- 빌드 팁: 오래된 오디오 플러그인 때문에 `android/build.gradle.kts`에서 하위 프로젝트 compileSdk를 36으로 올리고, `gradle.properties`에 `kotlin.incremental=false`를 넣었습니다.

## 라이선스
MIT

---

## English summary

**RABA TalkPC** lets you talk to Gemini Live by voice from your Android phone, anywhere, and hand real work to an AI agent on your home PC (Claude Code or Gemini CLI).

- Phone app (Flutter, `app/`) streams mic audio to Gemini Live and plays its voice. Gemini gets an `ask_pc` tool.
- When the conversation needs the PC, the app sends the request over Tailscale to `bridge/pc_voice_bridge.py` (stdlib-only Python, port 8790, bearer-token + private/Tailscale-IP only).
- **Claude Code mode:** the bridge is an MCP *channel* server; requests appear in your running Claude Code session (`claude --dangerously-load-development-channels server:pc_voice`) and Claude answers with the `reply` tool.
- **Command mode:** `python pc_voice_bridge.py --mode command --cmd "gemini -y -p"` runs any CLI agent per request.
- Setup: Gemini API key → Tailscale on PC & phone → start the bridge with your own `PCVOICE_TOKEN` → allow TCP 8790 from 100.64.0.0/10 in the firewall → install the APK (`release/raba_talkpc.apk`) → enter key, PC address and token in the app settings.
- Say "<assistant name> 끝" / "대화 끝" or tap the small quit button to stop talking, turn Tailscale off and close the app.
