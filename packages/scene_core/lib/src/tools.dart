import 'animation.dart';
import 'commands.dart';
import 'editor.dart';
import 'model.dart';
import 'time.dart';

/// The tools an AI can use on an open project.
class ToolHost {
  ToolHost(this.editor, {this.readOnlyTimelines = const {}});

  final Editor editor;

  /// Timelines whose changes are refused. They can still be copied from.
  final Set<String> readOnlyTimelines;

  /// Adding files needs access to the phone's storage, so only the app does it.
  static const _appOnly = {
    'media_add',
    'media_remove', // Files stay until the user removes them.
    'lut_add',
    'font_add',
    'media_set_beats',
    'finding_add',
    'clip_use_media',
    'clip_split_audio',
  };

  static final List<Map<String, Object?>> tools = [
    _tool(
      'get_project',
      'Read the media pool, timelines, tracks and clips. Positions are in '
          'frames of each timeline. Clip properties not listed have their '
          'normal value. Call this before editing.',
      {},
    ),
    for (final spec in commandSpecs.values)
      if (!_appOnly.contains(spec.name))
        {
          'name': spec.name,
          'description': spec.description,
          'inputSchema': spec.jsonSchema,
        },
    _tool(
      'edit_batch',
      'Run several edit commands together. If one fails, none are applied.',
      {
        'commands': {
          'type': 'array',
          'minItems': 1,
          'items': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'name': {'type': 'string', 'description': 'Edit tool name'},
              'args': {'type': 'object', 'description': 'Its arguments'},
            },
            'required': ['name', 'args'],
          },
        },
        'expectedRevision': {
          'type': 'integer',
          'description': 'Fail if the project changed since this revision',
        },
      },
      required: ['commands'],
    ),
    _tool(
      contactSheet,
      'See a whole video at a glance: one picture with many small frames in '
      'rows, each with its time in seconds (and frame, for a timeline). '
      'Give mediaId for original footage before it is edited, or '
      'timelineId for the edited result. Look closer by giving a shorter '
      'part. Start here to learn what the footage shows.',
      {
        ..._source,
        'fromSeconds': {'type': 'number', 'minimum': 0},
        'toSeconds': {'type': 'number', 'description': 'Default: the end'},
        'count': {
          'type': 'integer',
          'minimum': 1,
          'maximum': maxSheet,
          'description': 'How many frames. Default 16',
        },
      },
    ),
    _tool(
      viewFrames,
      'Look closely at finished frames of a timeline, with all edits applied. '
      'Use it to check edits, text and colours. Fewer frames give larger '
      'pictures.',
      {
        'timelineId': {'type': 'string'},
        'frames': {
          'type': 'array',
          'minItems': 1,
          'maxItems': maxFrames,
          'items': {'type': 'integer', 'minimum': 0},
          'description': 'Frame numbers on the timeline',
        },
      },
      required: ['timelineId', 'frames'],
    ),
    _tool(
      transcript,
      'Read what is said, as [seconds, word] pairs. Give mediaId for original '
      'footage, timelineId for the edited result, or attachmentId for an '
      'attached file. Can take a while. Not every phone has a speech model.',
      {
        ..._source,
        'attachmentId': {'type': 'string', 'description': 'Or an attachment'},
        'language': {
          'type': 'string',
          'description': 'Such as en-IN. Default: the first one the phone has',
        },
      },
    ),
    _tool(
      openAttachment,
      'See or read a file that the user attached. Photos and pages of a PDF '
      'come as pictures, a video as one picture with many small frames, each '
      'with its time in seconds, and documents as text. Long files come in '
      'parts: the answer says how to get the next one.',
      {
        'attachmentId': {'type': 'string'},
        'page': {
          'type': 'integer',
          'minimum': 1,
          'description': 'First page of a PDF to show. Default 1',
        },
        'fromCharacter': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Where to go on in a long text',
        },
        'fromSeconds': {'type': 'number', 'minimum': 0},
        'toSeconds': {'type': 'number', 'description': 'Default: the end'},
        'count': {
          'type': 'integer',
          'minimum': 1,
          'maximum': maxSheet,
          'description': 'How many frames of a video. Default 16',
        },
      },
      required: ['attachmentId'],
    ),
    _tool(
      attachmentToProject,
      'Put an attached video, photo, sound, .cube look or font in the '
      'project, so that edits can use it. It does not appear on a timeline by '
      'itself. Returns its id as mediaId, lutId or fontId.',
      {
        'attachmentId': {'type': 'string'},
      },
      required: ['attachmentId'],
    ),
    _tool(
      addSoundEffect,
      'Put one of the app\'s own short sound effects on an audio track with '
      'room. Change it afterwards like any clip',
      {
        'timelineId': {'type': 'string'},
        'name': {'type': 'string', 'enum': soundEffects},
        'atFrame': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Where it starts',
        },
        'volume': {
          'type': 'number',
          'minimum': 0,
          'maximum': 4,
          'description': 'Default 1',
        },
      },
      required: ['timelineId', 'name', 'atFrame'],
    ),
    _tool(
      searchYouTube,
      'Search YouTube for music, sounds, stock footage, overlays or green '
      'screen effects. Returns id, title, author and seconds of each. Use '
      'reusable unless the user names a certain piece: only then may others '
      'use it. Add what fits with add_from_youtube.',
      {
        'query': {'type': 'string', 'description': 'Words, or a link'},
        'resolution': {
          'type': 'string',
          'enum': ['any', 'hd', '4k'],
          'description': 'At least this. hd is 720p. Default any',
        },
        'length': {
          'type': 'string',
          'enum': ['any', 'short', 'medium', 'long'],
          'description': 'Under 4 minutes, 4 to 20, or over 20. Default any',
        },
        'reusable': {
          'type': 'boolean',
          'description': 'Only Creative Commons. Default false',
        },
      },
      required: ['query'],
    ),
    _tool(
      addFromYouTube,
      'Put the sound or the video of a search result in the project, so that '
      'edits can use it. It does not appear on a timeline by itself: look at '
      'a video with contact_sheet, then place the part you want with '
      'clip_add. Can take minutes. Returns its mediaId. Tell the user the '
      'title and author of what you used.',
      {
        'videoId': {'type': 'string', 'description': 'Id from the search'},
        'kind': {
          'type': 'string',
          'enum': ['sound', 'video'],
          'description': 'Only the sound, or the picture with its sound',
        },
        'lines': {
          'type': 'integer',
          'minimum': 144,
          'description':
              'Least resolution of a video, such as 1080. Default: what the '
              'open timeline needs',
        },
      },
      required: ['videoId', 'kind'],
    ),
    _tool(
      listPlaylists,
      'Read the playlists in which the user keeps sounds from YouTube, for all '
      'projects. Use it when the user mentions a playlist or a sound they '
      'saved. add_from_youtube takes the ids.',
      const {},
    ),
    _tool(
      saveToPlaylist,
      'Keep a sound from search_youtube in a playlist of the user, for later '
      'projects. Only when the user asks for it: undo_my_edits does not take '
      'it back. A playlist with a new name is created.',
      {
        'playlist': {'type': 'string', 'description': 'Its name'},
        'videoId': {'type': 'string', 'description': 'Id from the search'},
      },
      required: ['playlist', 'videoId'],
    ),
    _tool(
      findObject,
      'Find one thing in the picture of a clip and follow it through the whole '
      'clip. Look at the frame with view_frames first, and give a point on the '
      'thing. Returns an objectId for area_set and mask_set. Check a few '
      'frames afterwards. Can take a while. Needs a model that the user '
      'downloads once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'atFrame': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Timeline frame where the thing is seen well',
        },
        'x': {
          'type': 'number',
          'minimum': 0,
          'maximum': 1,
          'description': 'From the left edge of that frame, 0 to 1',
        },
        'y': {
          'type': 'number',
          'minimum': 0,
          'maximum': 1,
          'description': 'From the top edge of that frame, 0 to 1',
        },
        'name': {'type': 'string', 'description': 'Such as Red car'},
      },
      required: ['timelineId', 'clipId', 'atFrame', 'x', 'y', 'name'],
    ),
    _tool(
      stabilise,
      'Take the shaking out of a handheld video clip. No new file is made, and '
      'the edges are cut off a little. Do it before anything follows objects '
      'in the clip. Afterwards clip_steady changes it. Can take a while.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'strength': {
          'type': 'number',
          'minimum': 0,
          'maximum': 1,
          'description':
              '0 only takes out fast shaking, 1 makes every movement slow. '
              'Default 0.5',
        },
        'still': {
          'type': 'boolean',
          'description':
              'As from a tripod, for a camera that stayed in one place',
        },
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      followObject,
      'Let a clip above a video, such as text or a sticker, go along with '
      'something in that video. Put it where it should be at atFrame first. '
      'It keeps that distance. Replaces the keyframes of its place. Look at a '
      'few frames afterwards.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {
          'type': 'string',
          'description': 'The text, sticker or other clip that moves',
        },
        'objectId': {
          'type': 'string',
          'description':
              'From object_find in the video clip below. Leave out to stay at '
              'a place of the scene, such as a wall, while the camera moves',
        },
        'atFrame': {
          'type': 'integer',
          'minimum': 0,
          'description':
              'Timeline frame at which it is in the right place already',
        },
        'changeSize': {
          'type': 'boolean',
          'description':
              'Whether it grows when the object comes nearer. Default false',
        },
      },
      required: ['timelineId', 'clipId', 'atFrame'],
    ),
    _tool(
      keepInMiddle,
      'Move and enlarge a video clip so that something in it stays in the '
      'middle of the frame. Good for a wide video in an upright timeline. '
      'Replaces its place, size and turn.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'objectId': {
          'type': 'string',
          'description': 'From object_find, for this clip',
        },
        'closeness': {
          'type': 'number',
          'minimum': 1,
          'maximum': 3,
          'description':
              '1 only fills the frame, 2 is twice as large. Default 1.3',
        },
      },
      required: ['timelineId', 'clipId', 'objectId'],
    ),
    _tool(
      hideObject,
      'Make something in a clip unrecognisable everywhere, such as a face or '
      'a number plate. Find it with object_find first. Look at several frames '
      'afterwards, and tell the user to check the whole clip.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'objectId': {
          'type': 'string',
          'description': 'From object_find, for this clip',
        },
        'how': {
          'type': 'string',
          'enum': ['blur', 'pixels'],
          'description': 'Default blur',
        },
        'shape': {
          'type': 'string',
          'enum': ['circle', 'rectangle'],
          'description': 'Default circle, for faces',
        },
      },
      required: ['timelineId', 'clipId', 'objectId'],
    ),
    _tool(
      findDepth,
      'Find how near everything in a clip is, and blur what is not in focus. '
      'Afterwards change focusBlur and focusAt with clip_set or keyframe_set. '
      'Can take a while. Needs a model that the user downloads once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      removeObject,
      'Take a thing out of the picture of a clip and fill its place. Find it '
      'with object_find first. What is behind it comes from other moments of '
      'the clip and is made up where it is never seen, so look at a few frames '
      'afterwards. Its shadow stays. Can take minutes. Needs a model that the '
      'user downloads once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'objectId': {
          'type': 'string',
          'description': 'From object_find, for this clip',
        },
      },
      required: ['timelineId', 'clipId', 'objectId'],
    ),
    _tool(
      improveClip,
      'Make a better copy of the footage of a clip and show it in the clip: '
      'less_noise for grainy footage, more_pixels to double the size of small '
      'footage, brighter for footage that is too dark, no_haze for fog or a '
      'dull view into the distance, smooth_slow_motion for slowed down clips '
      '(set their speed first), clear_speech to leave only voices. Can take '
      'minutes. All but less_noise of videos need a model that the user '
      'downloads once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'what': {
          'type': 'string',
          'enum': [
            'less_noise', 'more_pixels', 'brighter', 'no_haze', //
            'smooth_slow_motion', 'clear_speech',
          ],
        },
        'strength': {
          'type': 'number',
          'minimum': 0.1,
          'maximum': 1,
          'description': 'Only for brighter and no_haze. Default 1',
        },
        'times': {
          'type': 'integer',
          'enum': [2, 4],
          'description': 'Only for more_pixels; 4 only for photos. Default 2',
        },
      },
      required: ['timelineId', 'clipId', 'what'],
    ),
    _tool(
      findPeople,
      'Find people more exactly than clip_only_people does by itself, with '
      'soft edges of hair. what: edges cuts them out of the clip, and body '
      'returns objectIds for hair, skin and clothes, for area_set and '
      'mask_set. Can take a while. Needs a model that the user downloads '
      'once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
        'what': {
          'type': 'string',
          'enum': ['edges', 'body'],
        },
      },
      required: ['timelineId', 'clipId', 'what'],
    ),
    _tool(
      splitSound,
      'Split the sound of a clip into speech, music and other sounds. Each '
      'becomes a clip on an audio track, so that it can be changed or removed '
      'alone, and the clip itself becomes silent. Can take minutes. Needs a '
      'model that the user downloads once.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string'},
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      searchWebPhotos,
      'Search the web for photos, backgrounds and cut-out pictures. Shows a '
      'small picture of each result, so choose by looking. Use reusable unless '
      'the user wants something that only exists otherwise: the others belong '
      'to somebody. Add one with add_web_photo.',
      {
        'query': {'type': 'string'},
        'reusable': {
          'type': 'boolean',
          'description': 'Only with a free licence. Default false',
        },
        'noBackground': {
          'type': 'boolean',
          'description': 'Only with a transparent background. Default false',
        },
        'large': {
          'type': 'boolean',
          'description': 'At least 1920 pixels on the long side',
        },
        'shape': {
          'type': 'string',
          'enum': ['any', 'tall', 'wide', 'square'],
        },
        'skip': {
          'type': 'integer',
          'minimum': 0,
          'maximum': 200,
          'description': 'How many results to pass over, to see more',
        },
      },
      required: ['query'],
    ),
    _tool(
      addWebPhoto,
      'Put a photo from search_web_photos in the project, so that edits can '
      'use it. Place it with clip_add. Returns its mediaId. Some sites do not '
      'give out their photos: then take another. Tell the user the source, '
      'and the credit if there is one.',
      {
        'photoId': {'type': 'string', 'description': 'Id from the search'},
      },
      required: ['photoId'],
    ),
    _tool(
      findBeats,
      'Find the beats of the music in a clip. get_project then lists them as '
      'beatFrames, for cuts on the beat.',
      {
        ..._clip,
        'remove': {'type': 'boolean', 'description': 'Forget them instead'},
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      matchLoudness,
      'Set the volume of a clip so that it sounds as loud as other clips that '
      'this was used on, at the level video sites play. Measured, not guessed. '
      'Music under speech should be quieter afterwards.',
      _clip,
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      findSilences,
      'Find the pauses in the sound of a clip. Returns parts for '
      'clip_cut_out, which removes them.',
      {
        ..._clip,
        'quieterThanDb': {
          'type': 'number',
          'minimum': -48,
          'maximum': -6,
          'description': 'Default: between the background and the voice',
        },
        'longerThanSeconds': {
          'type': 'number',
          'minimum': 0.2,
          'maximum': 10,
          'description': 'Default 0.5',
        },
        'keepSeconds': {
          'type': 'number',
          'minimum': 0,
          'maximum': 0.5,
          'description': 'Silence to leave at each side. Default 0.1',
        },
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      addCaptions,
      'Put captions on a new layer: for everything that is said on the '
      'timeline, or from an attached SRT or WebVTT file. Change their look '
      'with text_style_use or text_set. Listening can take a while. Not every '
      'phone has a speech model.',
      {
        'timelineId': {'type': 'string'},
        'language': {
          'type': 'string',
          'description': 'Such as en-IN. Default: the first one the phone has',
        },
        'highlightWords': {
          'type': 'boolean',
          'description': 'Light up each word as it is said. Default false',
        },
        'attachmentId': {
          'type': 'string',
          'description': 'A file with captions, instead of listening',
        },
      },
      required: ['timelineId'],
    ),
    _tool(
      autoColour,
      'Correct the light and white balance of a clip from three of its '
      'frames. A good start before other grading.',
      _clip,
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      matchPhoto,
      'Give a clip the light and colours of a photo: one that the user '
      'attached, or one in the project. Replaces its grade. Look at the result '
      'and adjust it with grade_set.',
      {
        ..._clip,
        'attachmentId': {'type': 'string'},
        'mediaId': {
          'type': 'string',
          'description': 'Or a photo in the project',
        },
      },
      required: ['timelineId', 'clipId'],
    ),
    _tool(
      measureColours,
      'Measure a finished frame, as scopes do: how dark and bright it is, what '
      'is lost in black or white, and the colour of shadows, middle tones and '
      'highlights. Numbers are 0 to 1. Use it to match clips exactly.',
      {
        'timelineId': {'type': 'string'},
        'frame': {'type': 'integer', 'minimum': 0},
      },
      required: ['timelineId', 'frame'],
    ),
    _tool(
      pickColour,
      'Take the colour at a point of a clip, as a finger on the picture does. '
      'use: key makes that colour see-through, for a green screen; range '
      'limits the grade of the clip, or of an area, to that colour. Look at '
      'the frame with view_frames first.',
      {
        ..._clip,
        'atFrame': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Timeline frame where the colour is seen',
        },
        'x': {
          'type': 'number',
          'minimum': 0,
          'maximum': 1,
          'description': 'From the left edge of that frame',
        },
        'y': {
          'type': 'number',
          'minimum': 0,
          'maximum': 1,
          'description': 'From the top edge of that frame',
        },
        'use': {
          'type': 'string',
          'enum': ['key', 'range'],
        },
        'areaId': {'type': 'string', 'description': 'Only for range'},
      },
      required: ['timelineId', 'clipId', 'atFrame', 'x', 'y', 'use'],
    ),
    _tool(
      listStyles,
      'Read the names of the colour filters and text styles: those of the app '
      'and those that the user saved.',
      const {},
    ),
    _tool(
      useFilter,
      'Put a colour filter from list_styles on a clip or on an area of it. '
      'Replaces the grade. Make it weaker with the strength of grade_set.',
      {
        ..._clip,
        'areaId': {'type': 'string'},
        'name': {'type': 'string'},
      },
      required: ['timelineId', 'clipId', 'name'],
    ),
    _tool(
      useTextStyle,
      'Give a text, or all texts of a timeline, a style from list_styles.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {'type': 'string', 'description': 'Leave out for all texts'},
        'name': {'type': 'string'},
      },
      required: ['timelineId', 'name'],
    ),
    _tool(
      saveStyle,
      'Keep the grade or the text style of a clip for later projects. Only '
      'when the user asks for it: undo_my_edits does not take it back.',
      {
        ..._clip,
        'kind': {
          'type': 'string',
          'enum': ['filter', 'text'],
        },
        'name': {'type': 'string', 'description': 'A name that is not in use'},
      },
      required: ['timelineId', 'clipId', 'kind', 'name'],
    ),
    _tool(
      fitClips,
      'Size a clip, or all clips of the main track, so that it covers the '
      'whole frame or fits inside it, and put it in the middle. For footage of '
      'another shape than the timeline.',
      {
        'timelineId': {'type': 'string'},
        'clipId': {
          'type': 'string',
          'description': 'Leave out for the whole main track',
        },
        'how': {
          'type': 'string',
          'enum': ['cover', 'inside'],
        },
      },
      required: ['timelineId', 'how'],
    ),
    _tool(
      exportVideo,
      'Save a finished timeline as a video in the gallery of the phone. Only '
      'when the user asks for it, and as the last step. Long videos go on '
      'after the answer. Nothing is posted or shared.',
      {
        'timelineId': {'type': 'string'},
        'lines': {
          'type': 'integer',
          'enum': [1080, 1440, 2160],
          'description': 'The short side. Default: what keeps all detail',
        },
        'quality': {
          'type': 'string',
          'enum': ['small', 'high', 'best'],
          'description': 'Default high',
        },
        'h264': {
          'type': 'boolean',
          'description': 'For old devices. Default false, which is HEVC',
        },
      },
      required: ['timelineId'],
    ),
    _tool(
      saveCaptions,
      'Save all text of a timeline as an SRT file in the Downloads of the '
      'phone. Only when the user asks for it.',
      {
        'timelineId': {'type': 'string'},
      },
      required: ['timelineId'],
    ),
    _tool(
      smartModels,
      'Without an argument: which smart tools need a download, how large it '
      'is, and which are on the phone. With download: fetch one. It uses the '
      'internet connection of the user, so only after they agreed to the size '
      'in this chat.',
      {
        'download': {'type': 'string', 'description': 'The id of a model'},
      },
    ),
    _tool('undo_my_edits', 'Undo the edits made since the last prompt', {}),
  ];

  // These need the media engine, so the app runs them itself.
  static const contactSheet = 'contact_sheet';
  static const viewFrames = 'view_frames';
  static const transcript = 'get_transcript';
  static const openAttachment = 'open_attachment';
  static const attachmentToProject = 'attachment_to_project';
  static const addSoundEffect = 'sound_effect_add';
  static const searchYouTube = 'search_youtube';
  static const addFromYouTube = 'add_from_youtube';
  static const listPlaylists = 'list_playlists';
  static const saveToPlaylist = 'save_to_playlist';
  static const findObject = 'object_find';
  static const stabilise = 'clip_stabilise';
  static const followObject = 'clip_follow';
  static const keepInMiddle = 'clip_keep_middle';
  static const hideObject = 'object_hide';
  static const findDepth = 'find_depth';
  static const removeObject = 'object_remove';
  static const improveClip = 'clip_improve';
  static const findPeople = 'people_find';
  static const splitSound = 'clip_split_sounds';
  static const searchWebPhotos = 'search_web_photos';
  static const addWebPhoto = 'add_web_photo';
  static const findBeats = 'find_beats';
  static const matchLoudness = 'match_loudness';
  static const findSilences = 'find_silences';
  static const addCaptions = 'captions_add';
  static const autoColour = 'colour_auto';
  static const matchPhoto = 'colour_match_photo';
  static const measureColours = 'measure_colours';
  static const pickColour = 'colour_pick';
  static const listStyles = 'list_styles';
  static const useFilter = 'filter_use';
  static const useTextStyle = 'text_style_use';
  static const saveStyle = 'style_save';
  static const fitClips = 'clip_fit';
  static const exportVideo = 'export_video';
  static const saveCaptions = 'captions_save';
  static const smartModels = 'smart_models';
  static const soundEffects = [
    'whoosh', 'swish', 'pop', 'click', 'ding', 'success', //
    'wrong', 'boom', 'riser', 'shutter', 'typing', 'heartbeat',
  ];
  static const maxFrames = 12;
  static const maxSheet = 30;

  static const _clip = <String, Object?>{
    'timelineId': {'type': 'string'},
    'clipId': {'type': 'string'},
  };

  static const _source = <String, Object?>{
    'mediaId': {'type': 'string', 'description': 'Original footage'},
    'timelineId': {'type': 'string', 'description': 'Or a timeline'},
  };

  Timeline _timeline(Object? id) => editor.project.timelines.firstWhere(
    (t) => t.id == id,
    orElse: () => throw EditException('No timeline "$id"'),
  );

  /// The timeline that [args] names, or one that shows only the named media.
  Timeline sourceToView(Map<String, Object?> args) {
    final mediaId = args['mediaId'];
    if ((mediaId == null) == (args['timelineId'] == null)) {
      throw const EditException('Give either "mediaId" or "timelineId"');
    }
    if (mediaId == null) return _timeline(args['timelineId']);
    final media = editor.project.media.firstWhere(
      (m) => m.id == mediaId,
      orElse: () => throw EditException('No media "$mediaId"'),
    );
    return timelineOf(media);
  }

  /// A timeline that shows only [media].
  static Timeline timelineOf(MediaItem media) {
    final hasPicture = media.width > 0 && media.height > 0;
    final clip = Clip(
      id: 'view',
      mediaId: media.id,
      start: 0,
      duration: media.duration > 0 ? media.duration : ticksPerSecond,
    );
    return Timeline(
      id: 'view',
      name: media.name,
      width: hasPicture ? media.width : 2,
      height: hasPicture ? media.height : 2,
      frameRate: const FrameRate(30),
      tracks: [
        Track(
          id: 'view',
          kind: hasPicture ? TrackKind.video : TrackKind.audio,
          clips: [clip],
        ),
      ],
    );
  }

  /// Reads the arguments of [contactSheet]: what to show, and when, in ticks.
  (Timeline, List<int>) sheetToView(Map<String, Object?> args) =>
      partToView(sourceToView(args), args);

  /// The moments of [timeline] that [args] asks for.
  static (Timeline, List<int>) partToView(
    Timeline timeline,
    Map<String, Object?> args,
  ) {
    if (!timeline.tracks.any(
      (t) => t.kind == TrackKind.video && t.clips.isNotEmpty,
    )) {
      throw const EditException('It has no picture');
    }
    num? number(String name) => switch (args[name]) {
      null => null,
      final num n when n.isFinite => n,
      _ => throw EditException('"$name" must be a number'),
    };
    final end = timeline.duration;
    final from = ((number('fromSeconds') ?? 0) * ticksPerSecond).round();
    final to = switch (number('toSeconds')) {
      null => end,
      final n => (n * ticksPerSecond).round().clamp(0, end),
    };
    final count = number('count') ?? 16;
    if (count is! int || count < 1 || count > maxSheet) {
      throw const EditException('"count" must be 1 to $maxSheet');
    }
    if (from < 0 || from >= to) {
      throw EditException(
        'That part is empty. It lasts ${end / ticksPerSecond} seconds',
      );
    }
    // In the middle of equal parts, on whole frames, without repeats.
    final rate = timeline.frameRate;
    return (
      timeline,
      {
        for (var i = 0; i < count; i++)
          rate.toTicks(
            rate.floorFrame(from + (to - from) * (2 * i + 1) ~/ (2 * count)),
          ),
      }.toList(),
    );
  }

  /// The timeline that [args] name. With [edit] it has to be one that may be
  /// changed.
  Timeline timelineIn(Map<String, Object?> args, {bool edit = true}) {
    final timeline = _timeline(args['timelineId']);
    if (edit) _checkEditable(timeline.id);
    return timeline;
  }

  /// Reads the arguments of [addSoundEffect].
  ({Timeline timeline, String name, int frame, double volume}) effectToAdd(
    Map<String, Object?> args,
  ) {
    final timeline = _timeline(args['timelineId']);
    _checkEditable(timeline.id);
    final name = args['name'];
    final frame = args['atFrame'];
    final volume = args['volume'] ?? 1;
    if (name is! String || !soundEffects.contains(name)) {
      throw EditException('"name" must be one of ${soundEffects.join(', ')}');
    }
    if (frame is! int || frame < 0) {
      throw const EditException('"atFrame" must be a whole number from 0');
    }
    if (volume is! num || volume < 0 || volume > 4) {
      throw const EditException('"volume" must be 0 to 4');
    }
    return (
      timeline: timeline,
      name: name,
      frame: frame,
      volume: volume.toDouble(),
    );
  }

  /// The clip that [args] name, for a tool that looks at its pictures, or with
  /// [sound] for one that listens to it.
  (Timeline, Track, Clip) clipToSearch(
    Map<String, Object?> args, {
    bool sound = false,
  }) {
    final timeline = _timeline(args['timelineId']);
    _checkEditable(timeline.id);
    for (final track in timeline.tracks) {
      for (final clip in track.clips) {
        if (clip.id != args['clipId']) continue;
        if (sound) {
          final media = editor.project.mediaById(clip.mediaId);
          if (!media.hasAudio || !media.kind.isFile || clip.freezeAt != null) {
            throw const EditException('This clip has no sound');
          }
        } else if (track.kind != TrackKind.video || clip.isBuiltIn) {
          throw const EditException('Only videos and photos can be searched');
        }
        return (timeline, track, clip);
      }
    }
    throw EditException('No clip "${args['clipId']}" in this timeline');
  }

  /// Any clip with a picture that [args] name, such as text.
  (Timeline, Clip) clipToMove(Map<String, Object?> args) {
    final timeline = _timeline(args['timelineId']);
    _checkEditable(timeline.id);
    for (final track in timeline.tracks) {
      for (final clip in track.clips) {
        if (clip.id != args['clipId']) continue;
        if (track.kind != TrackKind.video) {
          throw const EditException('A sound has no place');
        }
        return (timeline, clip);
      }
    }
    throw EditException('No clip "${args['clipId']}" in this timeline');
  }

  void _checkEditable(Object? timelineId) {
    if (!readOnlyTimelines.contains(timelineId)) return;
    throw EditException(
      'Timeline "$timelineId" is read-only. Edit the copy made for you, or '
      'clone it.',
    );
  }

  /// Reads the arguments of [viewFrames].
  (Timeline, List<int>) framesToView(Map<String, Object?> args) {
    final frames = args['frames'];
    if (frames is! List ||
        frames.isEmpty ||
        frames.length > maxFrames ||
        frames.any((f) => f is! int)) {
      throw const EditException('"frames" needs 1 to $maxFrames whole numbers');
    }
    final timeline = _timeline(args['timelineId']);
    final end = timeline.frameRate.nearestFrame(timeline.duration);
    for (final f in frames.cast<int>()) {
      if (f < 0 || f >= end) {
        throw EditException('Frame $f is outside the timeline of $end frames');
      }
    }
    return (timeline, frames.cast<int>());
  }

  /// Runs a tool. [turnId] groups edits for undo; [callId] makes retries safe.
  /// Throws [EditException] with a message the AI can act on.
  Map<String, Object?> call(
    String name,
    Map<String, Object?> args, {
    required String turnId,
    required String callId,
  }) {
    switch (name) {
      case 'get_project':
        return describe();
      case 'undo_my_edits':
        return {
          'undone': editor.undoGroup(turnId),
          'revision': editor.revision,
        };
    }
    final List<CommandCall> calls;
    if (name == 'edit_batch') {
      final commands = args['commands'];
      if (commands is! List) throw const EditException('Missing "commands"');
      calls = [for (final c in commands) _readCall(c)];
    } else {
      calls = [CommandCall(name, args)];
    }
    for (final call in calls) {
      if (_appOnly.contains(call.name)) {
        throw EditException('Unknown command "${call.name}"');
      }
      final changed = switch (call.name) {
        'timeline_clone' => null,
        'clip_copy' => call.args['toTimelineId'] ?? call.args['timelineId'],
        _ => call.args['timelineId'],
      };
      _checkEditable(changed);
    }
    final expected = args['expectedRevision'];
    final result = editor.apply(
      calls,
      expectedRevision: name == 'edit_batch' && expected is int
          ? expected
          : null,
      requestId: callId,
      group: turnId,
      label: 'AI edit',
    );
    return {'revision': result.revision, 'createdIds': result.createdIds};
  }

  static CommandCall _readCall(Object? json) {
    if (json case {'name': final String name, 'args': final Map args}) {
      return CommandCall(name, args.cast<String, Object?>());
    }
    throw const EditException('Each command needs "name" and "args"');
  }

  /// The project in frames, without file paths.
  Map<String, Object?> describe() {
    final p = editor.project;
    return {
      'revision': editor.revision,
      'name': p.name,
      if (p.fonts.isNotEmpty)
        'fonts': [
          for (final f in p.fonts) {'id': f.id, 'name': f.name},
        ],
      if (p.luts.isNotEmpty)
        'luts': [
          for (final l in p.luts) {'id': l.id, 'name': l.name},
        ],
      'media': [
        for (final m in p.media)
          {
            'id': m.id,
            'kind': m.kind.name,
            'name': m.name,
            'seconds': m.duration / ticksPerSecond,
            'width': m.width,
            'height': m.height,
            'hasAudio': m.hasAudio,
            'author': ?m.sourceAuthor,
            if (m.isHdr) 'hdr': true,
            if (m.log != null) 'log': m.log!.name,
          },
      ],
      if (p.findings.isNotEmpty)
        'findings': [
          for (final f in p.findings)
            {
              'id': f.id,
              'kind': f.kind.name,
              'mediaId': f.mediaId,
              'name': f.name,
              'fromSeconds': f.from / ticksPerSecond,
              'toSeconds': f.to / ticksPerSecond,
            },
        ],
      'timelines': [for (final t in p.timelines) _describeTimeline(p, t)],
    };
  }

  static Map<String, Object?> _describeTimeline(Project project, Timeline t) {
    int frames(int ticks) => t.frameRate.nearestFrame(ticks);
    Map<String, Object?> values(Clip c, Map<ClipProp, Animated> props) => {
      for (final MapEntry(key: p, :value) in props.entries)
        p.name: value.moves
            ? [
                for (final k in value.keys)
                  {
                    'atFrame': frames(c.ticksAt(k.at)),
                    'value': k.value,
                    'easing': k.easing.name,
                  },
              ]
            : value.fixed,
    };
    return {
      'id': t.id,
      'name': t.name,
      'width': t.width,
      'height': t.height,
      'frameRate': t.frameRate.toJson(),
      if (t.hdr) 'hdr': true,
      'durationFrames': frames(t.duration),
      if (t.markers.isNotEmpty)
        'markers': [
          for (final m in t.markers)
            {
              'id': m.id,
              'atFrame': frames(m.at),
              'name': m.name,
              'color': m.color.name,
            },
        ],
      'tracks': [
        for (final track in t.tracks)
          {
            'id': track.id,
            'kind': track.kind.name,
            'muted': track.muted,
            'locked': track.locked,
            'hidden': track.hidden,
            'clips': [
              for (final c in track.clips)
                {
                  'id': c.id,
                  'mediaId': c.mediaId,
                  'startFrame': frames(c.start),
                  'endFrame': frames(c.end),
                  'sourceInFrame': frames(c.sourceIn),
                  if (c.freezeAt != null)
                    'frozen': true
                  else if (c.speedCurve.isEmpty)
                    'speedPercent': c.speedPercent
                  else
                    'speedPoints': [
                      for (final p in c.speedCurve)
                        {
                          'atFrame': frames(c.ticksAt(p.at)),
                          'percent': (p.speed * 100).round(),
                        },
                    ],
                  if (c.reversed) 'reversed': true,
                  if (c.pitchFollowsSpeed) 'pitchFollowsSpeed': true,
                  ...values(c, c.props),
                  if (c.beats(project.mediaById(c.mediaId)) case final beats
                      when beats.isNotEmpty)
                    'beatFrames': [for (final b in beats) frames(b)],
                  if (c.shownMarkers case final markers when markers.isNotEmpty)
                    'markers': [
                      for (final (m, at) in markers)
                        {
                          'id': m.id,
                          'atFrame': frames(at),
                          'name': m.name,
                          'color': m.color.name,
                        },
                    ],
                  if (!c.crop.isNone) 'crop': c.crop.toJson(),
                  if (c.flipX) 'flipX': true,
                  if (c.flipY) 'flipY': true,
                  if (c.blend != Blend.normal) 'blend': c.blend.name,
                  if (c.text != null) 'text': c.text!.toJson(),
                  // All points of a drawing by hand would only take up room.
                  if (c.drawing case final drawing?)
                    'drawing': [
                      for (final s in drawing.strokes)
                        {
                          'tool': s.tool.name,
                          'color': s.color,
                          'width': s.width,
                          if (s.isFilled) 'filled': true,
                        },
                    ],
                  if (c.mask case final mask?)
                    'mask': {
                      'shape': mask.shape.name,
                      'objectId': ?mask.objectId,
                      'inverted': mask.inverted,
                    },
                  if (c.key != null) 'key': c.key!.toJson(),
                  if (c.onlyPeople) 'onlyPeople': true,
                  if (c.smooth) 'smooth': true,
                  'depthId': ?c.depthId,
                  'peopleId': ?c.peopleId,
                  if (c.steady != null) 'steady': c.steady!.toJson(),
                  if (c.areas.isNotEmpty)
                    'areas': [
                      for (final x in c.areas)
                        {
                          'id': x.id,
                          'shape': x.mask.shape.name,
                          'objectId': ?x.mask.objectId,
                          if (x.mask.inverted) 'inverted': true,
                          ...values(c, x.props),
                          'grade': x.grade.toJson(),
                        },
                    ],
                  if (!c.grade.isNone || c.grade.range != null)
                    'grade': c.grade.toJson(),
                  if (c.transition case final x?)
                    'transition': {
                      'kind': x.kind.name,
                      'durationFrames': frames(x.duration),
                    },
                  for (final (key, edge) in [
                    ('intro', c.intro),
                    ('outro', c.outro),
                  ])
                    if (edge != null) ...{
                      key: edge.kind.name,
                      '${key}Frames': frames(edge.duration),
                    },
                  if (c.fadeIn != 0) 'fadeInFrames': frames(c.fadeIn),
                  if (c.fadeOut != 0) 'fadeOutFrames': frames(c.fadeOut),
                },
            ],
          },
      ],
    };
  }

  static Map<String, Object?> _tool(
    String name,
    String description,
    Map<String, Object?> properties, {
    List<String> required = const [],
  }) => {
    'name': name,
    'description': description,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': properties,
      'required': required,
    },
  };
}
