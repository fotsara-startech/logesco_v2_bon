/// Comparaison des noms d'articles : deux articles ne peuvent pas porter le même nom.
/// La casse, les accents et les espaces en trop sont ignorés (« Café  Noir » = « cafe noir »), comme sur le serveur.
class NomProduit {
  static const _accents = {
    'àáâãäå': 'a',
    'ç': 'c',
    'èéêë': 'e',
    'ìíîï': 'i',
    'ñ': 'n',
    'òóôõö': 'o',
    'ùúûü': 'u',
    'ýÿ': 'y',
    'œ': 'oe',
    'æ': 'ae',
  };

  /// Forme de comparaison d'un nom
  static String normaliser(String nom) {
    var s = nom.toLowerCase();
    _accents.forEach((avec, sans) {
      for (final c in avec.split('')) {
        s = s.replaceAll(c, sans);
      }
    });
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool memeNom(String a, String b) {
    final na = normaliser(a);
    return na.isNotEmpty && na == normaliser(b);
  }
}
