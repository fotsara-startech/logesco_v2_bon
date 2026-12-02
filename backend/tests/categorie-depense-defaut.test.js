const test = require('node:test');
const assert = require('node:assert');
const { assurerCategorieDepenseParDefaut, CATEGORIE_DEPENSE_DEFAUT } = require('../src/utils/default-categories');

/** Faux client Prisma : une table movementCategory en mémoire */
function fauxPrisma(lignes = []) {
  const table = [...lignes];
  return {
    table,
    movementCategory: {
      count: async () => table.length,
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

test('première installation : la catégorie par défaut est créée', async () => {
  const prisma = fauxPrisma();
  assert.strictEqual(await assurerCategorieDepenseParDefaut(prisma), true);
  assert.strictEqual(prisma.table.length, 1);
  const c = prisma.table[0];
  assert.strictEqual(c.nom, 'depenses_generales');
  assert.strictEqual(c.displayName, 'Dépenses générales');
  assert.strictEqual(c.isDefault, true);
  assert.strictEqual(c.isActive, true);
});

test('un second démarrage ne crée rien de plus', async () => {
  const prisma = fauxPrisma();
  await assurerCategorieDepenseParDefaut(prisma);
  assert.strictEqual(await assurerCategorieDepenseParDefaut(prisma), false);
  assert.strictEqual(prisma.table.length, 1);
});

test('une installation qui a déjà ses propres catégories n\'en reçoit pas', async () => {
  const prisma = fauxPrisma([{ id: 7, nom: 'loyer', displayName: 'Loyer', isDefault: false }]);
  assert.strictEqual(await assurerCategorieDepenseParDefaut(prisma), false);
  assert.strictEqual(prisma.table.length, 1);
});

test('la définition est une catégorie par défaut, active, avec un nom technique stable', () => {
  assert.strictEqual(CATEGORIE_DEPENSE_DEFAUT.isDefault, true);
  assert.strictEqual(CATEGORIE_DEPENSE_DEFAUT.isActive, true);
  assert.match(CATEGORIE_DEPENSE_DEFAUT.nom, /^[a-z_]+$/);
});
