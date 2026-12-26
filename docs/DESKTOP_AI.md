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

- The plus button adds photos or videos as references, and ready-made instructions.
- The gear chooses the AI, its model and the effort, and connects another computer: run `scene_bridge` there and scan its code. The app is linked to one computer at a time.
- "Your computer does not answer" means that `scene_bridge` is not running there, the computer sleeps, or the two are not on the same network. The app keeps trying.

Conversations are kept on the Mac so that a chat can go on later. They are deleted when you delete the chat or its project, or 30 days after their last use. Nothing else piles up; the YouTube helper is one file that is replaced.

## Way 2: an AI app on the computer

Run `scene_bridge --help` once. It prints what to add to Claude Code, Claude Desktop, Antigravity, Cursor or another app that supports MCP. Then, each time:

1. Keep `scene_bridge` running.
2. On the phone, open the project and Auto Edit, choose "Desktop apps" in its settings, go back and press "Let desktop apps edit".
3. Ask in the app on the computer.
4. Press "Stop desktop apps" on the phone when done. It also ends after 30 minutes without use.

With "Work on a copy" on, the AI can only change a copy of the open timeline.
