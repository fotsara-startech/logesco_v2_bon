/**
 * Deux articles ne peuvent pas porter le même nom (casse, accents et espaces ignorés).
 * Exécution :  node --test tests/produit-nom-unique.test.js
 */
const test = require('node:test');
const assert = require('node:assert');
const { normaliserNom, trouverProduitParNom } = require('../src/services/produit-nom');

const catalogue = [
  { id: 1, nom: 'Café Noir', reference: 'P001' },
  { id: 2, nom: 'Ampoule LED 9W', reference: 'P002' },
];
const faux = { produit: { findMany: async ({ where }) => catalogue.filter((p) => !where.id || p.id !== where.id.not) } };

test('normalisation : casse, accents, espaces multiples', () => {
  assert.strictEqual(normaliserNom('  Café   NOIR '), 'cafe noir');
  assert.strictEqual(normaliserNom(null), '');
});

test('détecte un doublon malgré casse, accents et espaces', async () => {
  for (const nom of ['café noir', 'CAFE NOIR', ' Cafe  Noir ', 'Café Noir']) {
    const p = await trouverProduitParNom(faux, nom);
    assert.ok(p && p.id === 1, nom);
  }
});

test('un nom différent n\'est pas un doublon (même premier mot)', async () => {
  assert.strictEqual(await trouverProduitParNom(faux, 'Café Noir Bio'), null);
  assert.strictEqual(await trouverProduitParNom(faux, 'Ampoule LED 12W'), null);
  assert.strictEqual(await trouverProduitParNom(faux, '   '), null);
});

test('modification : le produit lui-même est exclu', async () => {
  assert.strictEqual(await trouverProduitParNom(faux, 'Café Noir', 1), null);
  assert.strictEqual((await trouverProduitParNom(faux, 'Café Noir', 2)).id, 1);
  assert.strictEqual((await trouverProduitParNom(faux, 'Café Noir', '2')).id, 1);
});
