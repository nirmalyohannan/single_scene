# ADR 0009: Run Claude on the phone with the user's own key

> **Last reviewed:** 2026-12-27 · **Baseline commit:** `dd7a6ee` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-27
- **Adds to:** [ADR 0003](0003-run-ai-through-a-mac-bridge.md), which stays

## Context

Auto Edit needed the Mac to be awake and reachable. The owner asked for a way to use an API key instead, without a server of ours.

## Decision

`ClaudeApi` in `lib/ai/claude_api.dart` holds the conversation with Anthropic's Messages API directly from the phone and runs the same tools as the bridge. It gives the same events as `PhoneClient`, so `AiSession`, chats, copies and undo do not differ.

- There is no Dart library from Anthropic, so it speaks HTTP itself.
- The key is checked with the free list of models, then encrypted with a key in the Android Keystore (`SecretChannel.kt`). It is never logged and is not in backups.
- Conversations are files to which lines are only added, because Claude's thinking counts only in the unchanged conversation. They are deleted with the chat, with the key, or after 30 days without use.
- If the service rejects an old conversation, or it is long, the next request starts a new one with an account of the chat.
- Claude's own fallback to another model after a refusal is on where the model has it.
- The usual model is Opus 5.6 with medium effort. The key is used only if it is chosen, or if no computer is paired, because it costs money.

## Alternatives

- Anthropic's hosted agents: they keep the session on their side and add a price for its time; the tools must run on the phone anyway.
- A library from others for Dart: one more party that sees the key.

## Consequences

- Works on any network. Pictures and words go from the phone to Anthropic without the Mac.
- Prices and model names for the shown cost are in the code and can get old. Unknown models show no cost.
- Another service, such as Gemini, needs a class like `ClaudeApi` with the same events.
