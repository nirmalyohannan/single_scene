import 'package:flutter/widgets.dart';

/// The app's icons: Phosphor Icons 2, whose lines have round ends. The licence
/// is in assets/icons. The build keeps only the ones named here.
abstract final class SceneIcons {
  static const _lines = 'PhosphorBold';
  static const _filled = 'PhosphorFill';

  /// plus
  static const add = IconData(0xe3d4, fontFamily: _lines);

  /// sliders-horizontal
  static const adjust = IconData(0xe434, fontFamily: _lines);

  /// circle-half
  static const adjustmentLayer = IconData(0xe18c, fontFamily: _lines);

  /// sparkle
  static const ai = IconData(0xe6a2, fontFamily: _filled);

  /// text-align-center
  static const alignCenter = IconData(0xe480, fontFamily: _lines);

  /// text-align-left
  static const alignLeft = IconData(0xe484, fontFamily: _lines);

  /// text-align-right
  static const alignRight = IconData(0xe486, fontFamily: _lines);

  /// checks
  static const applyToAll = IconData(0xe53a, fontFamily: _lines);

  /// magic-wand
  static const auto = IconData(0xe6b6, fontFamily: _lines);

  /// paperclip
  static const attach = IconData(0xe39a, fontFamily: _lines);

  /// arrow-left
  static const back = IconData(0xe058, fontFamily: _lines);

  /// battery-warning
  static const battery = IconData(0xe0c8, fontFamily: _lines);

  /// waveform
  static const beats = IconData(0xe802, fontFamily: _lines);

  /// camera
  static const camera = IconData(0xe10e, fontFamily: _lines);

  /// target
  static const changedDot = IconData(0xe47c, fontFamily: _lines);

  /// check
  static const check = IconData(0xe182, fontFamily: _lines);

  /// check-circle
  static const checkCircle = IconData(0xe184, fontFamily: _filled);

  /// radio-button
  static const chosenDot = IconData(0xeb08, fontFamily: _filled);

  /// waveform-slash
  static const clearBeats = IconData(0xe800, fontFamily: _lines);

  /// x
  static const close = IconData(0xe4f6, fontFamily: _lines);

  /// palette
  static const colour = IconData(0xe6c8, fontFamily: _lines);

  /// desktop
  static const computer = IconData(0xe560, fontFamily: _lines);

  /// copy
  static const copy = IconData(0xe1ca, fontFamily: _lines);

  /// chart-line
  static const curve = IconData(0xe154, fontFamily: _lines);

  /// trash
  static const delete = IconData(0xe4a6, fontFamily: _lines);

  /// circle
  static const dot = IconData(0xe18a, fontFamily: _filled);

  /// circle, empty
  static const ring = IconData(0xe18a, fontFamily: _lines);

  /// caret-down
  static const down = IconData(0xe136, fontFamily: _lines);

  /// dots-six
  static const drag = IconData(0xe794, fontFamily: _lines);

  /// paint-brush
  static const draw = IconData(0xe6f0, fontFamily: _lines);

  /// copy-simple
  static const duplicate = IconData(0xe1cc, fontFamily: _lines);

  /// pencil-simple
  static const edit = IconData(0xe3b4, fontFamily: _lines);

  /// text-aa
  static const editText = IconData(0xe6ee, fontFamily: _lines);

  /// backspace
  static const eraseLast = IconData(0xe0ae, fontFamily: _lines);

  /// file-text
  static const file = IconData(0xe23a, fontFamily: _lines);

  /// folder-open
  static const files = IconData(0xe256, fontFamily: _lines);

  /// snowflake
  static const freeze = IconData(0xe5aa, fontFamily: _lines);

  /// images
  static const gallery = IconData(0xe836, fontFamily: _lines);

  /// intersect-three
  static const filters = IconData(0xecc4, fontFamily: _lines);

  /// cube
  static const lut = IconData(0xe1da, fontFamily: _lines);

  /// film-strip
  static const log = IconData(0xe792, fontFamily: _lines);

  /// drop
  static const tint = IconData(0xe210, fontFamily: _lines);

  /// rainbow
  static const hues = IconData(0xe598, fontFamily: _lines);

  /// circles-three
  static const wheels = IconData(0xe192, fontFamily: _lines);

  /// eyedropper
  static const pickColour = IconData(0xe568, fontFamily: _lines);

  /// frame-corners
  static const picture = IconData(0xe626, fontFamily: _lines);

  /// speaker-high
  static const sound = IconData(0xe44a, fontFamily: _lines);

  /// perspective
  static const perspective = IconData(0xebe6, fontFamily: _lines);

  /// crop
  static const crop = IconData(0xe1d4, fontFamily: _lines);

  /// shooting-star
  static const effects = IconData(0xecfa, fontFamily: _lines);

  /// selection-background
  static const greenScreen = IconData(0xeaf8, fontFamily: _lines);

  static const warning = IconData(0xe4e0, fontFamily: _filled);
  static const error = IconData(0xe4e2, fontFamily: _filled);
  static const viewGrid = IconData(0xe464, fontFamily: _lines);
  static const viewList = IconData(0xe2f0, fontFamily: _lines);
  static const viewLarge = IconData(0xe45e, fontFamily: _lines);

  /// ear
  static const hearing = IconData(0xe70c, fontFamily: _lines);

  /// eye-slash
  static const hidden = IconData(0xe224, fontFamily: _lines);

  /// clock-counter-clockwise
  static const history = IconData(0xe1a0, fontFamily: _lines);

  /// globe
  static const internet = IconData(0xe288, fontFamily: _lines);

  /// eye
  static const show = IconData(0xe220, fontFamily: _lines);

  /// info
  static const info = IconData(0xe2ce, fontFamily: _lines);

  /// list-bullets
  static const instructions = IconData(0xe2f2, fontFamily: _lines);

  /// diamond
  static const keyframe = IconData(0xe1ec, fontFamily: _filled);

  /// diamond
  static const keyframeAdd = IconData(0xe1ec, fontFamily: _lines);

  /// link-simple
  static const link = IconData(0xe2e6, fontFamily: _lines);

  /// vibrate
  static const steady = IconData(0xe4d8, fontFamily: _lines);

  /// crosshair
  static const middle = IconData(0xe1d6, fontFamily: _lines);

  /// detective
  static const hideObject = IconData(0xe83e, fontFamily: _lines);

  /// lock-simple
  static const lock = IconData(0xe308, fontFamily: _lines);

  /// bookmark-simple
  static const marker = IconData(0xe0ea, fontFamily: _filled);

  /// bookmark-simple
  static const markerAdd = IconData(0xe0ea, fontFamily: _lines);

  /// key
  static const key = IconData(0xe2d6, fontFamily: _lines);

  /// drop-half
  static const noise = IconData(0xe566, fontFamily: _lines);

  /// sun
  static const brighten = IconData(0xe472, fontFamily: _lines);

  /// cloud-fog
  static const haze = IconData(0xe53c, fontFamily: _lines);

  /// timer
  static const slow = IconData(0xe492, fontFamily: _lines);

  /// user-sound
  static const voice = IconData(0xeca8, fontFamily: _lines);

  /// arrows-split
  static const splitSound = IconData(0xed3c, fontFamily: _lines);

  /// arrows-down-up
  static const sort = IconData(0xe098, fontFamily: _lines);

  /// folders
  static const pool = IconData(0xe260, fontFamily: _lines);

  /// stack-simple
  static const layers = IconData(0xe468, fontFamily: _lines);

  /// lasso
  static const mask = IconData(0xedc6, fontFamily: _lines);

  /// image
  static const media = IconData(0xe2ca, fontFamily: _lines);

  /// microphone
  static const microphone = IconData(0xe326, fontFamily: _lines);

  /// caret-right
  static const moreInside = IconData(0xe13a, fontFamily: _lines);

  /// dots-three-vertical
  static const more = IconData(0xe208, fontFamily: _lines);

  /// film-slate
  static const movie = IconData(0xe8c2, fontFamily: _lines);

  /// music-note
  static const music = IconData(0xe33c, fontFamily: _lines);

  /// speaker-slash
  static const mute = IconData(0xe45a, fontFamily: _lines);

  /// microphone-slash
  static const muteOriginal = IconData(0xe328, fontFamily: _lines);

  /// tree-structure
  static const nested = IconData(0xe67c, fontFamily: _lines);

  /// note-pencil
  static const newChat = IconData(0xe34c, fontFamily: _lines);

  /// cloud-slash
  static const notConnected = IconData(0xe1b6, fontFamily: _lines);

  /// arrow-square-out
  static const open = IconData(0xe5de, fontFamily: _lines);

  /// stack
  static const overlay = IconData(0xe466, fontFamily: _lines);

  /// clipboard-text
  static const paste = IconData(0xe198, fontFamily: _lines);

  /// pause
  static const pause = IconData(0xe39e, fontFamily: _filled);

  /// user-focus
  static const people = IconData(0xe6fc, fontFamily: _lines);

  /// play
  static const play = IconData(0xe3d0, fontFamily: _filled);

  /// play-circle
  static const playCircle = IconData(0xe3d2, fontFamily: _lines);

  /// arrow-u-up-right
  static const redo = IconData(0xe08c, fontFamily: _lines);

  /// arrow-counter-clockwise
  static const reset = IconData(0xe038, fontFamily: _lines);

  /// floppy-disk
  static const save = IconData(0xe248, fontFamily: _lines);

  /// chart-bar
  static const scopes = IconData(0xe150, fontFamily: _lines);

  /// magnifying-glass
  static const search = IconData(0xe30c, fontFamily: _lines);

  /// download-simple
  static const download = IconData(0xe20c, fontFamily: _lines);

  /// aperture
  static const focus = IconData(0xe00a, fontFamily: _lines);

  /// hand-tap
  static const touch = IconData(0xec90, fontFamily: _lines);

  /// arrows-out
  static const enlarge = IconData(0xe0a2, fontFamily: _lines);

  /// eraser
  static const erase = IconData(0xe21e, fontFamily: _lines);

  /// selection
  static const selection = IconData(0xe69a, fontFamily: _lines);

  /// list-checks
  static const select = IconData(0xeadc, fontFamily: _lines);

  /// arrow-up
  static const send = IconData(0xe08e, fontFamily: _lines);

  /// gear-six
  static const settings = IconData(0xe272, fontFamily: _lines);

  /// share-network
  static const share = IconData(0xe408, fontFamily: _lines);

  /// magnet-straight
  static const snap = IconData(0xe682, fontFamily: _lines);

  /// music-notes
  static const sounds = IconData(0xe340, fontFamily: _lines);

  /// gauge
  static const speed = IconData(0xe628, fontFamily: _lines);

  /// scissors
  static const split = IconData(0xeae0, fontFamily: _lines);

  /// smiley
  static const stickers = IconData(0xe436, fontFamily: _lines);

  /// stop
  static const stop = IconData(0xe46c, fontFamily: _filled);

  /// stop-circle
  static const stopRecording = IconData(0xe46e, fontFamily: _filled);

  /// text-t
  static const text = IconData(0xe48a, fontFamily: _lines);

  /// selection-background
  static const shadow = IconData(0xeaf8, fontFamily: _lines);

  /// line-segments
  static const volumeLine = IconData(0xe6d4, fontFamily: _lines);

  /// play-circle
  static const motion = IconData(0xe3d2, fontFamily: _lines);

  /// bookmark-simple
  static const savedStyles = IconData(0xe0ea, fontFamily: _lines);

  /// check
  static const done = IconData(0xe182, fontFamily: _lines);

  /// rows
  static const timeline = IconData(0xe5a2, fontFamily: _lines);

  /// stack-plus
  static const timelineAdd = IconData(0xedf6, fontFamily: _lines);

  /// square-split-horizontal
  static const transition = IconData(0xe870, fontFamily: _lines);

  /// arrow-u-up-left
  static const undo = IconData(0xe08a, fontFamily: _lines);

  /// link-break
  static const unlink = IconData(0xe2e4, fontFamily: _lines);

  /// caret-up
  static const up = IconData(0xe13c, fontFamily: _lines);

  /// video-camera
  static const video = IconData(0xe4da, fontFamily: _lines);

  /// playlist
  static const playlist = IconData(0xe6aa, fontFamily: _lines);

  /// bookmark-simple
  static const keep = IconData(0xe0ea, fontFamily: _lines);
  static const kept = IconData(0xe0ea, fontFamily: _filled);

  /// headphones
  static const youtubeSound = IconData(0xe2a6, fontFamily: _lines);

  /// link-simple
  static const linked = IconData(0xe2e6, fontFamily: _lines);

  /// link-simple-break
  static const unlinked = IconData(0xe2e8, fontFamily: _lines);

  /// repeat
  static const again = IconData(0xe3f6, fontFamily: _lines);

  /// skip-back
  static const toStart = IconData(0xe5a4, fontFamily: _lines);

  /// map-pin-line
  static const startHere = IconData(0xe318, fontFamily: _lines);

  /// youtube-logo
  static const youtube = IconData(0xe4fc, fontFamily: _lines);
}
