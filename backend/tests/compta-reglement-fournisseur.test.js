/**
 * Règlement d'un fournisseur : une SORTIE de trésorerie qui solde une dette (compte 401), jamais une charge.
 * Avant : le mouvement financier créé par le règlement était aussi écrit comme dépense (658) alors que le règlement
 * fournisseur l'était déjà : caisse créditée deux fois, charge fictive qui réduisait le résultat.
 * Exécution : node --test tests/compta-reglement-fournisseur.test.js
 */
const test = require('node:test');
const assert = require('node:assert');
const installation = require('../src/utils/installation');
const referentiel = require('../src/compta/referentiel');
const { ComptaService } = require('../src/compta/compta-service');
const { MoteurAuto, cibleDepense, estReglementFournisseurSysteme } = require('../src/compta/moteur-auto');

const { prisma, nettoyer } = require('./helpers/base-compta').creerBaseSync('reglfour');
const service = new ComptaService(prisma, null);
const moteur = new MoteurAuto(prisma, service);

let utilisateur; let caisse; let session; let fournisseur; let compteFour; let catSysteme; let catPerso;

async function net(numero) {
  const c = await prisma.comptaCompte.findUnique({ where: { numero } });
  const lignes = await prisma.comptaLigne.findMany({ where: { compteId: c.id, ecriture: { statut: { in: ['validee', 'contrepassee'] } } } });
  return lignes.reduce((s, l) => s + l.debit - l.credit, 0);
}

const mouvement = (reference, montant, categorieId, jour) => prisma.financialMovement.create({ data: {
  reference, sessionId: session.id, montant, categorieId, description: `Paiement ${reference}`, utilisateurId: utilisateur.id, date: new Date(`2027-03-${jour}T10:00:00Z`),
} });

test.before(async () => {
  await referentiel.ensureReferentiel(prisma);
  installation.setInstallationId(null);
  utilisateur = await prisma.utilisateur.create({ data: { nomUtilisateur: 'caissier', motDePasseHash: 'x' } });
  caisse = await prisma.cashRegister.create({ data: { nom: 'Caisse 1', soldeActuel: 0 } });
  session = await prisma.cashSession.create({ data: { caisseId: caisse.id, utilisateurId: utilisateur.id, soldeOuverture: 0 } });
  fournisseur = await prisma.fournisseur.create({ data: { nom: 'Fournisseur SA' } });
  compteFour = await prisma.compteFournisseur.create({ data: { fournisseurId: fournisseur.id, soldeActuel: 0 } });
  catSysteme = await prisma.movementCategory.create({ data: { nom: 'paiement_fournisseur', displayName: 'Paiement Fournisseur', isDefault: true } });
  catPerso = await prisma.movementCategory.create({ data: { nom: 'paiements_fournisseurs_perso', displayName: 'Mes paiements fournisseurs' } });
  await service.enregistrerOuverture({ dateOuverture: '2027-01-01', soldes: [{ compteNumero: '571', debit: 50000 }, { compteNumero: '101', credit: 50000 }] });
});

test.after(async () => { await nettoyer(); });

test('règlement fait depuis le compte du fournisseur : une seule sortie de caisse, dette soldée, aucune charge', async () => {
  // Exactement ce que crée routes/accounts.js : transaction du compte, mouvement de caisse couvert, mouvement financier PAY-FOUR-
  await prisma.transactionCompte.create({ data: { typeCompte: 'fournisseur', compteId: compteFour.id, typeTransaction: 'paiement', montant: 9000, soldeApres: -9000, dateTransaction: new Date('2027-03-01T10:00:00Z') } });
  await prisma.cashMovement.create({ data: { caisseId: caisse.id, sessionId: session.id, type: 'sortie', montant: 9000, description: 'Paiement fournisseur', dateCreation: new Date('2027-03-01T10:00:00Z'), metadata: JSON.stringify({ typeTransaction: 'paiement_fournisseur', fournisseurId: fournisseur.id }) } });
  await mouvement('PAY-FOUR-1700000000000-123', 9000, catSysteme.id, '01');

  const r = await moteur.generer({ force: true });
  assert.strictEqual(r.parType.reglement_fournisseur.ecritures, 1);
  assert.strictEqual(r.parType.depense.ecritures, 0, 'le mouvement financier du règlement n\'est pas une dépense');
  assert.strictEqual(await net('571'), 50000 - 9000, 'la caisse n\'est créditée qu\'une fois');
  assert.strictEqual(await net('401'), 9000, 'la dette fournisseur est soldée (débit)');
  assert.strictEqual(await net('658'), 0, 'aucune charge fictive');
});

test('mouvement saisi à la main dans la catégorie « Paiement Fournisseur » : débit 401 / crédit caisse, pas une charge', async () => {
  await mouvement('MOV-MANUEL-1', 4000, catSysteme.id, '02');
  await moteur.generer({ force: true });
  assert.strictEqual(await net('571'), 50000 - 9000 - 4000);
  assert.strictEqual(await net('401'), 9000 + 4000);
  assert.strictEqual(await net('658'), 0);
});

test('une catégorie personnelle reste une dépense (charge) tant qu\'elle n\'est pas fusionnée', async () => {
  await mouvement('MOV-PERSO-1', 2500, catPerso.id, '03');
  await moteur.generer({ force: true });
  assert.strictEqual(await net('658'), 2500);
  assert.strictEqual(await net('571'), 50000 - 9000 - 4000 - 2500);
});

test('cibleDepense : vide pour un règlement du système, annulé ou non ; normale sinon', () => {
  assert.ok(estReglementFournisseurSysteme({ reference: 'PAY-FOUR-1' }));
  assert.ok(!estReglementFournisseurSysteme({ reference: 'MOV-1' }));
  assert.deepStrictEqual(cibleDepense({ reference: 'PAY-FOUR-9', montant: 100, statut: 'actif' }, { nom: 'paiement_fournisseur' }), []);
  const normale = cibleDepense({ reference: 'MOV-2', montant: 100, statut: 'actif' }, { nom: 'loyer', displayName: 'Loyer' });
  assert.strictEqual(normale.reduce((s, l) => s + l.net, 0), 0, 'écriture équilibrée');
  assert.strictEqual(normale.length, 2);
});
