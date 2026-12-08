/**
 * Catégories par défaut, créées à la première installation. Catégorie de dépense par défaut : l'utilisateur peut saisir une dépense tout de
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
 * Catégorie du règlement d'un fournisseur (voir routes/accounts.js). Catégorie SYSTÈME : l'application s'en sert pour
 * reconnaître ces mouvements (ils ne sont pas des charges : voir la rentabilité côté comptabilité). Créée d'avance pour
 * que le premier règlement n'ait rien à initialiser, et protégée (isDefault) contre le renommage et la suppression.
 */
const CATEGORIE_PAIEMENT_FOURNISSEUR = {
  nom: 'paiement_fournisseur',
  displayName: 'Paiement Fournisseur',
  color: '#EF4444',
  icon: 'store',
  isDefault: true,
  isActive: true,
};

/**
 * Crée les catégories par défaut manquantes :
 *  - « Dépenses générales » SEULEMENT si la base n'a aucune catégorie (une installation existante garde les siennes,
 *    une catégorie supprimée volontairement ne réapparaît pas) ;
 *  - « Paiement Fournisseur » toujours, si elle manque (l'application en dépend).
 * Sans effet quand tout existe déjà.
 *
 * @param {import('@prisma/client').PrismaClient} prisma
 * @returns {Promise<{depenseGenerale: boolean, paiementFournisseur: boolean, paiementFournisseurAdoptee?: boolean}>} ce qui vient d'être créé
 */
async function assurerCategoriesParDefaut(prisma) {
  const resultat = { depenseGenerale: false, paiementFournisseur: false };

  // Dans cet ordre : le comptage de la catégorie générale doit précéder la création de la catégorie système
  if ((await prisma.movementCategory.count()) === 0) {
    await prisma.movementCategory.upsert({
      where: { nom: CATEGORIE_DEPENSE_DEFAUT.nom },
      create: { ...CATEGORIE_DEPENSE_DEFAUT },
      update: {},
    });
    resultat.depenseGenerale = true;
  }

  const paiement = await prisma.movementCategory.findUnique({ where: { nom: CATEGORIE_PAIEMENT_FOURNISSEUR.nom } });
  if (!paiement) {
    await prisma.movementCategory.create({ data: { ...CATEGORIE_PAIEMENT_FOURNISSEUR } });
    resultat.paiementFournisseur = true;
  } else if (!paiement.isDefault) {
    // Catégorie du même nom technique déjà créée par l'application (au premier règlement d'un fournisseur) : elle devient
    // officiellement la catégorie système, avec sa protection, sans changer ses mouvements.
    await prisma.movementCategory.update({ where: { id: paiement.id }, data: { isDefault: true } });
    resultat.paiementFournisseurAdoptee = true;
  }

  return resultat;
}

module.exports = { CATEGORIE_DEPENSE_DEFAUT, CATEGORIE_PAIEMENT_FOURNISSEUR, assurerCategoriesParDefaut };
