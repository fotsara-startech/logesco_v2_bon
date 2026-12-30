/**
 * Unicite du nom des produits : deux articles ne peuvent pas porter le meme nom.
 *
 * La comparaison ignore la casse, les espaces en trop et les accents ("Café  Noir" = "cafe noir"),
 * pour qu'une simple faute de frappe n'ouvre pas la porte a un doublon.
 */
/** Forme de comparaison d'un nom : sans accents, sans majuscules, espaces simplifies */
function normaliserNom(nom) {
  return String(nom || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * Produit deja enregistre sous ce nom, ou null.
 * @param {object} prisma
 * @param {string} nom
 * @param {number|string} [exclureId] produit a ignorer (modification d'un produit existant)
 */
async function trouverProduitParNom(prisma, nom, exclureId) {
  const cible = normaliserNom(nom);
  if (!cible) return null;

  // Comparaison en JS pour couvrir accents et espaces multiples quel que soit le moteur (SQLite / PostgreSQL) :
  // seuls l'id et le nom sont lus, c'est leger meme avec des milliers d'articles.
  const where = {};
  if (exclureId !== undefined && exclureId !== null) where.id = { not: parseInt(exclureId) };
  const candidats = await prisma.produit.findMany({ where, select: { id: true, nom: true, reference: true } });
  return candidats.find((p) => normaliserNom(p.nom) === cible) || null;
}

module.exports = { normaliserNom, trouverProduitParNom };
