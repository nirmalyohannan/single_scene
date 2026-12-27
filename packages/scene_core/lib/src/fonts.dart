/// What a font is good for: a mood, or a script that it has besides Latin
/// letters.
enum FontGroup {
  strong('Strong'),
  elegant('Elegant'),
  handwritten('Handwritten'),
  playful('Playful'),
  devanagari('हिन्दी · मराठी'),
  malayalam('മലയാളം'),
  tamil('தமிழ்'),
  telugu('తెలుగు'),
  kannada('ಕನ್ನಡ'),
  bengali('বাংলা'),
  gujarati('ગુજરાતી'),
  gurmukhi('ਪੰਜਾਬੀ'),
  arabic('العربية · اردو');

  const FontGroup(this.label);
  final String label;
}

/// A font that comes with the app. Their files are in assets/fonts.
class PackFont {
  const PackFont(
    this._key,
    this.name,
    this.file,
    this.group, {
    this.weighted = false,
  });
  final String _key;
  final String name;

  /// Its file without ".ttf", and its name in the app's own widgets.
  final String file;
  final FontGroup group;

  /// Whether the file has real bold letters.
  final bool weighted;

  /// Used in place of the id of a project's own font.
  String get id => 'pack:$_key';
}

const packFonts = [
  PackFont('bebas', 'Bebas Neue', 'BebasNeue', FontGroup.strong),
  PackFont('anton', 'Anton', 'Anton', FontGroup.strong),
  PackFont('archivoblack', 'Archivo Black', 'ArchivoBlack', FontGroup.strong),
  PackFont(
    'montserrat',
    'Montserrat',
    'Montserrat',
    FontGroup.strong,
    weighted: true,
  ),
  PackFont('oswald', 'Oswald', 'Oswald', FontGroup.strong, weighted: true),
  PackFont(
    'playfair',
    'Playfair Display',
    'PlayfairDisplay',
    FontGroup.elegant,
    weighted: true,
  ),
  PackFont('abril', 'Abril Fatface', 'AbrilFatface', FontGroup.elegant),
  PackFont('lobster', 'Lobster', 'Lobster', FontGroup.handwritten),
  PackFont('pacifico', 'Pacifico', 'Pacifico', FontGroup.handwritten),
  PackFont('caveat', 'Caveat', 'Caveat', FontGroup.handwritten, weighted: true),
  PackFont(
    'dancing',
    'Dancing Script',
    'DancingScript',
    FontGroup.handwritten,
    weighted: true,
  ),
  PackFont('bangers', 'Bangers', 'Bangers', FontGroup.playful),
  PackFont('righteous', 'Righteous', 'Righteous', FontGroup.playful),
  PackFont(
    'orbitron',
    'Orbitron',
    'Orbitron',
    FontGroup.playful,
    weighted: true,
  ),
  PackFont('pressstart', 'Press Start 2P', 'PressStart2P', FontGroup.playful),
  PackFont('baloo', 'Baloo 2', 'Baloo2', FontGroup.devanagari, weighted: true),
  PackFont('hind', 'Hind', 'Hind', FontGroup.devanagari),
  PackFont('yatra', 'Yatra One', 'YatraOne', FontGroup.devanagari),
  PackFont('manjari', 'Manjari', 'Manjari', FontGroup.malayalam),
  PackFont(
    'chettan',
    'Baloo Chettan 2',
    'BalooChettan2',
    FontGroup.malayalam,
    weighted: true,
  ),
  PackFont('chilanka', 'Chilanka', 'Chilanka', FontGroup.malayalam),
  PackFont('gayathri', 'Gayathri', 'Gayathri', FontGroup.malayalam),
  PackFont(
    'catamaran',
    'Catamaran',
    'Catamaran',
    FontGroup.tamil,
    weighted: true,
  ),
  PackFont(
    'thambi',
    'Baloo Thambi 2',
    'BalooThambi2',
    FontGroup.tamil,
    weighted: true,
  ),
  PackFont(
    'tammudu',
    'Baloo Tammudu 2',
    'BalooTammudu2',
    FontGroup.telugu,
    weighted: true,
  ),
  PackFont(
    'tamma',
    'Baloo Tamma 2',
    'BalooTamma2',
    FontGroup.kannada,
    weighted: true,
  ),
  PackFont('da', 'Baloo Da 2', 'BalooDa2', FontGroup.bengali, weighted: true),
  PackFont(
    'bhai',
    'Baloo Bhai 2',
    'BalooBhai2',
    FontGroup.gujarati,
    weighted: true,
  ),
  PackFont(
    'paaji',
    'Baloo Paaji 2',
    'BalooPaaji2',
    FontGroup.gurmukhi,
    weighted: true,
  ),
  PackFont('cairo', 'Cairo', 'Cairo', FontGroup.arabic, weighted: true),
  PackFont('lalezar', 'Lalezar', 'Lalezar', FontGroup.arabic),
  PackFont('reem', 'Reem Kufi', 'ReemKufi', FontGroup.arabic, weighted: true),
];

PackFont? packFont(String? id) =>
    packFonts.where((f) => f.id == id).firstOrNull;
