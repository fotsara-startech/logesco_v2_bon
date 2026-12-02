import 'dart:ui' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:logesco_v2/core/utils/quantity_utils.dart';

void main() {
  setUp(() => Get.locale = const Locale('fr'));

  group('format', () {
    test('un entier s\'affiche sans décimale', () {
      expect(formatQty(3), '3');
      expect(formatQty(3.0), '3');
      expect(formatQty(0), '0');
      expect(formatQty(null), '0');
    });

    test('les décimales utilisent la virgule en français et en espagnol', () {
      expect(formatQty(2.5), '2,5');
      expect(formatQty(0.5), '0,5');
      expect(formatQty(1.25), '1,25');
      Get.locale = const Locale('es');
      expect(formatQty(2.5), '2,5');
    });

    test('le point reste en anglais', () {
      Get.locale = const Locale('en');
      expect(formatQty(2.5), '2.5');
    });

    test('pas de zéros inutiles ni de dérive de flottants', () {
      expect(formatQty(2.50), '2,5');
      expect(formatQty(0.1 + 0.2), '0,3');
      expect(formatQty(10 - 2.5 - 0.5 - 0.1 - 0.2), '6,7');
      expect(formatQty(0.12345), '0,123');
    });
  });

  group('parse', () {
    test('accepte la virgule et le point', () {
      expect(QuantityUtils.parse('2,5'), 2.5);
      expect(QuantityUtils.parse('2.5'), 2.5);
      expect(QuantityUtils.parse(' 0,5 '), 0.5);
      expect(QuantityUtils.parse('3'), 3);
    });

    test('refuse le texte vide ou invalide', () {
      expect(QuantityUtils.parse(''), isNull);
      expect(QuantityUtils.parse(null), isNull);
      expect(QuantityUtils.parse('abc'), isNull);
    });

    test('fromJson accepte entier, décimal et texte', () {
      expect(QuantityUtils.fromJson(3), 3.0);
      expect(QuantityUtils.fromJson(2.5), 2.5);
      expect(QuantityUtils.fromJson('1,5'), 1.5);
      expect(QuantityUtils.fromJson(null), 0.0);
    });
  });

  group('saisie', () {
    final f = QuantityInputFormatter();
    TextEditingValue ancien(String t) => TextEditingValue(text: t);

    String apres(String avant, String nouveau) => f.formatEditUpdate(ancien(avant), ancien(nouveau)).text;

    test('accepte chiffres, virgule ou point et 3 décimales', () {
      expect(apres('', '2'), '2');
      expect(apres('2', '2,'), '2,');
      expect(apres('2,', '2,5'), '2,5');
      expect(apres('2', '2.5'), '2.5');
      expect(apres('2,12', '2,123'), '2,123');
    });

    test('refuse une 4e décimale, deux séparateurs et les lettres', () {
      expect(apres('2,123', '2,1234'), '2,123');
      expect(apres('2,5', '2,5,1'), '2,5');
      expect(apres('2', '2a'), '2');
      expect(apres('2', '-2'), '2');
    });

    test('le signe moins n\'est accepté que si demandé (ajustement de stock)', () {
      final avecSigne = QuantityInputFormatter(allowNegative: true);
      expect(avecSigne.formatEditUpdate(ancien(''), ancien('-2,5')).text, '-2,5');
    });
  });
}
