# Editing with AI from your computer

`scene_bridge` is a small Mac program that links your phone to the AI tools on the Mac. It has no window; it runs in Terminal. Your videos stay on the phone. The AI gets your words, the layout of the project, small pictures of the footage and the words said in it.

## Build it (once, and after an update)

```bash
cd packages/scene_bridge
dart pub get
dart compile exe bin/scene_bridge.dart -o build/scene_bridge
```

## Connect the phone

1. Run `packages/scene_bridge/build/scene_bridge` and leave it running. The Mac must stay awake.
2. Scan the code it shows with the phone's camera, or paste the text below it, and press "Allow and connect". This is needed once.
3. The phone and the Mac must be on the same Wi-Fi, or both on Tailscale.

## Way 1: Auto Edit on the phone

Open a project, press the star at the top, and ask. Claude Code or Antigravity must be installed and signed in on the Mac.

- The plus button adds files and ready-made instructions. The AI can look at photos, videos and PDF pages, read text, Word, Excel, PowerPoint, OpenDocument and EPUB files, and hear words in sounds. It can also put photos, videos, sounds, `.cube` looks and fonts in the project. Of other files it only gets the name and size. Say in your request what a file is for.
- You can change the AI or model at any time, also within a chat. The whole chat stays on the phone. Another AI is told what was said before, and one that you return to is told what it missed.
- The gear chooses the AI, its model and the effort, and connects another computer: run `scene_bridge` there and scan its code. The app is linked to one computer at a time.
- "Your computer does not answer" means that `scene_bridge` is not running there, the computer sleeps, or the two are not on the same network. The app keeps trying.

## What is kept on the Mac

Your files, videos and the chats that you see stay on the phone. On the Mac:

| What | Where | When it goes |
|---|---|---|
| Identity, pairing secret, list of its conversations | `~/Library/Application Support/SingleSceneBridge/` | Stays; about 16 KB |
| Working folder: one log, a settings file during a request | `…/SingleSceneBridge/work/` | At the next start or once a day |
| YouTube helper `yt-dlp`, only if the phone needed the Mac for YouTube | `…/SingleSceneBridge/youtube/` | One file, replaced; songs are deleted once sent |
| Conversations of Claude Code, with the small pictures it saw | `~/.claude/projects/-Users-<you>-Library-Application-Support-SingleSceneBridge-work/` | With the chat or project, or 30 days after the last use |
| Logs of Claude Code | `~/Library/Caches/claude-cli-nodejs/…SingleSceneBridge-work/` | At the next start or once a day |
| Conversations of Antigravity, with pictures | `~/.gemini/antigravity-cli/conversations/`, `brain/`, `annotations/` | With the chat or project, or 30 days after the last use |

Chats are only deleted at once if the Mac is reachable then; otherwise after the 30 days. The 30 days are checked while `scene_bridge` runs. Antigravity also keeps notes of some hundred bytes for each run in `implicit/`, and descriptions of our tools in `mcp/scene/` (240 KB, not growing). They do not say which program made them, so they are left alone.

## Way 2: an AI app on the computer

Run `scene_bridge --help` once. It prints what to add to Claude Code, Claude Desktop, Antigravity, Cursor or another app that supports MCP. Then, each time:

1. Keep `scene_bridge` running.
2. On the phone, open the project and Auto Edit, choose "Desktop apps" in its settings, go back and press "Let desktop apps edit".
3. Ask in the app on the computer.
4. Press "Stop desktop apps" on the phone when done. It also ends after 30 minutes without use.

With "Work on a copy" on, the AI can only change a copy of the open timeline.
