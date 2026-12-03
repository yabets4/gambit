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

  const MoveClass(this.label, this.symbol, this.argb);

  final String label;

  /// Short symbol drawn on the board and in the move list (our own glyphs, 2 chars max).
  final String symbol;

  /// Colour as 0xAARRGGBB so this file stays Flutter-free.
  final int argb;

  static MoveClass parse(String? name) =>
      MoveClass.values.firstWhere((c) => c.name == name, orElse: () => MoveClass.good);

  bool get isError => this == inaccuracy || this == mistake || this == miss || this == blunder;
}
