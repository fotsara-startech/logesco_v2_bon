const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const { validerComptage, metadataAvecComptage, construireRapport, COUPURES } = require('../src/services/cash-session-report');
const { createCashSessionsRouter } = require('../src/routes/cash-sessions');

test('comptage : le total est la somme valeur × quantité, les quantités nulles sont ignorées', () => {
  const r = validerComptage({ B10000: 3, B5000: 2, P100: 12, P50: 0 }, 41200);
  assert.deepStrictEqual(r.comptage, { B10000: 3, B5000: 2, P100: 12 });
  assert.strictEqual(r.total, 30000 + 10000 + 1200);
});

test('comptage : absent ou vide = aucun comptage', () => {
  assert.strictEqual(validerComptage(undefined, 100), null);
  assert.strictEqual(validerComptage(null, 100), null);
  assert.strictEqual(validerComptage({}, 100), null);
  assert.strictEqual(validerComptage({ B500: 0 }, 100), null);
});

test('comptage : refusé si coupure inconnue, quantité invalide ou total différent du solde déclaré', () => {
  assert.throws(() => validerComptage({ B7000: 1 }, 7000), /inconnue/);
  assert.throws(() => validerComptage({ B500: -1 }, 0), /invalide/);
  assert.throws(() => validerComptage({ B500: 1.5 }, 750), /invalide/);
  assert.throws(() => validerComptage({ B500: 'x' }, 0), /invalide/);
  assert.throws(() => validerComptage([1, 2], 3), /invalide/);
  assert.throws(() => validerComptage({ B10000: 1 }, 9000), /ne correspond pas/);
});

test('métadonnées : le comptage s\'ajoute sans effacer l\'existant ; métadonnées illisibles : on repart de zéro', () => {
  const m = JSON.parse(metadataAvecComptage(JSON.stringify({ note: 'x' }), { comptage: { B500: 2 }, total: 1000 }));
  assert.deepStrictEqual(m, { note: 'x', comptage: { B500: 2 }, comptageTotal: 1000 });
  assert.deepStrictEqual(JSON.parse(metadataAvecComptage('pas du json', { comptage: { P1: 5 }, total: 5 })), { comptage: { P1: 5 }, comptageTotal: 5 });
  assert.deepStrictEqual(JSON.parse(metadataAvecComptage(null, { comptage: { P1: 5 }, total: 5 })), { comptage: { P1: 5 }, comptageTotal: 5 });
});

test('coupures du FCFA : valeurs uniques, billets avant pièces', () => {
  assert.strictEqual(new Set(COUPURES.map((c) => c.code)).size, COUPURES.length);
  assert.strictEqual(COUPURES[0].valeur, 10000);
  assert.ok(COUPURES.filter((c) => c.type === 'billet').every((c) => c.valeur >= 500));
});

/** Faux Prisma d'une session fermée avec ventes (dont une payée par l'avance et une annulée), mouvements et dépenses */
function fauxPrisma({ role = { isAdmin: true }, proprietaire = 1 } = {}) {
  const session = {
    id: 7, caisseId: 1, utilisateurId: proprietaire, boutiqueId: 1, soldeOuverture: 5000, soldeFermeture: 30500, soldeAttendu: 30000, ecart: 500,
    dateOuverture: new Date('2027-03-01T08:00:00Z'), dateFermeture: new Date('2027-03-01T18:00:00Z'), isActive: false,
    metadata: JSON.stringify({ comptage: { B10000: 3, B500: 1 }, comptageTotal: 30500 }),
    caisse: { nom: 'Caisse 1' }, utilisateur: { nomUtilisateur: 'awa' }, boutique: { id: 1, nom: 'Principale' },
  };
  const ventes = [
    { numeroVente: 'V1', dateVente: new Date('2027-03-01T09:00:00Z'), statut: 'terminee', montantTotal: 20000, montantPaye: 20000, avanceUtilisee: 0, montantRestant: 0, client: { nom: 'Mballa', prenom: 'Paul' } },
    { numeroVente: 'V2', dateVente: new Date('2027-03-01T10:00:00Z'), statut: 'terminee', montantTotal: 6000, montantPaye: 6000, avanceUtilisee: 6000, montantRestant: 0, client: null },
    { numeroVente: 'V3', dateVente: new Date('2027-03-01T11:00:00Z'), statut: 'annulee', montantTotal: 999, montantPaye: 999, avanceUtilisee: 0, montantRestant: 0, client: null },
    { numeroVente: 'V4', dateVente: new Date('2027-03-01T12:00:00Z'), statut: 'terminee', montantTotal: 4000, montantPaye: 1000, avanceUtilisee: 0, montantRestant: 3000, client: { nom: 'Kamga' } },
  ];
  const cash = [
    { type: 'ouverture_session', montant: 5000, dateCreation: new Date('2027-03-01T08:00:00Z') },
    { type: 'vente', montant: 20000, dateCreation: new Date('2027-03-01T09:00:00Z') },
    { type: 'vente', montant: 1000, dateCreation: new Date('2027-03-01T12:00:00Z') },
    { type: 'entree', montant: 3000, description: 'Paiement dette', dateCreation: new Date('2027-03-01T13:00:00Z') },
    { type: 'sortie', montant: 500, description: 'Sac', dateCreation: new Date('2027-03-01T14:00:00Z') },
    { type: 'fermeture_session', montant: 30500, dateCreation: new Date('2027-03-01T18:00:00Z') },
  ];
  return {
    cashSession: { findUnique: async ({ where }) => (where.id === 7 ? session : null) },
    vente: { findMany: async () => ventes },
    cashMovement: { findMany: async () => cash },
    financialMovement: { findMany: async () => [{ reference: 'M1', montant: 2000, description: 'Transport', date: new Date('2027-03-01T15:00:00Z'), categorie: { displayName: 'Transport' } }] },
    utilisateur: { findUnique: async () => ({ id: 2, role }) },
  };
}

test('rapport : récapitulatif, ventes (avance et espèces séparées), mouvements, dépenses et comptage', async () => {
  const r = await construireRapport(fauxPrisma(), 7);
  assert.strictEqual(r.session.caisse.nom, 'Caisse 1');
  assert.strictEqual(r.session.ecart, 500);
  assert.deepStrictEqual(r.resume, {
    nombreVentes: 3, ventesAnnulees: 1, ventesTotal: 30000, ventesAvance: 6000, ventesCredit: 3000,
    ventesEspeces: 21000, autresEntrees: 3000, sortiesCaisse: 500, depenses: 2000,
  });
  const v2 = r.ventes.find((v) => v.numeroVente === 'V2');
  assert.deepStrictEqual([v2.avanceUtilisee, v2.especes], [6000, 0], 'une vente payée par l\'avance n\'a pas d\'espèces');
  assert.strictEqual(r.ventes.find((v) => v.numeroVente === 'V1').client, 'Paul Mballa');
  assert.deepStrictEqual(r.mouvements.map((m) => m.type), ['entree', 'sortie'], 'ni ouverture, ni fermeture, ni ventes');
  assert.strictEqual(r.depenses[0].categorie, 'Transport');
  assert.strictEqual(r.comptage.total, 30500);
  assert.deepStrictEqual(r.comptage.lignes.map((l) => [l.code, l.quantite, l.montant]), [['B10000', 3, 30000], ['B500', 1, 500]]);
});

test('rapport : session introuvable ou sans comptage', async () => {
  assert.strictEqual(await construireRapport(fauxPrisma(), 99), null);
  const prisma = fauxPrisma();
  const s = await prisma.cashSession.findUnique({ where: { id: 7 } });
  s.metadata = null;
  assert.strictEqual((await construireRapport(prisma, 7)).comptage, null);
});

async function appeler(prisma, chemin, userId = 2) {
  const app = express();
  const authService = { verifyAccessToken: () => ({ userId, nomUtilisateur: 'u', email: 'u@x' }) };
  app.use('/api/v1/cash-sessions', createCashSessionsRouter({ prisma, authService, syncService: null }));
  const serveur = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  try {
    const rep = await fetch(`http://127.0.0.1:${serveur.address().port}/api/v1/cash-sessions${chemin}`, { headers: { Authorization: 'Bearer x' } });
    return { status: rep.status, corps: await rep.json() };
  } finally { serveur.close(); }
}

test('route rapport : propriétaire et administrateur autorisés, autres refusés, session inconnue en 404', async () => {
  assert.strictEqual((await appeler(fauxPrisma({ role: { isAdmin: true } }), '/7/rapport')).status, 200, 'administrateur');
  assert.strictEqual((await appeler(fauxPrisma({ role: { isAdmin: false, privileges: '{}' }, proprietaire: 2 }), '/7/rapport')).status, 200, 'propriétaire');
  assert.strictEqual((await appeler(fauxPrisma({ role: { isAdmin: false, privileges: '{}' } }), '/7/rapport')).status, 403, 'autre caissier');
  assert.strictEqual((await appeler(fauxPrisma({ role: { isAdmin: false, privileges: JSON.stringify({ cash_registers: ['READ'] }) } }), '/7/rapport')).status, 200, 'rôle avec accès aux caisses');
  assert.strictEqual((await appeler(fauxPrisma(), '/99/rapport')).status, 404);
  assert.strictEqual((await appeler(fauxPrisma(), '/abc/rapport')).status, 400);
});

test('historique : un caissier ne voit que ses sessions, un administrateur voit celles de tous (filtrable par caissier)', async () => {
  const vus = [];
  const prisma = (role) => ({
    utilisateur: { findUnique: async () => ({ id: 2, role }) },
    cashSession: { findMany: async ({ where }) => { vus.push(where); return []; } },
    cashMovement: { aggregate: async () => ({ _sum: { montant: 0 } }) },
    financialMovement: { aggregate: async () => ({ _sum: { montant: 0 } }) },
  });
  await appeler(prisma({ isAdmin: false, privileges: '{}' }), '/history');
  await appeler(prisma({ isAdmin: true }), '/history');
  await appeler(prisma({ isAdmin: true }), '/history?userId=5');
  assert.deepStrictEqual(vus, [{ utilisateurId: 2 }, {}, { utilisateurId: 5 }]);
});
