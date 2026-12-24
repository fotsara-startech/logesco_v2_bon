const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const { createAccountRouter } = require('../src/routes/accounts');

function fauxPrisma() {
  const ventes = [
    { id: 3, numeroVente: 'V3', dateVente: new Date('2027-03-03T10:00:00Z'), statut: 'terminee', modePaiement: 'credit', montantTotal: 9000, montantPaye: 4000, avanceUtilisee: 0, montantRestant: 5000, boutique: { nom: 'Principale' } },
    { id: 2, numeroVente: 'V2', dateVente: new Date('2027-03-02T10:00:00Z'), statut: 'terminee', modePaiement: 'comptant', montantTotal: 6000, montantPaye: 6000, avanceUtilisee: 6000, montantRestant: 0, boutique: null },
    { id: 1, numeroVente: 'V1', dateVente: new Date('2027-03-01T10:00:00Z'), statut: 'annulee', modePaiement: 'comptant', montantTotal: 999, montantPaye: 999, avanceUtilisee: 0, montantRestant: 0, boutique: null },
  ];
  const tx = [
    { id: 1, venteId: 2, typeTransaction: 'paiement', typeTransactionDetail: 'utilisation_avance', montant: 6000, dateTransaction: new Date('2027-03-02T10:00:00Z'), description: 'Avance utilisée' },
    { id: 2, venteId: 3, typeTransaction: 'paiement', typeTransactionDetail: 'paiement_comptant', montant: 4000, dateTransaction: new Date('2027-03-03T10:00:00Z'), description: 'Espèces' },
  ];
  return {
    vente: {
      count: async () => ventes.length,
      findMany: async ({ skip = 0, take = 50 }) => ventes.slice(skip, skip + take),
    },
    compteClient: { findUnique: async () => ({ soldeActuel: 4000 }) },
    transactionCompte: { findMany: async ({ where }) => tx.filter((t) => where.venteId.in.includes(t.venteId)) },
  };
}

async function appeler(chemin) {
  const app = express();
  const authService = { verifyAccessToken: () => ({ userId: 1, nomUtilisateur: 'u', email: 'u@x' }) };
  app.use('/api/v1/accounts', createAccountRouter({ prisma: fauxPrisma(), authService, syncService: null }));
  const serveur = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  try {
    const rep = await fetch(`http://127.0.0.1:${serveur.address().port}/api/v1/accounts${chemin}`, { headers: { Authorization: 'Bearer x' } });
    return { status: rep.status, corps: await rep.json() };
  } finally { serveur.close(); }
}

test('ventes du client : détail de règlement (avance, espèces, reste) et paiements rattachés', async () => {
  const r = await appeler('/customers/5/ventes');
  assert.strictEqual(r.status, 200);
  const [v3, v2] = r.corps.data;
  assert.strictEqual(v2.avanceUtilisee, 6000);
  assert.strictEqual(v2.especes, 0, 'payée entièrement avec l\'avance : aucun espèce');
  assert.strictEqual(v2.paiements[0].type, 'utilisation_avance');
  assert.strictEqual(v3.especes, 4000);
  assert.strictEqual(v3.montantRestant, 5000);
  assert.strictEqual(v3.boutique, 'Principale');
});

test('ventes du client : résumé sans les ventes annulées, solde du compte et pagination', async () => {
  const r = await appeler('/customers/5/ventes?limit=2');
  assert.deepStrictEqual(r.corps.resume, { montantTotal: 15000, avanceUtilisee: 6000, especes: 4000, montantRestant: 5000, soldeCompte: 4000 });
  assert.strictEqual(r.corps.data.length, 2);
  assert.strictEqual(r.corps.pagination.total, 3);
  assert.strictEqual(r.corps.pagination.hasNext, true);
  const p2 = await appeler('/customers/5/ventes?limit=2&page=2');
  assert.deepStrictEqual(p2.corps.data.map((v) => v.numeroVente), ['V1']);
  assert.strictEqual(p2.corps.pagination.hasNext, false);
});

test('ventes du client : identifiant invalide refusé', async () => {
  assert.strictEqual((await appeler('/customers/abc/ventes')).status, 400);
});
