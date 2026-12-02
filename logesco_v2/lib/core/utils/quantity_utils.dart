import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Quantités décimales (0,5 ; 2,5 ; 1,25 …) : lecture, saisie et affichage.
///
/// - Affichage : un entier s'affiche sans décimale ("3"), sinon au plus 3 décimales sans zéros inutiles
///   ("2,5"), avec la virgule en français et en espagnol et le point en anglais.
/// - Saisie : la virgule ET le point sont acceptés (clavier français comme clavier numérique), 3 décimales maximum.
/// - Calcul : les flottants dérivent (0.3 - 0.1 = 0.19999999999999998) ; [round] ramène à 3 décimales.
class QuantityUtils {
  /// Nombre maximal de décimales d'une quantité (le serveur arrondit de la même façon)
  static const int maxDecimals = 3;

  static bool get _virgule => (Get.locale?.languageCode ?? 'fr') != 'en';

  /// Arrondit à [maxDecimals] décimales
  static double round(num value) {
    final f = 1000.0;
    return (value.toDouble() * f).round() / f;
  }

  /// Texte d'une quantité : "3", "2,5", "0,125"
  static String format(num? quantity) {
    if (quantity == null) return '0';
    final v = round(quantity);
    if (v == v.truncateToDouble()) return v.toInt().toString();
    var s = v.toStringAsFixed(maxDecimals);
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    return _virgule ? s.replaceFirst('.', ',') : s;
  }

  /// Lit une quantité saisie ("2,5" ou "2.5") ; null si le texte n'est pas un nombre
  static double? parse(String? text) {
    if (text == null) return null;
    final t = text.trim().replaceAll(' ', '').replaceAll(',', '.');
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    if (v == null || v.isNaN || v.isInfinite) return null;
    return v;
  }

  /// Valeur JSON (entier ou décimal, parfois texte) → double
  static double fromJson(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return parse(value) ?? 0;
    return 0;
  }

  /// Même chose, nullable
  static double? fromJsonOrNull(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    if (value is String) return parse(value);
    return null;
  }

  /// Filtres de saisie d'un champ quantité : chiffres, une virgule ou un point, 3 décimales maximum
  /// ([allowNegative] : signe « - » accepté, pour un ajustement de stock)
  static List<TextInputFormatter> inputFormatters({bool allowNegative = false}) => [QuantityInputFormatter(allowNegative: allowNegative)];

  /// Clavier numérique avec séparateur décimal
  static TextInputType keyboardType({bool allowNegative = false}) => TextInputType.numberWithOptions(decimal: true, signed: allowNegative);
}

/// Texte d'une quantité (raccourci de [QuantityUtils.format])
String formatQty(num? quantity) => QuantityUtils.format(quantity);

/// N'accepte que des saisies de la forme `123`, `123,5`, `123.25` (3 décimales maximum)
class QuantityInputFormatter extends TextInputFormatter {
  final bool allowNegative;

  QuantityInputFormatter({this.allowNegative = false});

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final signe = allowNegative ? '-?' : '';
    final ok = RegExp('^$signe' r'\d*([.,]\d{0,' '${QuantityUtils.maxDecimals}' r'})?$').hasMatch(newValue.text);
    return ok ? newValue : oldValue;
  }
}
