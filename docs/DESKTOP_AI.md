# Editing with AI from your computer

The Mac app **Single Scene** links your phone to the AI tools on the Mac. It lives in the menu bar. Your videos stay on the phone. The AI gets your words, the layout of the project, small pictures of the footage and the words said in it.

## Install it (once, and after an update)

```bash
desktop/build.sh --install
```

This needs Flutter and Xcode. It puts "Single Scene" into Applications and opens it. Nothing else is installed.

## The app

- **Menu bar:** the icon is dim without a phone, bright with one, and blinks while an AI works. A click shows the status, running jobs with Stop, connected phones and how much of your Claude plan is used.
- **Window** ("Open"): phones and the pairing code, the AI tools and their models, AI usage of up to 30 days, the last requests, and what to add to other AI apps.
- Closing the window leaves the app in the menu bar. Quit ends it completely; nothing stays behind. It asks first if an AI is working.
- "Start when I log in" is in Settings, and off at first.
- The Mac stays awake while an AI works, but not at other times.
- Claude's plan limits are read at each request to Claude Code. Antigravity does not tell its limits, only the tokens used.

## Connect the phone

1. Open the app and choose "Phones".
2. Scan the code with the phone's camera, or copy it as text and paste it on the phone, and press "Allow and connect". This is needed once. "Make a new code" shuts out every phone.
3. The phone and the Mac must be on the same Wi-Fi. To use the Mac from anywhere, install [Tailscale](https://tailscale.com) on both, sign in with the same account, switch it on, and scan the code again. The phone shows these steps under the gear, in "Use it away from home".

## Way 1: Auto Edit on the phone

Open a project, press the star at the top, and ask. Claude Code or Antigravity must be installed and signed in on the Mac.

- The plus button adds files and ready-made instructions. The AI can look at photos, videos and PDF pages, read text, Word, Excel, PowerPoint, OpenDocument and EPUB files, and hear words in sounds. It can also put photos, videos, sounds, `.cube` looks and fonts in the project. Of other files it only gets the name and size. Say in your request what a file is for.
- You can change the AI or model at any time, also within a chat. The whole chat stays on the phone. Another AI is told what was said before, and one that you return to is told what it missed.
- The gear chooses the AI, its model and the effort, and connects another computer: install the Mac app there and scan its code. The phone is linked to one computer at a time, but a Mac can serve several phones at once.
- "Your computer does not answer" means that the Mac app is not open there, the computer sleeps, or the two are not on the same network. The app keeps trying.

## What is kept on the Mac

Your files, videos and the chats that you see stay on the phone. On the Mac:

| What | Where | When it goes |
|---|---|---|
| Identity, pairing secret, list of its conversations | `~/Library/Application Support/SingleSceneBridge/` | Stays; about 16 KB |
| Phones and requests of the last 30 days: AI, model, project name, time and tokens, but no words of the chat | `…/SingleSceneBridge/activity.json` | After 30 days |
| Working folder: one log, a settings file during a request | `…/SingleSceneBridge/work/` | At the next start or once a day |
| YouTube helper `yt-dlp`, only if the phone needed the Mac for YouTube | `…/SingleSceneBridge/youtube/` | One file, replaced; songs and videos are deleted once sent |
| Conversations of Claude Code, with the small pictures it saw | `~/.claude/projects/-Users-<you>-Library-Application-Support-SingleSceneBridge-work/` | With the chat or project, or 30 days after the last use |
| Logs of Claude Code | `~/Library/Caches/claude-cli-nodejs/…SingleSceneBridge-work/` | At the next start or once a day |
| Conversations of Antigravity, with pictures | `~/.gemini/antigravity-cli/conversations/`, `brain/`, `annotations/` | With the chat or project, or 30 days after the last use |

Chats are only deleted at once if the Mac is reachable then; otherwise after the 30 days. The 30 days are checked while the Mac app runs. Antigravity also keeps notes of some hundred bytes for each run in `implicit/`, and descriptions of our tools in `mcp/scene/` (240 KB, not growing). They do not say which program made them, so they are left alone.

## Way 2: an AI app on the computer

"Other AI apps" in the Mac app shows what to add once to Claude Code, Claude Desktop, Antigravity, Cursor or another app that supports MCP. Then, each time:

1. Keep the Mac app open.
2. On the phone, open the project and Auto Edit, choose "Desktop apps" in its settings, go back and press "Let desktop apps edit".
3. Ask in the app on the computer.
4. Press "Stop desktop apps" on the phone when done. It also ends after 30 minutes without use.

With "Work on a copy" on, the AI can only change a copy of the open timeline.

## Without the app

`packages/scene_bridge/build/scene_bridge` does the same in a Terminal window (`--help` tells more). Only one of the two can run at a time; the app waits and takes over when the other ends.
