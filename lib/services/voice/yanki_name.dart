/// What the person calls their assistant (Settings › Genel › Adı): Yankı
/// until they give it a name of their own. The program stays LifeOS Yankı.
abstract final class YankiName {
  static const own = 'Yankı';

  /// Set from the settings.
  static String current = own;

  static bool get given => current != own;

  /// For the voices: they answer to their first name too.
  static String get alsoOwn => given
      ? 'Bu adı sana kullanıcı verdi; “$own” diye seslenirse o da sensin. '
      : '';

  /// [typed] as a name is kept: one or two words of letters, each with a
  /// capital; empty when nothing is left of it.
  static String clean(String typed) {
    final words = typed
        .replaceAll(RegExp(r"[^A-Za-zÇĞİÖŞÜçğıöşüÂÎÛâîû ]"), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => '${_upper(w[0])}${w.substring(1)}');
    final name = words.join(' ');
    return name.length > 24 ? name.substring(0, 24).trim() : name;
  }

  static String _upper(String c) => switch (c) {
    'i' => 'İ',
    'ı' => 'I',
    _ => c.toUpperCase(),
  };
}
