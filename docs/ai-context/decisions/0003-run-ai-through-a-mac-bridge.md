# 0003. Run AI through a Mac bridge

**Status:** Accepted
**Date:** 2026-12-25

## Context

The owner wants to use AI tools already installed on a Mac from a chat in the mobile app, including away from home, with work continuing in the background.

## Decision

We will build a Dart bridge that starts `claude` or `agy` headless and exposes a localhost MCP server. Tool calls are forwarded to the phone, which owns the project. The AI session uses a `connectedDevice` foreground service.

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| MCP server on the phone, reached directly | Exposes the phone to the network; nothing would start the CLI |
| Copy the project to the Mac and edit there | Large media transfers and conflicting copies |
| Call an AI API from the phone | Does not use the owner's desktop tools; possible later provider |

## Update, 2026-12-26

- The AI always may look at small pictures of the footage and read what is said. The owner decided this: without it an AI edits blindly. The pairing page says so.
- Apps on the computer use the same link. "Desktop apps" is a provider whose request lasts until the user stops it on the phone, so copies, undo, background work and Stop are shared with the chat. The apps start `scene_bridge mcp`, which reads the address and secret of the running session from a private file.

## Update, 2026-12-26 (Auto Edit)

- The chat is called Auto Edit. Its settings choose the AI, model and effort. The bridge tells the phone what can be chosen; Claude Code cannot list its models, so its four names are fixed in `claude_provider.dart`.
- References (photos and videos) stay on the phone, in the chat's folder. The AI gets small pictures of them through the tool `view_reference`, like footage. So both AIs work the same way, and no file is copied to the Mac.
- The bridge lists the conversations it began in `sessions.json` and deletes only those: when the chat or project is deleted on the phone, or 30 days after the last use. Claude Code has no command for this, so its files are deleted by name; `test/live_check.dart` notices if a new version changes that.

## Consequences

The Mac must be awake and reachable. Desktop apps can connect as MCP clients, but no documented way was found for the phone chat to prompt them. Anthropic's credential rules need review before distributing the bridge to others.
