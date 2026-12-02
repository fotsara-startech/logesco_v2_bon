/**
 * Catégorie de dépense par défaut, créée à la première installation : l'utilisateur peut saisir une dépense tout de
 * suite, sans avoir à créer de catégorie au préalable (dépenses = mouvements financiers rattachés à une catégorie).
 *
 * Marquée « par défaut » (isDefault) : elle ne peut être ni renommée ni supprimée, mais l'utilisateur reste libre
 * d'ajouter ses propres catégories.
 */
const CATEGORIE_DEPENSE_DEFAUT = {
  nom: 'depenses_generales',
  displayName: 'Dépenses générales',
  color: '#6B7280',
  icon: 'receipt',
  isDefault: true,
  isActive: true,
};

/**
 * Crée la catégorie par défaut SEULEMENT si la base n'a aucune catégorie : une installation existante garde ses
 * propres catégories, et une catégorie supprimée volontairement ne réapparaît pas. Sans effet à l'appel suivant.
 *
 * @param {import('@prisma/client').PrismaClient} prisma
 * @returns {Promise<boolean>} true si la catégorie vient d'être créée
 */
async function assurerCategorieDepenseParDefaut(prisma) {
  const existantes = await prisma.movementCategory.count();
  if (existantes > 0) return false;
  await prisma.movementCategory.upsert({
    where: { nom: CATEGORIE_DEPENSE_DEFAUT.nom },
    create: { ...CATEGORIE_DEPENSE_DEFAUT },
    update: {},
  });
  return true;
}

module.exports = { CATEGORIE_DEPENSE_DEFAUT, assurerCategorieDepenseParDefaut };
