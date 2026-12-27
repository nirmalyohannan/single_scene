# ADR 0010: Download larger models when they are needed, and run them on the graphics chip

> **Last reviewed:** 2026-12-27 · **Baseline commit:** `5f57332` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-27

## Context

The owner asked for tools such as selecting any object and a background blur by depth, only on phones that can run them, and not only on MediaTek chips. The models have 4 to 62 MB each. Models made for one chip's neural unit are faster, but every chip needs its own.

## Decision

- LiteRT 2.5 runs the models on the graphics chip (`Accelerator.GPU`), without falling back to the processor. The same files work with every maker's chip.
- A phone counts as able if it has about 8 GB of memory and the graphics chip runs the bundled person model rightly and in less than 40 ms. A driver that crashes counts as unable, also after a restart. Elsewhere the tools are grey and say why when tapped (changed by the owner on 2026-12-27; before, they were hidden).
- Each model is downloaded from Hugging Face when the user first needs it, after a question that names the size and the place. The address names one exact version, and the file is checked with SHA-256. Without a server of our own, this is the only place to get them.
- Removing objects, less noise and enlarging write a new file at the best quality, which replaces the footage in the clip. The original stays in the project, and undo brings it back. They are too slow for playing.
- Where a quick way without a download exists (cutting out people, slow motion, clean speech), both are offered with what speaks for each.
- RIFE is the exception to the graphics chip: it runs on the processor, and the downloaded file is changed (`tool/smart_models/README.md`).
- What a model finds is kept in a file of the project (a "finding"), so the preview and the export show the same, and playing needs no model.

## Consequences

- Each such tool encodes the footage once more, and the files need room.
- Hugging Face sees the phone's internet address during a download, and nothing else. Footage never leaves the phone.
- If a file is removed there, new phones cannot get that tool until the address is changed. Phones that have it keep it.
- Preparing a model takes up to 4 s the first time, then about half a second.
- Only the Find X9 (MediaTek) was tested. Snapdragon phones should work, but this is not proven.
- MediaPipe's own library is still not used; see `tool/smart_models/README.md`.
