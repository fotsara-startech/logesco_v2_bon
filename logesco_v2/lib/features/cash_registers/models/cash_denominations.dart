/// Coupures du FCFA pour la fiche de comptage d'argent d'une session de caisse.
/// Le code (`B10000`, `P100`…) est celui du serveur : B = billet, P = pièce, suivi de la valeur.
class CashDenomination {
  final String code;
  final bool billet;
  final int valeur;

  const CashDenomination(this.code, this.billet, this.valeur);
}

const List<CashDenomination> kCoupures = [
  CashDenomination('B10000', true, 10000),
  CashDenomination('B5000', true, 5000),
  CashDenomination('B2000', true, 2000),
  CashDenomination('B1000', true, 1000),
  CashDenomination('B500', true, 500),
  CashDenomination('P500', false, 500),
  CashDenomination('P250', false, 250),
  CashDenomination('P200', false, 200),
  CashDenomination('P100', false, 100),
  CashDenomination('P50', false, 50),
  CashDenomination('P25', false, 25),
  CashDenomination('P10', false, 10),
  CashDenomination('P5', false, 5),
  CashDenomination('P1', false, 1),
];

/// Total d'un comptage { code : quantité }
int totalComptage(Map<String, int> comptage) {
  var total = 0;
  for (final c in kCoupures) {
    total += c.valeur * (comptage[c.code] ?? 0);
  }
  return total;
}
