# Codebase Map

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

| Responsibility | File | Symbols |
|---|---|---|
| App entry | `lib/main.dart` | `main()`, `SingleSceneApp` |
| Colours and button shapes | `lib/theme.dart` | `sceneTheme()`, `SceneColors` |
| Icons (Phosphor, `assets/icons/`) | `lib/widgets/scene_icons.dart` | `SceneIcons` |
| Moving border while the AI works | `lib/widgets/working_border.dart` | `WorkingBorder`, `WorkingBadge` |
| Logo and launcher icons | `tool/brand/generate_test.dart`, `lib/widgets/wordmark.dart` | `Wordmark` |
| Editor layout, large picture | `lib/editor/editor_layout.dart` | `EditorLayout` |
| Project list and its tiles | `lib/projects/projects_page.dart`, `lib/projects/project_tile.dart` | `ProjectsPage`, `ProjectTile` |
| Pictures of the projects | `lib/data/covers.dart` | `Covers` |
| Settings and storage | `lib/settings/`, `lib/data/space.dart` | `SettingsPage`, `StoragePage`, `Space` |
| What is going on, also in the background | `lib/engine/work.dart`, `lib/editor/work_on.dart`, `lib/editor/editor_page.dart` | `Work`, `workOn()`, `_EditorPageState._leave()` |
| Messages at the top of the screen | `lib/widgets/notice.dart` | `showNotice()`, `NoticeKind`; `EditorController.report()`, `sayIn()` |
| Pasting adjustments | `packages/scene_core/lib/src/look_part.dart`, `packages/scene_core/lib/src/commands.dart`, `lib/editor/paste_look_sheet.dart` | `LookPart`, `clip_paste_look`, `EditorController.pasteLook()` |
| Picture cards for filters, LUTs, log, effects, transitions, text motions, fonts, blending and shapes | `lib/widgets/sample_card.dart`, `lib/widgets/person_picture.dart`, `lib/engine/samples.dart`, `tool/samples/generate_test.dart`, `assets/samples/` | `SampleCards`, `SampleCardView`, `Samples`, `Film`, `PersonPicture`, `fontCards()` |
| Sliders and the tabs of panels | `lib/widgets/setting_slider.dart`, `lib/widgets/panel_tabs.dart` | `SettingSlider`, `ResetSlider`, `packed()`, `PanelTabs` |
| Project files on disk | `lib/data/project_store.dart` | `ProjectStore` |
| Editor state, import, autosave | `lib/editor/editor_controller.dart` | `EditorController` |
| Editor screen | `lib/editor/editor_page.dart` | `EditorPage` |
| Timeline gestures and drawing | `lib/editor/timeline_view.dart` | `TimelineView` |
| Dragging clips between tracks, empty tracks | `lib/editor/timeline_view.dart`, `lib/editor/timeline_math.dart`, `packages/scene_core/lib/src/commands.dart` | `_Drag`, `_NewTrack`, `rowAt`, `clip_move`, `track_move` |
| Animatable properties, easing, transitions | `packages/scene_core/lib/src/animation.dart` | `ClipProp`, `Animated`, `Transition` |
| Match a clip to a photo | `lib/grading/style_match.dart`, `lib/editor/editor_controller.dart` | `matchStyle`, `GradeMath`, `StylePhoto`, `EditorController.matchPhoto` |
| What transitions do to the picture | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Transitions.kt` | `Transitions.at`, `Passing`, `Cut`, `SwingPass` |
| The same values in the engine | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Animated.kt` | `Animated` |
| Speed curves, reverse, freeze | `packages/scene_core/lib/src/retime.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Retime.kt`, `lib/editor/speed_sheet.dart` | `SpeedPoint`, `Clip.mediaAt`, `SceneClip.pictureTimeUs` |
| Waveforms | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Waveform.kt`, `lib/editor/waveform_painter.dart` | `Waveform`, `WaveformPainter` |
| Voice-over | `android/app/src/main/kotlin/app/singlescene/mobile/VoiceRecorder.kt`, `lib/editor/editor_controller.dart` | `VoiceRecorder`, `startVoice` |
| Markers | `packages/scene_core/lib/src/model.dart`, `lib/editor/marker_dialog.dart` | `Marker`, `Clip.shownMarkers`, `showMarkerDialog` |
| Grade of a clip | `packages/scene_core/lib/src/grade.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Grade.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `Grade`, `curveAt`, `gradeOf`, `gradeCalls` |
| Colour panel, wheels, curves, filters | `lib/grading/grade_panel.dart`, `lib/grading/color_wheel.dart`, `lib/grading/curve_editor.dart`, `lib/grading/looks.dart` | `GradePanel`, `Look` |
| Scopes | `lib/grading/scopes.dart` | `Scope`, `scopeImage` |
| Auto correction | `lib/grading/auto_grade.dart` | `autoGrade` |
| Text | `packages/scene_core/lib/src/text.dart`, `lib/editor/text_panel.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/TextPicture.kt` | `TextContent`, `TextPanel`, `TextLayout` |
| Subtitle files | `packages/scene_core/lib/src/subtitles.dart` | `parseSubtitles`, `writeSrt` |
| Masks, green screen | `packages/scene_core/lib/src/mask.dart`, `lib/editor/clip_panel.dart`, `lib/editor/mask_controls.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Mask.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `Mask`, `ChromaKey`, `PreviewTouch`, `setMask`, `setKey` |
| Selections (called areas in the code) | `packages/scene_core/lib/src/area.dart`, `lib/editor/area_panel.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Scene.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `Area`, `Clip.lookingLike`, `AreaPanel`, `EditorController.edited`, `SceneArea`, `AreaLook`, `paintArea` |
| Effects | `packages/scene_core/lib/src/animation.dart` (the `fx…` properties), `android/app/src/main/kotlin/app/singlescene/mobile/engine/Effects.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/EffectPass.kt` | `ClipProp`, `Effects`, `EffectPass` |
| Captions from speech | `android/app/src/main/kotlin/app/singlescene/mobile/SpeechToText.kt`, `packages/scene_core/lib/src/captions.dart`, `lib/editor/speech_sheet.dart` | `SpeechToText`, `captionsFromWords`, `SpeechSheet` |
| Clips without a file (text, colour layer) | `packages/scene_core/lib/src/model.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `builtInMedia`, `adjust` |
| `.cube` tables | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Lut.kt` | `Lut` |
| Touch on the preview, its outline | `lib/editor/preview_view.dart`, `lib/editor/placement.dart` | `PreviewView`, `Placement` |
| Clip settings, transitions | `lib/editor/clip_panel.dart`, `lib/editor/transition_sheet.dart` | `ClipPanel`, `TransitionSheet` |
| Beats | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Onsets.kt`, `lib/editor/beats.dart` | `Onsets`, `findBeats()`, `Clip.beats()` |
| Cut silences | `lib/editor/silence.dart`, `lib/editor/silence_sheet.dart` | `findSilences()`, `SilenceSheet`, command `clip_cut_out` |
| Decoding a whole sound file | `android/app/src/main/kotlin/app/singlescene/mobile/engine/SoundFile.kt` | `readSound()` |
| Mixing, ducking, limiter | `android/app/src/main/kotlin/app/singlescene/mobile/engine/AudioMixer.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Limiter.kt` | `AudioMixer`, `ClipSound`, `Limiter` |
| Keep pitch, change pitch | `android/app/src/main/kotlin/app/singlescene/mobile/engine/AudioMixer.kt` | `Stretcher` |
| Noise, echo, room, phone, robot | `android/app/src/main/kotlin/app/singlescene/mobile/engine/NoiseCleaner.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/VoiceEffects.kt` | `NoiseProfile`, `NoiseCleaner`, `VoiceEffects`; `ClipProp.snd…` |
| Loudness (LUFS) | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Loudness.kt` | `Loudness` |
| Sound effects library | `lib/editor/sounds_sheet.dart`, `tool/make_sounds.py`, `android/app/src/main/kotlin/app/singlescene/mobile/SoundPlayer.kt` | `SoundsSheet`, `SoundPlayer` |
| Sound from YouTube, by the computer | `lib/audio/youtube.dart`, `packages/scene_bridge/lib/src/youtube.dart` | `YouTube`, `YouTubeOnComputer` |
| Sound from YouTube | `lib/audio/audio_source.dart`, `lib/audio/find_sound_page.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/YouTubeAudio.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/YouTubeChannel.kt` | `AudioSourceProvider`, `YouTubeOnPhone`, `FindSoundPage`, `PartSheet`, `YouTubeAudio` |
| Videos from YouTube, sizes, filters | `lib/audio/search_filter.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/Joiner.kt` | `SearchFilter`, `VideoQuality`, `join()` |
| Photos from the web | `lib/photos/web_photos.dart`, `lib/photos/find_photo_page.dart`, `lib/editor/editor_controller.dart` | `WebPhotos`, `PhotoSearch`, `FindPhotoPage`, `PhotoPage`, `EditorController.addFoundPhoto()` |
| Trying a sound or video with the timeline | `lib/audio/review_page.dart`, `lib/audio/try_out.dart`, `lib/editor/editor_controller.dart` | `ReviewPage`, `TryOut`, `EditorController.tryOut()` |
| Earlier exports, and playing them | `lib/data/exports.dart`, `lib/editor/export_strip.dart`, `lib/editor/film_player.dart` | `Exports`, `PastExport`, `ExportStrip`, `FilmPlayer` |
| Media pool | `lib/editor/media_pool.dart`, `lib/editor/media_pool_page.dart`, `packages/scene_core/lib/src/editor.dart`, `lib/data/project_store.dart` | `poolOf()`, `MediaPoolPage`, `Editor.addMedia()`, `ProjectStore.deleteRemoved()` |
| Playlists of sounds | `lib/audio/playlists.dart`, `lib/audio/playlist_pages.dart`, `lib/data/project_store.dart` | `Playlists`, `KeepButton`, `ProjectStore.playlists`; AI tools `list_playlists`, `save_to_playlist` |
| Volume as a line with nodes | `lib/editor/volume_graph.dart` | `VolumeGraph` |
| Any colour, saved text styles | `lib/widgets/colour_row.dart`, `lib/editor/text_styles.dart`, `lib/settings/text_styles_page.dart` | `ColourRow`, `SavedTextStyle` |
| The app's other tools for the AI (photos, sound, captions, colour, styles, export) | `lib/ai/app_tools.dart`, `lib/editor/shared_edits.dart`, `packages/scene_core/lib/src/tools.dart` | `_AppTools`, `measured()`, `captionCalls()`, `lookCalls()`, `fitCalls()` |
| YouTube for the AI | `packages/scene_core/lib/src/tools.dart`, `lib/ai/ai_session.dart` | `ToolHost.searchYouTube`, `ToolHost.addFromYouTube` |
| Drawings, shapes, stickers | `packages/scene_core/lib/src/drawing.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/DrawingPicture.kt`, `lib/editor/draw_panel.dart`, `lib/editor/sticker_grid.dart` | `Stroke`, `Drawing`, `DrawingPicture`, commands `drawing_add`, `drawing_set` |
| Pictures drawn by Android (text, drawings) | `android/app/src/main/kotlin/app/singlescene/mobile/engine/CanvasPicture.kt` | `CanvasPicture` |
| Own fonts | `android/app/src/main/kotlin/app/singlescene/mobile/engine/TextPicture.kt`, `lib/editor/editor_controller.dart` | `TextLayout.fontOf()`, `importFont()`, command `font_add` |
| Snapping, trim limits, drop position | `lib/editor/timeline_math.dart` | `snapTo()`, `trimLimits()`, `dropIndex()` |
| Shape and frame rate | `lib/editor/format_sheet.dart` | `FormatSheet` |
| Export screen, several timelines at once | `lib/editor/export_sheet.dart` | `ExportSheet` |
| Finding and ordering tools | `lib/editor/tool_search.dart` | `ToolSearch`, `arranged` |
| Grading only some colours | `packages/scene_core/lib/src/grade.dart`, `lib/grading/grade_panel.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `ColorRange`, `pickRange`, shader `ranged` |
| Nested timelines | `packages/scene_core/lib/src/model.dart`, `lib/engine/media_engine.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/NestedTimeline.kt` | `Timeline.asMedia`, `sceneOf`, `NestedPicture`, `NestedSound` |
| Cutting people out ("Cut out") | `android/app/src/main/kotlin/app/singlescene/mobile/engine/PersonFinder.kt`, `tool/person_model/README.md` | `PersonFinder`, `PersonMask`, shader `person` |
| Dart side of the engine | `lib/engine/media_engine.dart` | `MediaEngine`, `sceneOf()` |
| Kotlin side of the channel, gallery | `android/app/src/main/kotlin/app/singlescene/mobile/EngineChannel.kt` | `EngineChannel` |
| Android entry | `android/app/src/main/kotlin/app/singlescene/mobile/MainActivity.kt` | `MainActivity` |
| Flutter engine kept outside the screen | `android/app/src/main/kotlin/app/singlescene/mobile/AppEngine.kt` | `AppEngine` |
| AI apps on the computer (MCP) | `packages/scene_bridge/lib/src/desktop.dart`, `packages/scene_bridge/bin/scene_bridge.dart` | `DesktopProvider`, `serveDesktopApp()` |
| What every AI is told | `packages/scene_bridge/lib/src/instructions.dart` | `aiInstructions` |
| Sound effects placed by the AI | `packages/scene_core/lib/src/tools.dart`, `lib/editor/editor_controller.dart` | `ToolHost.effectToAdd()`, `placeEffect()` |
| What the AI sees and hears | `packages/scene_core/lib/src/tools.dart`, `lib/ai/ai_session.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Stills.kt` | `ToolHost.sheetToView()`, `contactSheetOf()`, `stillsOf()` |
| Smooth slow motion | `android/app/src/main/kotlin/app/singlescene/mobile/engine/SmoothMotion.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/SceneRenderer.kt` | `SmoothMotion`, `Clip.smooth` |
| Preview proxies | `lib/editor/proxies.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/Proxy.kt` | `Proxies`, `showsProxy()`, `Proxy.make()` |
| Backup and restore | `lib/data/backup.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/Backup.kt`, `lib/projects/back_up.dart` | `BackupStore`, `Backup` |
| Bundled fonts | `packages/scene_core/lib/src/fonts.dart`, `lib/editor/font_sheet.dart`, `assets/fonts/LICENSE.txt` | `FontSheet` |
| Claude with an API key | `lib/ai/claude_api.dart`, `lib/ai/api_key_page.dart` | `ClaudeApi`, `ApiKeyPage` |
| Keeping the key | `lib/ai/secrets.dart`, `android/app/src/main/kotlin/app/singlescene/mobile/SecretChannel.kt` | `Secrets` |
| AI requests, pairing, copies | `lib/ai/ai_session.dart` | `AiSession` |
| Auto Edit screen, history | `lib/ai/auto_edit_page.dart`, `lib/ai/chat.dart` | `AutoEditPage`, `ChatStore` |
| Going on with another AI | `lib/ai/ai_session.dart`, `lib/ai/chat.dart` | `AiSession._ask()`, `AiMemory` |
| Files in a chat | `lib/ai/attachment.dart`, `lib/ai/ai_session.dart`, `lib/editor/editor_controller.dart` | `Attachment`, `_openAttachment()`, `useAttachment()` |
| Reading PDF and office files | `android/app/src/main/kotlin/app/singlescene/mobile/engine/PdfPages.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/DocumentText.kt` | `PdfPages`, `DocumentText` |
| Picking files | `android/app/src/main/kotlin/app/singlescene/mobile/MainActivity.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/PickedFiles.kt` | `pickFiles()`, `PickedFiles` |
| Ready-made instructions | `lib/ai/edit_instructions.dart`, `lib/ai/instructions_sheet.dart` | `editInstructions`, `InstructionsSheet` |
| Choosing computer, AI, model, effort | `lib/ai/ai_settings_page.dart`, `packages/scene_bridge/lib/src/ai_tool.dart` | `AiSettingsPage`, `AiTool`, `AiModel` |
| Deleting old AI conversations on the Mac | `packages/scene_bridge/lib/src/sessions.dart`, `packages/scene_bridge/lib/src/bridge.dart` | `Sessions`, `sessionLife`, `AgentProvider.forget()`, `tidy()` |
| App kept alive for the AI | `android/app/src/main/kotlin/app/singlescene/mobile/AiService.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/BackgroundChannel.kt` | `AiService`, `BackgroundChannel` |
| Export in the background | `android/app/src/main/kotlin/app/singlescene/mobile/ExportService.kt` | `ExportService` |
| Android permissions and services | `android/app/src/main/AndroidManifest.xml` | |
| Time and frame rates | `packages/scene_core/lib/src/time.dart` | `ticksPerSecond`, `FrameRate` |
| Project model and rules | `packages/scene_core/lib/src/model.dart` | `Project.validate()`, `Timeline`, `Track`, `Clip` |
| All project changes | `packages/scene_core/lib/src/commands.dart` | `commandSpecs`, `runCommand()` |
| Undo, revisions, retries | `packages/scene_core/lib/src/editor.dart` | `Editor.apply()` |
| AI tool list and execution | `packages/scene_core/lib/src/tools.dart` | `ToolHost` |
| Mac bridge entry | `packages/scene_bridge/bin/scene_bridge.dart` | `main()` |
| Mac app: window, menu bar | `desktop/Sources/Desktop/DesktopApp.swift`, `desktop/Sources/Desktop/MainView.swift`, `desktop/Sources/Desktop/MenuView.swift` | `DesktopApp`, `MainView`, `MenuView` |
| Mac app: running the bridge, reading its reports | `desktop/Sources/Desktop/BridgeRunner.swift`, `desktop/Sources/Desktop/Status.swift` | `BridgeRunner`, `Report` |
| What the Mac app shows of the past | `packages/scene_bridge/lib/src/activity.dart` | `Activity`, `Bridge.status()` |
| Phones, requests, pairing | `packages/scene_bridge/lib/src/bridge.dart` | `Bridge` |
| Turns, reconnects | `packages/scene_bridge/lib/src/phone_link.dart` | `_PhoneLink` |
| Phone connection | `packages/scene_bridge/lib/src/phone_client.dart` | `PhoneClient`, `Pairing` |
| MCP server | `packages/scene_bridge/lib/src/mcp_server.dart` | `McpServer` |
| AI tools | `packages/scene_bridge/lib/src/claude_provider.dart`, `packages/scene_bridge/lib/src/agy_provider.dart` | `ClaudeProvider`, `AgyProvider` |
| Video decoding and colour conversion | `android/app/src/main/kotlin/app/singlescene/mobile/engine/VideoReader.kt` | `VideoReader` |
| HDR and camera log to the frame's colours | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Footage.kt`, `packages/scene_core/lib/src/grade.dart` | `Footage`, `FootageConverter`, `CameraLog` |
| Decoded frames kept on the GPU | `android/app/src/main/kotlin/app/singlescene/mobile/engine/VideoCopy.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/HdrLabel.kt` | `VideoCopy`, `HdrLabel` |
| Exact copy of an unchanged clip | `android/app/src/main/kotlin/app/singlescene/mobile/engine/OriginalCopy.kt`, `lib/engine/media_engine.dart` | `OriginalCopy`, `untouchedPart()` |
| Warnings before an export loses quality | `lib/engine/media_engine.dart` | `exportLosses()` |
| Drawing layers | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Compositor.kt` | `Compositor`, `LayerLook` |
| Encoding | `android/app/src/main/kotlin/app/singlescene/mobile/engine/MediaWriter.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/EncoderDelay.kt` | `MediaWriter`, `EncoderDelay` |
| Which encoder, format and quality | `android/app/src/main/kotlin/app/singlescene/mobile/engine/EncoderChoice.kt` | `EncoderChoice` |
| Scene passed from Dart | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Scene.kt` | `Scene`, `SceneClip` |
| Rendering a moment | `android/app/src/main/kotlin/app/singlescene/mobile/engine/SceneRenderer.kt` | `SceneRenderer` |
| Live preview | `android/app/src/main/kotlin/app/singlescene/mobile/engine/PreviewPlayer.kt` | `PreviewPlayer` |
| Sound | `android/app/src/main/kotlin/app/singlescene/mobile/engine/AudioMixer.kt` | `AudioMixer` |
| Export | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Exporter.kt` | `Exporter` |
| Models on the graphics chip | `android/app/src/main/kotlin/app/singlescene/mobile/engine/GpuModel.kt` | `GpuModel` |
| Selecting and following an object | `android/app/src/main/kotlin/app/singlescene/mobile/engine/ObjectFinder.kt`, `lib/editor/object_picker.dart` | `ObjectFinder`, `ObjectPicker` |
| Depth, and files of what was found | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Finding.kt` | `DepthFinder`, `FindingReader` |
| Blur by depth | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Lens.kt`, `lib/editor/depth_tools.dart` | `Lens`, `DepthTools` |
| Improved copies of footage | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Remake.kt`, `lib/editor/improver.dart` | `Remake`, `Change`, `improve` |
| Removing objects | `android/app/src/main/kotlin/app/singlescene/mobile/engine/ObjectEraser.kt` | `ObjectEraser` |
| Movement between two pictures | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Movement.kt` | `Grey.findIn`, `Grey.vote` |
| Path of the camera, stabilising, where things are | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Camera.kt` | `CameraFinder`, `CameraPath`, `Steadier`, `Places` |
| Attaching, keeping in the middle, hiding | `lib/editor/follow.dart`, `lib/editor/follow_panels.dart` | `Follower`, `SteadyPanel`, `FollowPanel`, `hideObject()` |
| Less noise, enlarging | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Improve.kt` | `NoiseEraser`, `TiledModel` |
| Brightening, haze, best slow motion | `android/app/src/main/kotlin/app/singlescene/mobile/engine/Light.kt` | `Brightener`, `HazeRemover`, `InBetween` |
| Fine cut out, hair, skin and clothes | `android/app/src/main/kotlin/app/singlescene/mobile/engine/People.kt`, `lib/editor/object_picker.dart` | `EdgeFinder`, `BodyFinder` |
| Clean speech, splitting sounds | `android/app/src/main/kotlin/app/singlescene/mobile/engine/SoundModels.kt`, `android/app/src/main/kotlin/app/singlescene/mobile/engine/SoundWriter.kt` | `SpeechCleaner`, `SoundSplitter`, `NewSound` |
| AI tools panel, and why one cannot be used | `lib/editor/ai_tools.dart` | `AiPanel`, `AiTool.problem()` |
| Media and Layers panels | `lib/editor/media_panel.dart`, `lib/editor/layer_panel.dart` | `MediaPanel`, `mediaWays`, `LayerPanel` |
| Downloading models | `lib/smart/smart_models.dart` | `SmartModels` |
| Media facts | `android/app/src/main/kotlin/app/singlescene/mobile/engine/MediaProbe.kt` | `probeMedia()` |
| Dependencies | `pubspec.yaml` | |
| Lint rules | `analysis_options.yaml` | |

## Coverage & confidence

All rows were read on 2026-12-25. Host projects other than Android were not mapped.
