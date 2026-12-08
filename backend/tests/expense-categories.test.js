const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const { createExpenseCategoriesRouter } = require('../src/routes/expense-categories');

/** Faux Prisma en mémoire : catégories, mouvements, utilisateurs */
function creer({ admin = true } = {}) {
  const categories = [
    { id: 1, nom: 'paiement_fournisseur', displayName: 'Paiement Fournisseur', color: '#EF4444', isDefault: true, isActive: true },
    { id: 2, nom: 'Paiement fournisseur (perso)', displayName: 'Paiement fournisseur (perso)', color: '#2196F3', isDefault: false, isActive: true },
    { id: 3, nom: 'Loyer', displayName: 'Loyer', color: '#2196F3', isDefault: false, isActive: true },
    { id: 4, nom: 'Ancienne', displayName: 'Ancienne', color: '#2196F3', isDefault: false, isActive: false },
  ];
  const mouvements = [{ id: 10, categorieId: 2 }, { id: 11, categorieId: 2 }, { id: 12, categorieId: 3 }];
  const file = [];
  const trouver = (t, id) => t.find((x) => x.id === id) || null;
  const prisma = {
    utilisateur: { findUnique: async () => ({ id: 1, role: { isAdmin: admin } }) },
    movementCategory: {
      findUnique: async ({ where }) => trouver(categories, where.id),
      findFirst: async ({ where }) => categories.find((c) => c.nom === where.nom && (!where.id || c.id !== where.id.not)) || null,
      findMany: async () => categories,
      update: async ({ where, data }) => Object.assign(trouver(categories, where.id), data),
      delete: async ({ where }) => { categories.splice(categories.findIndex((c) => c.id === where.id), 1); },
    },
    financialMovement: {
      findMany: async ({ where }) => mouvements.filter((m) => m.categorieId === where.categorieId).map((m) => ({ id: m.id })),
      update: async ({ where, data }) => Object.assign(trouver(mouvements, where.id), data),
      count: async ({ where }) => mouvements.filter((m) => m.categorieId === where.categorieId).length,
    },
  };
  const syncService = { enqueue: async (table, op, ligne) => { file.push([table, op, ligne.id]); } };
  const authService = { verifyAccessToken: () => ({ userId: 1, nomUtilisateur: 'u', email: 'u@x' }) };
  const app = express();
  app.use(express.json());
  app.use('/api/v1/expense-categories', createExpenseCategoriesRouter({ prisma, authService, syncService }));
  return { app, categories, mouvements, file };
}

async function appeler(t, methode, chemin, corps) {
  const serveur = await new Promise((r) => { const s = t.app.listen(0, '127.0.0.1', () => r(s)); });
  try {
    const reponse = await fetch(`http://127.0.0.1:${serveur.address().port}/api/v1/expense-categories${chemin}`, {
      method: methode, headers: { Authorization: 'Bearer x', 'Content-Type': 'application/json' }, body: corps ? JSON.stringify(corps) : undefined,
    });
    return { status: reponse.status, corps: await reponse.json() };
  } finally { serveur.close(); }
}

test('fusion : les mouvements passent dans la catégorie cible, la source est désactivée, tout est synchronisé', async () => {
  const t = creer();
  const r = await appeler(t, 'POST', '/2/merge', { targetId: 1 });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.corps.data.deplaces, 2);
  assert.deepStrictEqual(t.mouvements.map((m) => m.categorieId), [1, 1, 3], 'les mouvements de l\'autre catégorie ne bougent pas');
  assert.strictEqual(t.categories[1].isActive, false);
  assert.deepStrictEqual(t.file, [['financial_movements', 'UPDATE', 10], ['financial_movements', 'UPDATE', 11], ['movement_categories', 'UPDATE', 2]]);
});

test('fusion refusée : non-administrateur, source système, cible désactivée, mêmes catégories', async () => {
  assert.strictEqual((await appeler(creer({ admin: false }), 'POST', '/2/merge', { targetId: 1 })).status, 403);
  assert.strictEqual((await appeler(creer(), 'POST', '/1/merge', { targetId: 3 })).status, 400);
  assert.strictEqual((await appeler(creer(), 'POST', '/2/merge', { targetId: 4 })).status, 400);
  assert.strictEqual((await appeler(creer(), 'POST', '/2/merge', { targetId: 2 })).status, 400);
  assert.strictEqual((await appeler(creer(), 'POST', '/2/merge', { targetId: 99 })).status, 404);
  const t = creer();
  await appeler(t, 'POST', '/2/merge', { targetId: 99 });
  assert.deepStrictEqual(t.mouvements.map((m) => m.categorieId), [2, 2, 3], 'rien n\'a bougé');
});

test('catégorie système : ni renommée, ni désactivée, ni supprimée ; sa couleur peut changer sans toucher à son nom technique', async () => {
  const t = creer();
  assert.strictEqual((await appeler(t, 'PUT', '/1', { nom: 'Autre nom', couleur: '#EF4444', estActif: true })).status, 400);
  assert.strictEqual((await appeler(t, 'PUT', '/1', { nom: 'Paiement Fournisseur', couleur: '#EF4444', estActif: false })).status, 400);
  assert.strictEqual((await appeler(t, 'DELETE', '/1')).status, 400);
  const r = await appeler(t, 'PUT', '/1', { nom: 'Paiement Fournisseur', couleur: '#00FF00', estActif: true });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(t.categories[0].color, '#00FF00');
  assert.strictEqual(t.categories[0].nom, 'paiement_fournisseur', 'le nom technique ne change jamais');
});

test('une catégorie ordinaire reste modifiable', async () => {
  const t = creer();
  const r = await appeler(t, 'PUT', '/3', { nom: 'Loyer boutique', couleur: '#111111', estActif: true });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(t.categories[2].displayName, 'Loyer boutique');
});
