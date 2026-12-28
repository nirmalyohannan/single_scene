# ADR 0011: Hold a shaky camera still while drawing, and turn following into keyframes

> **Last reviewed:** 2026-12-28 · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-28

## Context

The owner asked for stabilising and for things that follow objects, the scene or a face. Quality must not be lost, and everything must work without a server.

## Decision

- The movement of the camera is found once, from the pictures alone, and kept as a finding (kind `camera`): for each frame a shift, a turn and a size, the number of its scene, and how much the picture leans during fast turns. It needs no model, so it works on every phone.
- Stabilising writes no new file. The renderer moves each picture in the vertex shader and enlarges it by one amount for the whole finding, so that no edge shows and the parts of a split clip match. The same shader corrects the lean, with a sharper way of reading between pixels.
- What was found before (objects, depth, people) stays in place, because it is read at the same moved place. Shapes that a person drew stay where they are on the screen.
- Following ends in ordinary keyframes, with as few as the movement needs. So they can be changed by hand, and playing needs nothing new.
- While someone taps an object, the picture is shown as filmed, because the tap has to fit the file.

## Consequences

- Changing the stabilising after something follows an object moves the picture but not the keyframes: attach it again.
- The path only knows shifts, turns and sizes. A camera that walks past near things cannot be held completely still, and "Tripod" goes along gently where it would cut off more than a third.
- The lean is one value for the whole clip and assumes that the camera reads its lines evenly.
