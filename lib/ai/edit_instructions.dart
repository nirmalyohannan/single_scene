/// A ready-made description of a style that the user can add to a request.
class EditInstruction {
  const EditInstruction(this.title, this.text);
  final String title;

  /// What the user and the AI read. Numbers are on the scales of its tools.
  final String text;
}

/// By category, in the order they are shown.
const editInstructions = <String, List<EditInstruction>>{
  'Kind of video': [
    EditInstruction(
      'Travel',
      'Open with the widest or most striking view in the first second. Then '
          'alternate places, details and people, and follow the order of the '
          'journey. Keep shots 1.5 to 3 seconds, slower for landscapes. End on '
          'a calm view or a sunset.',
    ),
    EditInstruction(
      'Vlog',
      'Tell it as a story led by the person speaking. Read the transcript, '
          'keep the sentences that move the story on, and cover cuts in the '
          'speech with other footage of what is being talked about. Keep '
          'speech clear above everything else.',
    ),
    EditInstruction(
      'Interview or podcast',
      'Read the transcript first. Keep whole thoughts, remove questions that '
          'the answer makes clear, false starts and long pauses. Never change '
          'what somebody meant. Hide jumps with a slight change of scale, '
          'about 1.0 to 1.12, or with other footage.',
    ),
    EditInstruction(
      'Product',
      'Show the product within the first second. Go from the whole product to '
          'details to its use. One idea in each shot, clean and steady, with '
          'short text for each benefit. Keep the colours of the product true. '
          'End on the product alone, held for 2 seconds.',
    ),
    EditInstruction(
      'Food',
      'Lead with the most appetising close shot, then the steps in order, '
          'then the finished dish. Cut on movements such as pouring, slicing '
          'and steam. Keep the sounds of cooking audible. Warm, clean colours, '
          'with whites that stay white.',
    ),
    EditInstruction(
      'Sport and action',
      'Build each moment as approach, peak, result. Cut into the movement and '
          'let the peak land on a beat. Slow only the peak, to 30 to 50 '
          'percent, and return to full speed right after it.',
    ),
    EditInstruction(
      'Wedding or family',
      'Put people and feeling first: looks, laughter, hands, embraces. Keep '
          'shots 2.5 to 5 seconds, with soft dissolves between scenes and '
          'plain cuts within them. Let important words be heard with the music '
          'low. Skin must look natural.',
    ),
    EditInstruction(
      'Tutorial',
      'One step at a time, in order, each with a short numbered title. Remove '
          'waiting, or speed it up to 400 percent or more. Zoom in where a '
          'detail matters, and hold the result of a step long enough to read '
          'and understand it.',
    ),
  ],
  'Editing style': [
    EditInstruction(
      'Fast and punchy',
      'Hook in the first second, no slow start. Most shots 0.4 to 1.2 seconds, '
          'and something new at least every 2 seconds: a shot, a zoom, a word. '
          'Remove every pause. Plain cuts on the beat, few transitions.',
    ),
    EditInstruction(
      'Cinematic',
      'Take time: shots of 3 to 6 seconds, wide before close. Plain cuts, and '
          'a fade through black only between chapters. Use slow, eased scale '
          'moves from 1.0 to about 1.06 on still shots. Few words, small and '
          'widely placed. Let sound and picture breathe before the end.',
    ),
    EditInstruction(
      'Calm and minimal',
      'Fewer, longer shots of 4 seconds or more. No effects, no moving text. '
          'Dissolves of about 1 second between scenes. Natural sound with soft '
          'music far below it.',
    ),
    EditInstruction(
      'Documentary',
      'Clear and honest. Begin with a question or a strong statement, then '
          'show where and who. Let pictures prove what is said. Natural '
          'colours, plain titles with names and places, no flashy effects.',
    ),
    EditInstruction(
      'Montage to music',
      'Find the beats of the music and place cuts on them: '
          'every second or fourth beat in calm parts, every beat in strong '
          'ones. Save the best shots for the strongest part. Group shots by '
          'movement or colour so that each leads to the next.',
    ),
    EditInstruction(
      'Retro tape',
      'Make it feel like an old home video: screen lines about 0.25, grain about 0.3, colour split about 0.1, a little flicker, fade about 0.3 and '
          'lower saturation. Simple cuts and a small date in a mono font in a '
          'lower corner. Put the look on one colour layer over everything.',
    ),
  ],
  'Cuts': [
    EditInstruction(
      'Remove useless parts',
      'Look through all footage and the transcript first. Remove shaking '
          'starts and ends, blurred or accidental shots, repeated takes (keep '
          'the best), silence and waiting. Close the gaps. Do not '
          'remove anything that carries the story.',
    ),
    EditInstruction(
      'Tight speech',
      'Use the transcript to cut pauses longer than 0.4 seconds, filler words '
          'and repeated starts. Leave about 0.1 seconds before and after '
          'words so that none is clipped, and a longer pause where a thought '
          'ends.',
    ),
    EditInstruction(
      'Cut on the beat',
      'Place every cut exactly on a beat of the music, stronger '
          'cuts on stronger moments. Trim the shots to fit instead of changing '
          'their speed.',
    ),
    EditInstruction(
      'Cut on movement',
      'Cut in the middle of a movement and continue with a shot whose movement '
          'has the same direction and speed. Look at both sides of each cut to check that they fit together.',
    ),
    EditInstruction(
      'Sound leads the cut',
      'Let the sound of the next shot begin 0.3 to 0.8 seconds before its '
          'picture, or let the last sound run on over the next picture. Separate the sound from the picture and trim them differently. Fade '
          'both ends of the sound briefly.',
    ),
    EditInstruction(
      'Speed ramps',
      'Vary the speed within a shot: come in fast at 200 to 400 percent, slow to '
          '40 to 60 percent at the key moment, and leave fast. Ramp gradually, '
          'at most one ramp in a shot, and only in shots with clear movement.',
    ),
    EditInstruction(
      'Soft transitions',
      'Use dissolves of 12 to 20 frames between scenes and plain cuts within '
          'a scene. One kind of transition in the whole video.',
    ),
  ],
  'Colour grade': [
    EditInstruction(
      'Natural and clean',
      'First make all shots match: exposure, then temperature and tint until '
          'white things are white. Then contrast about 0.1 and vibrance about '
          '0.15. Skin must look like skin. It should not look graded.',
    ),
    EditInstruction(
      'Teal and orange',
      'After matching the shots: lift towards teal (red about -0.04, blue '
          'about 0.04) and gain slightly warm (red about 0.04, blue about '
          '-0.03). Contrast about 0.2, blue hue slightly towards aqua. Protect '
          'skin: it stays a natural orange, never red.',
    ),
    EditInstruction(
      'Warm golden hour',
      'Temperature about 0.2 to 0.3, highlights about -0.15 to keep the sky, '
          'shadows about 0.15, vibrance about 0.2 and glow about 0.12. '
          'Greens a little towards yellow. White clothes may be warm but not '
          'orange.',
    ),
    EditInstruction(
      'Moody and dark',
      'Exposure about -0.3 to -0.5, contrast about 0.2, highlights about -0.3, '
          'saturation about -0.2, slightly cool shadows, vignette about 0.25. '
          'Faces must stay readable: brighten them with a soft mask on a '
          'colour layer if needed.',
    ),
    EditInstruction(
      'Film look',
      'Fade about 0.2, a soft S-curve that keeps detail in the highlights, '
          'saturation about -0.1, greens less saturated, a slightly warm gain '
          'and slightly green shadows. Grain about 0.12. No sharpening.',
    ),
    EditInstruction(
      'Bright and airy',
      'Exposure about 0.3, shadows about 0.35, contrast about -0.1, '
          'highlights about -0.2 so that nothing burns out. Whites neutral or '
          'very slightly warm, greens lighter and less saturated.',
    ),
    EditInstruction(
      'Bold and vivid',
      'Contrast about 0.25, vibrance about 0.35, saturation about 0.1, a '
          'little sharpen. Make the main colour of each scene stand out by adjusting that colour alone, but keep skin natural.',
    ),
    EditInstruction(
      'Black and white',
      'Saturation -1. Then shape it with light: contrast about 0.3, deep but '
          'not empty blacks, bright faces. Match brightness between shots. Grain about 0.1.',
    ),
    EditInstruction(
      'Match all shots',
      'Choose the best looking shot as the example. Bring every other shot to '
          'it: exposure first, then white balance, then contrast and '
          'saturation. Compare them next to each other and correct until none stands out. Add no style.',
    ),
  ],
  'Sound': [
    EditInstruction(
      'Clear voice, soft music',
      'Speech is the most important sound. Clean it with noise removal of about 0.3 to 0.5. Music at volume 0.25 to 0.4 with ducking of about 0.7, so that it '
          'steps back under speech. Fade music in and out over 1 to 2 seconds.',
    ),
    EditInstruction(
      'Playful effects',
      'Add the app\'s sound effects where something happens: pop '
          'for text that appears, click for small steps, whoosh for quick '
          'moves, ding for a good idea, wrong for a joke that fails. Volume '
          '0.4 to 0.7, at most one every 2 seconds, exactly on the frame.',
    ),
    EditInstruction(
      'Cinematic effects',
      'Use few and large sounds: a riser that ends exactly at the big reveal, '
          'a boom on the reveal or the title, a soft whoosh under slow moves. '
          'Leave half a second of near silence before the biggest moment.',
    ),
    EditInstruction(
      'Whoosh on transitions',
      'Put a whoosh or swish under each transition and fast zoom, with its '
          'loudest point on the cut, at volume 0.3 to 0.5. Alternate the two '
          'and leave plain cuts silent.',
    ),
    EditInstruction(
      'Natural sound',
      'No music and no added effects. Keep the real sound of each place, even '
          'out its volume between shots, reduce steady noise, and hide cuts with short fades of 5 to 10 frames.',
    ),
  ],
  'Text': [
    EditInstruction(
      'Captions for everything said',
      'Read the transcript and add captions with the exact words, 2 to 5 words '
          'at a time and at most two lines, in time with the speech. Bold sans, '
          'white, thin dark outline, in the lower third but above the bottom '
          '15 percent, where apps put their buttons.',
    ),
    EditInstruction(
      'Big moving words',
      'One to three words at a time in the heavy font, large (size 0.09 to '
          '0.12), in the middle, popping in. Colour only the key '
          'word. Exactly in time with the speech or the beat.',
    ),
    EditInstruction(
      'Strong opening line',
      'Put one short line of at most 7 words on the first 2 seconds that makes '
          'people want to see the rest. It must be true to the video. Large, '
          'easy to read, and not over a face.',
    ),
    EditInstruction(
      'Small elegant titles',
      'Serif or sans, size about 0.035 to 0.05, not bold, white, no box. '
          'Generous empty space around them. Fade in and out, on screen at '
          'least 2 seconds. Only for places, names and chapters.',
    ),
    EditInstruction('No text', 'Add no text, captions or stickers.'),
  ],
  'Length and shape': [
    EditInstruction(
      'Up to 15 seconds',
      'The finished timeline must be at most 15 seconds. Keep one idea and '
          'only the strongest shots.',
    ),
    EditInstruction(
      'Up to 30 seconds',
      'The finished timeline must be at most 30 seconds: a hook, two or three '
          'moments, and an end.',
    ),
    EditInstruction(
      'Up to 60 seconds',
      'The finished timeline must be at most 60 seconds, with a clear '
          'beginning, middle and end, and no slow part longer than 5 seconds.',
    ),
    EditInstruction(
      'Upright for phones',
      'Make the timeline 1080 by 1920. Scale and move each shot so that the '
          'main person or thing fills the frame and is never cut off. Check how every shot looks.',
    ),
    EditInstruction(
      'Ends where it begins',
      'Make it loop: the last shot should lead back into the first by '
          'movement, colour or place, and the sound should not stop suddenly.',
    ),
  ],
};
