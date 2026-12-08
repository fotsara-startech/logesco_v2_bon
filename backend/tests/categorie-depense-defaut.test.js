const test = require('node:test');
const assert = require('node:assert');
const { assurerCategoriesParDefaut, CATEGORIE_DEPENSE_DEFAUT, CATEGORIE_PAIEMENT_FOURNISSEUR } = require('../src/utils/default-categories');

/** Faux client Prisma : une table movementCategory en mémoire */
function fauxPrisma(lignes = []) {
  const table = [...lignes];
  return {
    table,
    movementCategory: {
      count: async () => table.length,
      findUnique: async ({ where }) => table.find((c) => c.nom === where.nom) || null,
      create: async ({ data }) => { const l = { id: table.length + 1, ...data }; table.push(l); return l; },
      upsert: async ({ where, create }) => {
        const existante = table.find((c) => c.nom === where.nom);
        if (existante) return existante;
        const ligne = { id: table.length + 1, ...create };
        table.push(ligne);
        return ligne;
      },
    },
  };
}

test('première installation : « Dépenses générales » ET « Paiement Fournisseur » sont créées', async () => {
  const prisma = fauxPrisma();
  assert.deepStrictEqual(await assurerCategoriesParDefaut(prisma), { depenseGenerale: true, paiementFournisseur: true });
  assert.deepStrictEqual(prisma.table.map((c) => c.nom).sort(), ['depenses_generales', 'paiement_fournisseur']);
  const d = prisma.table.find((c) => c.nom === 'depenses_generales');
  assert.strictEqual(d.displayName, 'Dépenses générales');
  assert.ok(d.isDefault && d.isActive);
  const f = prisma.table.find((c) => c.nom === 'paiement_fournisseur');
  assert.strictEqual(f.displayName, 'Paiement Fournisseur');
  assert.ok(f.isDefault && f.isActive);
});

test('un second démarrage ne crée rien de plus', async () => {
  const prisma = fauxPrisma();
  await assurerCategoriesParDefaut(prisma);
  assert.deepStrictEqual(await assurerCategoriesParDefaut(prisma), { depenseGenerale: false, paiementFournisseur: false });
  assert.strictEqual(prisma.table.length, 2);
});

test('une installation qui a ses propres catégories ne reçoit pas « Dépenses générales » mais reçoit « Paiement Fournisseur »', async () => {
  const prisma = fauxPrisma([{ id: 7, nom: 'loyer', displayName: 'Loyer', isDefault: false }]);
  assert.deepStrictEqual(await assurerCategoriesParDefaut(prisma), { depenseGenerale: false, paiementFournisseur: true });
  assert.deepStrictEqual(prisma.table.map((c) => c.nom).sort(), ['loyer', 'paiement_fournisseur']);
});

test('une catégorie « Paiement Fournisseur » système existante n\'est pas dupliquée', async () => {
  const prisma = fauxPrisma([{ id: 3, nom: 'paiement_fournisseur', displayName: 'Paiement Fournisseur', isDefault: true }]);
  assert.deepStrictEqual(await assurerCategoriesParDefaut(prisma), { depenseGenerale: false, paiementFournisseur: false });
  assert.strictEqual(prisma.table.length, 1);
});

test('les définitions sont des catégories par défaut, actives, avec un nom technique stable', () => {
  for (const c of [CATEGORIE_DEPENSE_DEFAUT, CATEGORIE_PAIEMENT_FOURNISSEUR]) {
    assert.strictEqual(c.isDefault, true);
    assert.strictEqual(c.isActive, true);
    assert.match(c.nom, /^[a-z_]+$/);
  }
  assert.strictEqual(CATEGORIE_PAIEMENT_FOURNISSEUR.nom, 'paiement_fournisseur');
});

test('une catégorie « paiement_fournisseur » créée par un règlement (non protégée) est adoptée comme catégorie système', async () => {
  const prisma = fauxPrisma([{ id: 3, nom: 'paiement_fournisseur', displayName: 'Paiement Fournisseur', isDefault: false }]);
  prisma.movementCategory.update = async ({ where, data }) => Object.assign(prisma.table.find((c) => c.id === where.id), data);
  const r = await assurerCategoriesParDefaut(prisma);
  assert.strictEqual(r.paiementFournisseurAdoptee, true);
  assert.strictEqual(prisma.table[0].isDefault, true);
  assert.strictEqual(prisma.table.length, 1);
});
