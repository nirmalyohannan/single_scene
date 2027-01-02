# Media pool: plan

> Asked for by the owner on 2027-01-02. Built on the same day.

A full-screen page with every media file of the project. It answers "what is in here, where is it used, and how large is it?", and adds a file again without the phone's gallery.

## What is there already

- Files are copied into the project once and listed in `Project.media`, which all its timelines share. Using one again is only a `clip_add` with its id: no copying, no extra storage.
- `media_remove` takes an unused item out of the project, with undo. Its file stays on the phone.
- The project does not store the file size, frame rate, codec or import date.

## The page

Media → **Media pool**, next to Gallery.

1. **Summary:** number of files, their size together, and how many are unused and what they take.
2. **Filters:** All, Videos, Photos, Sounds, Unused. Search by name. Sort by newest, name, size or most used.
3. **Grid** of thumbnails (sounds show their waveform): name, length, and "Used 3×" or "Unused". A file that is missing on the phone is marked.
4. **Tap** opens the details, with a player for videos and sounds:
   - size in pixels, frame rate, codec, HDR or log, sound, file size, date added
   - where it is used: each timeline with its number of clips; a tap goes to the first one
   - source and credit, for files from YouTube or the web
5. **Add to timeline:** from the details, or by holding to select several. Videos and photos go to the end of the main track or on top at the playhead; sounds go to the playhead. One undo takes it back.
6. **Remove** unused files, one or all, after a question that names the size.

## Decisions

The owner decided: the pool belongs to one project, and a file that is taken off a timeline, or anything else, stays in it. So undo never takes an imported file out either, and the AI cannot remove files. Only the user does, by hand, in the pool.

| Question | Answer |
|---|---|
| Does removing free the storage at once? | No: undo may still need the file. It is deleted when the project is next opened and neither the project nor its undo steps use it. |
| Files of other projects too? | No. |
| Do copies made by smart tools (cleaned, enlarged) show? | Yes. Their names say what was done; there is no other mark. |

## Steps

1. **Pool and adding again:** page, grid, filters, search, usage counts, adding one or several. This is the part that saves trips to the gallery.
2. **Details:** facts from the file (the engine's `probe` must also report frame rate and codec), where it is used, player.
3. **Cleaning up:** unused files, removing, deleting files that nothing needs. Tested most carefully, since it deletes: a file is kept if any timeline, undo step or finding names it.

The AI sees the files through `get_project` and can add from them.
