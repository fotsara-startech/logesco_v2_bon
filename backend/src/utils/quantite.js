/**
 * Quantités décimales (0,5 ; 2,5 ; 1,25 …).
 *
 * Les flottants dérivent (0.3 - 0.1 = 0.19999999999999998) : toute quantité écrite en base est arrondie à
 * 3 décimales, et les comparaisons de stock tolèrent un écart infime.
 */
const DECIMALES = 3;
const FACTEUR = 10 ** DECIMALES;
const TOLERANCE = 1e-9;

/** Arrondit une quantité à 3 décimales (nombre, jamais NaN : 0 par défaut) */
function arrondirQte(valeur) {
  const n = Number(valeur);
  if (!Number.isFinite(n)) return 0;
  return Math.round(n * FACTEUR) / FACTEUR;
}

/** Le stock disponible couvre la quantité demandée (tolérance aux dérives de flottants) */
function stockSuffisant(disponible, demande) {
  return Number(disponible || 0) + TOLERANCE >= Number(demande || 0);
}

/**
 * Montant d'une ligne = quantité × prix unitaire. Une quantité entière donne le produit exact (comportement
 * inchangé) ; une quantité décimale est arrondie au FCFA (la comptabilité n'accepte que des montants entiers).
 */
function montantLigne(quantite, prixUnitaire) {
  const brut = Number(quantite) * Number(prixUnitaire);
  return Number.isInteger(Number(quantite)) ? brut : Math.round(brut);
}

module.exports = { arrondirQte, stockSuffisant, montantLigne, DECIMALES };
