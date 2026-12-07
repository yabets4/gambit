/// Move classifications produced by the hub's Game Review.
enum MoveClass {
  brilliant('Brilliant', '!!', 0xFF1BACA6),
  great('Great', '!', 0xFF5C8BB0),
  best('Best', '★', 0xFF81B64C),
  excellent('Excellent', '✓', 0xFF96BC4B),
  good('Good', '○', 0xFF95B776),
  book('Book', 'B', 0xFFA88865),
  forced('Forced', '□', 0xFF8F8F8F),
  inaccuracy('Inaccuracy', '?!', 0xFFF7C631),
  mistake('Mistake', '?', 0xFFFFA459),
  miss('Miss', '✗', 0xFFFF7769),
  blunder('Blunder', '??', 0xFFFA412D);

  const MoveClass(this.label, this.symbol, this.defaultArgb);

  final String label;

  /// Short symbol drawn on the board and in the move list (our own glyphs, 2 chars max).
  final String symbol;

  /// Colour as 0xAARRGGBB so this file stays Flutter-free.
  final int defaultArgb;

  /// Opt-in palette that people with red-green colour blindness can tell apart (Okabe-Ito):
  /// good moves in blues and greens, errors from yellow through orange to vermillion.
  static bool colorBlind = false;
  static const _colorBlindArgb = [
    0xFF56B4E9, 0xFF0072B2, 0xFF009E73, 0xFF3FB58F, 0xFF7FC8AE, 0xFFA88865, 0xFF8F8F8F,
    0xFFF0E442, 0xFFE69F00, 0xFFCC79A7, 0xFFD55E00,
  ];

  /// The colour to draw this class with.
  int get argb => colorBlind ? _colorBlindArgb[index] : defaultArgb;

  static MoveClass parse(String? name) =>
      MoveClass.values.firstWhere((c) => c.name == name, orElse: () => MoveClass.good);

  bool get isError => this == inaccuracy || this == mistake || this == miss || this == blunder;
}
