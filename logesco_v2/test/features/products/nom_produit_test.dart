import 'package:flutter_test/flutter_test.dart';
import 'package:logesco_v2/features/products/utils/nom_produit.dart';

void main() {
  test('casse, accents et espaces ignorés', () {
    expect(NomProduit.normaliser('  Café   NOIR '), 'cafe noir');
    expect(NomProduit.normaliser('Crème brûlée'), 'creme brulee');
    expect(NomProduit.memeNom('Café Noir', 'cafe  noir'), isTrue);
  });

  test('noms différents ou vides : pas de doublon', () {
    expect(NomProduit.memeNom('Café Noir', 'Café Noir Bio'), isFalse);
    expect(NomProduit.memeNom('', ''), isFalse);
    expect(NomProduit.memeNom('   ', ''), isFalse);
  });
}
