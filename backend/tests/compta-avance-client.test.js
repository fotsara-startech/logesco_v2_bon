/**
 * Avance d'un client : le dépôt n'est PAS un produit (dette envers le client, compte 4191) ; l'achat payé avec cette avance
 * EST un produit (chiffre d'affaires, compte 701) même si aucun argent n'entre en caisse à ce moment-là.
 * Exécution : node --test tests/compta-avance-client.test.js
 */
const test = require('node:test');
const assert = require('node:assert');
const installation = require('../src/utils/installation');
const referentiel = require('../src/compta/referentiel');
const { ComptaService } = require('../src/compta/compta-service');
const { MoteurAuto } = require('../src/compta/moteur-auto');

const { prisma, nettoyer } = require('./helpers/base-compta').creerBaseSync('avance');
const service = new ComptaService(prisma, null);
const moteur = new MoteurAuto(prisma, service);

let client; let compte;

/** Solde net (débit − crédit) d'un compte sur les écritures validées */
async function net(numero, { sourceType, sourceId } = {}) {
  const c = await prisma.comptaCompte.findUnique({ where: { numero } });
  const lignes = await prisma.comptaLigne.findMany({
    where: { compteId: c.id, ecriture: { statut: { in: ['validee', 'contrepassee'] }, ...(sourceType ? { sourceType } : {}), ...(sourceId ? { sourceId } : {}) } },
  });
  return lignes.reduce((s, l) => s + l.debit - l.credit, 0);
}

test.before(async () => {
  await referentiel.ensureReferentiel(prisma);
  installation.setInstallationId(null);
  const utilisateur = await prisma.utilisateur.create({ data: { nomUtilisateur: 'caissier', motDePasseHash: 'x' } });
  const caisse = await prisma.cashRegister.create({ data: { nom: 'Caisse 1', soldeActuel: 0 } });
  await prisma.cashSession.create({ data: { caisseId: caisse.id, utilisateurId: utilisateur.id, soldeOuverture: 0 } });
  client = await prisma.client.create({ data: { nom: 'Mballa' } });
  compte = await prisma.compteClient.create({ data: { clientId: client.id, soldeActuel: 0 } });
});

test.after(async () => { await nettoyer(); });

test('dépôt de 10 000 puis achat de 6 000 payé avec l\'avance : le chiffre d\'affaires est bien constaté', async () => {
  // Ouverture de comptabilité (caisse 0) : sans elle, le moteur ne génère rien
  await service.enregistrerOuverture({ dateOuverture: '2027-01-01', soldes: [{ compteNumero: '571', debit: 1 }, { compteNumero: '101', credit: 1 }] });

  const depot = await prisma.transactionCompte.create({ data: {
    typeCompte: 'client', compteId: compte.id, typeTransaction: 'depot', typeTransactionDetail: 'depot_avance',
    montant: 10000, soldeApres: 10000, dateTransaction: new Date('2027-06-02T10:00:00Z'), referenceType: 'depot',
  } });
  const achat = await prisma.vente.create({ data: {
    numeroVente: 'V-AVANCE', clientId: client.id, sousTotal: 6000, montantRemise: 0, montantTva: 0, montantTotal: 6000,
    montantPaye: 6000, montantRestant: 0, avanceUtilisee: 6000, statut: 'terminee', modePaiement: 'comptant',
    dateVente: new Date('2027-06-03T10:00:00Z'),
  } });
  await prisma.compteClient.update({ where: { id: compte.id }, data: { soldeActuel: 4000 } });

  await moteur.generer({ force: true });

  // Le dépôt : de l'argent en caisse, MAIS une dette envers le client, pas un produit
  assert.strictEqual(await net('571', { sourceType: 'depot_client', sourceId: depot.id }), 10000);
  assert.strictEqual(await net('4191', { sourceType: 'depot_client', sourceId: depot.id }), -10000);
  assert.strictEqual(await net('701', { sourceType: 'depot_client', sourceId: depot.id }), 0, 'un dépôt n\'est pas un chiffre d\'affaires');

  // L'achat : produit de 6 000 constaté, sans nouvelle entrée de caisse, en consommant l'avance
  assert.strictEqual(await net('701', { sourceType: 'vente', sourceId: achat.id }), -6000, 'chiffre d\'affaires de 6 000');
  assert.strictEqual(await net('571', { sourceType: 'vente', sourceId: achat.id }), 0, 'aucun encaissement pour cette vente');
  assert.strictEqual(await net('4191', { sourceType: 'vente', sourceId: achat.id }), 6000, 'l\'avance du client est consommée');
  assert.strictEqual(await net('411', { sourceType: 'vente', sourceId: achat.id }), 0, 'rien n\'est dû par le client');

  // Bilan : caisse 10 000, reste dû au client 4 000, produit 6 000
  assert.strictEqual(await net('571'), 10001, 'caisse : 1 FCFA d ouverture + 10 000 déposés');
  assert.strictEqual(await net('4191'), -4000);
  assert.strictEqual(await net('701'), -6000);
});

test('achat de 9 000 avec 4 000 d\'avance restante et 5 000 en espèces : produit de 9 000, 5 000 en caisse', async () => {
  const achat = await prisma.vente.create({ data: {
    numeroVente: 'V-MIXTE', clientId: client.id, sousTotal: 9000, montantRemise: 0, montantTva: 0, montantTotal: 9000,
    montantPaye: 9000, montantRestant: 0, avanceUtilisee: 4000, statut: 'terminee', modePaiement: 'comptant',
    dateVente: new Date('2027-06-04T10:00:00Z'),
  } });
  await moteur.generer({ force: true });
  assert.strictEqual(await net('701', { sourceType: 'vente', sourceId: achat.id }), -9000);
  assert.strictEqual(await net('571', { sourceType: 'vente', sourceId: achat.id }), 5000);
  assert.strictEqual(await net('4191', { sourceType: 'vente', sourceId: achat.id }), 4000);
  assert.strictEqual(await net('4191'), 0, 'l\'avance est entièrement consommée');
  assert.strictEqual(await net('701'), -15000, 'chiffre d\'affaires cumulé : 6 000 + 9 000');
});
