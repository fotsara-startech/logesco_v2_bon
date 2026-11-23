/**
 * Règles d'imputation modifiables, remises en 709, frais d'approche, file persistante des erreurs, liquidation de TVA,
 * exports PDF et dossier comptable, sauvegarde avant clôture, contrôles enrichis.
 * Exécution : node --test tests/compta-lot6.test.js
 */
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const express = require('express');
const ExcelJS = require('exceljs');
const installation = require('../src/utils/installation');
const referentiel = require('../src/compta/referentiel');
const { ComptaService, ComptaError } = require('../src/compta/compta-service');
const { MoteurAuto, cibleVente, compteDepense } = require('../src/compta/moteur-auto');
const { EtatsService, enPdf } = require('../src/compta/etats');
const { ImmobilisationService } = require('../src/compta/immobilisations');
const { ClotureService } = require('../src/compta/cloture');
const { createComptaRouter } = require('../src/routes/compta');

const { prisma, nettoyer } = require('./helpers/base-compta').creerBaseSync('lot6');
const service = new ComptaService(prisma, null);
const moteur = new MoteurAuto(prisma, service);
const etats = new EtatsService(prisma, service, moteur);
const immos = new ImmobilisationService(prisma, service, moteur);
const cloture = new ClotureService(prisma, service, moteur, immos);

let serveur; let base; let client; let fournisseur;
const dossierTmp = fs.mkdtempSync(path.join(os.tmpdir(), 'compta-lot6-'));

const ecrire = (journalCode, dateEcriture, libelle, lignes) => service.creerEcriture({ journalCode, dateEcriture, libelle, lignes, valider: true });
const net = async (numero, ecriture = {}) => {
  const compte = await prisma.comptaCompte.findUnique({ where: { numero } });
  const lignes = await prisma.comptaLigne.findMany({ where: { compteId: compte.id, ecriture: { statut: { in: ['validee', 'contrepassee'] }, ...ecriture } } });
  return lignes.reduce((s, l) => s + l.debit - l.credit, 0);
};
const vente = (extra = {}) => ({
  numeroVente: `V-${Math.random().toString(36).slice(2, 8)}`, sousTotal: 10000, montantRemise: 0, montantTva: 1925, montantTotal: 11925,
  montantPaye: 11925, montantRestant: 0, avanceUtilisee: 0, statut: 'terminee', modePaiement: 'comptant', dateVente: new Date('2027-03-10T10:00:00Z'), ...extra,
});

test.before(async () => {
  await referentiel.ensureReferentiel(prisma);
  installation.setInstallationId(null);
  client = await prisma.client.create({ data: { nom: 'Client' } });
  fournisseur = await prisma.fournisseur.create({ data: { nom: 'Fournisseur' } });
  await service.enregistrerOuverture({ dateOuverture: '2027-01-01', soldes: [{ compteNumero: '571', debit: 500000 }, { compteNumero: '101', credit: 500000 }] });
  const app = express();
  app.use(express.json());
  app.use('/compta', createComptaRouter({ authService: {}, prisma, comptaService: service, moteurAuto: moteur, etatsService: etats, immobilisationService: immos, clotureService: cloture }));
  await new Promise((ok) => { serveur = app.listen(0, '127.0.0.1', ok); });
  base = `http://127.0.0.1:${serveur.address().port}/compta`;
});

test.after(async () => {
  await new Promise((ok) => serveur.close(ok));
  await nettoyer();
  fs.rmSync(dossierTmp, { recursive: true, force: true });
});

const h = { Authorization: 'Bearer test-token', 'Content-Type': 'application/json' };

test('remise accordée : chiffre d\'affaires avant remise et compte 709', async () => {
  const v = { statut: 'terminee', montantTotal: 11925, montantTva: 1925, montantRemise: 1000, montantPaye: 11925, avanceUtilisee: 0 };
  const cible = cibleVente(v);
  const par = (n) => cible.find((l) => l.compteNumero === n).net;
  assert.strictEqual(par('701'), -11000);
  assert.strictEqual(par('709'), 1000);
  assert.strictEqual(cible.reduce((s, l) => s + l.net, 0), 0);
  const sans = cibleVente(v, { ...require('../src/compta/regles').DEFAUTS, ventes: { remisesEnRrr: false } });
  assert.strictEqual(sans.find((l) => l.compteNumero === '701').net, -10000);
  assert.ok(!sans.some((l) => l.compteNumero === '709'));

  await prisma.vente.create({ data: vente({ sousTotal: 11000, montantRemise: 1000 }) });
  await moteur.generer({ force: true });
  assert.strictEqual(await net('709'), 1000);
  const cr = await etats.compteDeResultat({});
  assert.strictEqual(cr.chiffreAffaires, 10000, 'ventes 11 000 − remises 1 000');
});

test('frais d\'approche : compte 611 reconnu quel que soit l\'apostrophe', () => {
  assert.strictEqual(compteDepense({ nom: 'x', displayName: "Frais d'approche" }), '611');
  assert.strictEqual(compteDepense({ nom: 'x', displayName: 'Frais d’approche' }), '611');
  assert.strictEqual(compteDepense({ nom: 'x', displayName: 'Transport sur achats' }), '611');
  assert.strictEqual(compteDepense({ nom: 'x', displayName: 'Transport du personnel' }), '61');
});

test('règles modifiables : contrôle des comptes, effet sur le moteur, réinitialisation', async () => {
  const avant = await service.getRegles();
  assert.strictEqual(avant.effectives.comptes.caisse, '571');
  assert.deepStrictEqual(avant.surcharges, {});
  await assert.rejects(service.updateRegles({ comptes: { caisse: '57999' } }), (e) => e.code === 'COMPTE_INTROUVABLE');
  await assert.rejects(service.updateRegles({ comptes: { inconnue: '571' } }), ComptaError);
  await assert.rejects(service.updateRegles({ depenses: { motsCles: [['seul']] } }), ComptaError);
  await assert.rejects(service.updateRegles({ journaux: { ventes: 'ZZ' } }), (e) => e.code === 'JOURNAL_INTROUVABLE');

  await service.creerCompte({ numero: '5711', libelle: 'Caisse principale' });
  const apres = await service.updateRegles({ comptes: { caisse: '5711' }, depenses: { parCategorie: { loyer: '622' } } });
  assert.strictEqual(apres.effectives.comptes.caisse, '5711');
  assert.strictEqual(apres.effectives.comptes.clients, '411', 'le reste ne change pas');

  const v = await prisma.vente.create({ data: vente({ dateVente: new Date('2027-03-11T10:00:00Z') }) });
  await moteur.generer({ force: true });
  assert.strictEqual(await net('5711', { sourceType: 'vente', sourceId: v.id }), 11925, 'la vente suivante utilise le nouveau compte de caisse');
  assert.strictEqual(await net('571', { sourceType: 'vente', sourceId: v.id }), 0);

  const retour = await service.reinitialiserRegles();
  assert.deepStrictEqual(retour.surcharges, {});
  assert.strictEqual(retour.effectives.comptes.caisse, '571');
  const audit = (await service.listerAudit({ action: 'regles.' })).lignes.map((l) => l.action);
  assert.ok(audit.includes('regles.modifiees') && audit.includes('regles.reinitialisees'));
});

test('erreurs de génération persistantes : consignées, comptées, résolues, ignorables', async () => {
  const v = await prisma.vente.create({ data: vente({ dateVente: new Date('2030-06-10T10:00:00Z') }) });
  const r1 = await moteur.generer({ force: true });
  assert.strictEqual(r1.erreurs.filter((e) => e.id === v.id).length, 1);
  let ouvertes = await moteur.listerErreurs();
  const e1 = ouvertes.find((e) => e.sourceType === 'vente' && e.sourceId === v.id);
  assert.ok(e1, 'erreur consignée');
  assert.strictEqual(e1.code, 'AUCUN_EXERCICE');
  assert.strictEqual(e1.occurrences, 1);

  await moteur.generer({ force: true });
  ouvertes = await moteur.listerErreurs();
  assert.strictEqual(ouvertes.find((e) => e.sourceId === v.id).occurrences, 2, 'la même erreur ne se duplique pas');
  assert.strictEqual((await moteur.controles()).erreursOuvertes >= 1, true);
  assert.strictEqual((await moteur.controles()).coherent, false);

  // L'exercice manquant est créé : la prochaine passe comptabilise la vente et clôt l'erreur
  await service.creerExercice({ libelle: 'Exercice 2030', dateDebut: '2030-01-01', dateFin: '2030-12-31' });
  await moteur.generer({ force: true });
  assert.strictEqual((await moteur.listerErreurs()).some((e) => e.sourceId === v.id), false);
  const resolue = (await moteur.listerErreurs({ statut: 'resolue' })).find((e) => e.sourceId === v.id);
  assert.ok(resolue);
  assert.strictEqual(await net('701', { sourceType: 'vente', sourceId: v.id }), -10000);

  const w = await prisma.vente.create({ data: vente({ dateVente: new Date('2040-02-01T10:00:00Z') }) });
  await moteur.generer({ force: true });
  const e = (await moteur.listerErreurs()).find((x) => x.sourceId === w.id);
  const ign = await moteur.ignorerErreur(e.id);
  assert.strictEqual(ign.statut, 'ignoree');
  assert.strictEqual((await moteur.listerErreurs()).some((x) => x.sourceId === w.id), false);
  await assert.rejects(moteur.ignorerErreur(999999), ComptaError);
  await prisma.vente.update({ where: { id: w.id }, data: { statut: 'annulee' } });
});

test('liquidation de TVA : écriture en opérations diverses, rejouable, report du crédit', async () => {
  await ecrire('VT', '2027-04-10', 'Vente avril', [{ compteNumero: '571', debit: 119250 }, { compteNumero: '701', credit: 100000 }, { compteNumero: '4431', credit: 19250 }]);
  await ecrire('AC', '2027-04-12', 'Achat avril', [
    { compteNumero: '601', debit: 40000 }, { compteNumero: '4452', debit: 7700 }, { compteNumero: '401', credit: 47700, tiersType: 'fournisseur', tiersId: fournisseur.id },
  ]);
  const avril = await etats.liquiderTva({ annee: 2027, mois: 4 });
  assert.strictEqual(avril.tvaDue, 11550);
  assert.strictEqual(avril.ecritureCreee, true);
  const e = await prisma.comptaEcriture.findFirst({ where: { sourceType: 'liquidation_tva' }, include: { journal: true, lignes: { include: { compte: true } } } });
  assert.strictEqual(e.journal.code, 'OD');
  assert.strictEqual(e.dateEcriture.toISOString().slice(0, 10), '2027-04-30');
  const ligne = (n) => e.lignes.filter((l) => l.compte.numero === n).reduce((s, l) => s + l.debit - l.credit, 0);
  assert.strictEqual(ligne('4431'), 19250);
  assert.strictEqual(ligne('4452'), -7700);
  assert.strictEqual(ligne('4441'), -11550, 'TVA à payer au crédit de 4441');
  assert.strictEqual((await etats.liquiderTva({ annee: 2027, mois: 4 })).ecritureCreee, false, 'rejouable sans doublon');

  // la liquidation (opérations diverses) ne fausse pas la déclaration du mois
  assert.strictEqual((await etats.declarationTva({ annee: 2027, mois: 4 })).tvaDue, 11550);

  // une nouvelle vente d'avril est reprise par une régularisation
  await ecrire('VT', '2027-04-20', 'Vente tardive', [{ compteNumero: '571', debit: 11925 }, { compteNumero: '701', credit: 10000 }, { compteNumero: '4431', credit: 1925 }]);
  const encore = await etats.liquiderTva({ annee: 2027, mois: 4 });
  assert.strictEqual(encore.tvaDue, 13475);
  assert.strictEqual(encore.ecritureCreee, true);
  assert.strictEqual(await net('4441', { sourceType: 'liquidation_tva' }), -13475);

  // mois avec crédit de TVA : 4441 au débit
  await ecrire('AC', '2027-05-05', 'Achat mai', [{ compteNumero: '601', debit: 25000 }, { compteNumero: '4452', debit: 5000 }, { compteNumero: '401', credit: 30000, tiersType: 'fournisseur', tiersId: fournisseur.id }]);
  const mai = await etats.liquiderTva({ annee: 2027, mois: 5 });
  assert.strictEqual(mai.tvaDue, 0);
  assert.strictEqual(mai.creditAReporter, 5000);
  assert.strictEqual(await net('4441', { sourceType: 'liquidation_tva', sourceId: 202705 }), 5000);
  await assert.rejects(etats.liquiderTva({ annee: 2027, mois: 13 }), ComptaError);
});

test('exports : PDF d\'un état et dossier comptable à plusieurs feuilles', async () => {
  const pdf = await enPdf({ titre: 'Test', sousTitre: 'Essai', colonnes: [{ cle: 'libelle', libelle: 'Libellé' }, { cle: 'montant', libelle: 'Montant', type: 'montant' }], lignes: Array.from({ length: 120 }, (_, i) => ({ libelle: `Ligne ${i} — é à ç`, montant: 1234567 + i, gras: i % 40 === 0 })) });
  assert.strictEqual(pdf.slice(0, 4).toString(), '%PDF');
  assert.ok(pdf.length > 1500);

  const reponse = await fetch(`${base}/etats/resultat?format=pdf`, { headers: h });
  assert.strictEqual(reponse.status, 200);
  assert.match(reponse.headers.get('content-type'), /application\/pdf/);
  assert.strictEqual(Buffer.from(await reponse.arrayBuffer()).slice(0, 4).toString(), '%PDF');

  const dossier = await fetch(`${base}/export/comptable`, { headers: h });
  assert.strictEqual(dossier.status, 200);
  assert.match(dossier.headers.get('content-disposition'), /dossier-comptable-\d{4}-\d{2}-\d{2}\.xlsx/);
  const classeur = new ExcelJS.Workbook();
  await classeur.xlsx.load(Buffer.from(await dossier.arrayBuffer()));
  const noms = classeur.worksheets.map((f) => f.name);
  for (const attendu of ['Journal des écritures', 'Balance générale', 'Compte de résultat', 'Bilan', 'Tableau des flux de trésorerie', 'TVA mensuelle', 'Balance âgée des clients', 'Balance âgée des fournisseurs', 'Immobilisations']) {
    assert.ok(noms.includes(attendu), `feuille « ${attendu} » absente (${noms.join(', ')})`);
  }
  const tva = classeur.getWorksheet('TVA mensuelle');
  assert.ok(tva.rowCount >= 5, 'un mois par ligne');
});

test('sauvegarde avant clôture : copie du fichier SQLite, message pour une base distante', async () => {
  const fichier = path.join(dossierTmp, 'logesco.db');
  fs.writeFileSync(fichier, 'contenu de la base');
  const c = new ClotureService(prisma, service, moteur, immos, { sauvegardeAuto: true, urlBase: `file:${fichier.replace(/\\/g, '/')}?timeout=60000`, dossierSauvegardes: path.join(dossierTmp, 'sauvegardes') });
  const s = await c.sauvegarder();
  assert.ok(fs.existsSync(s.fichier));
  assert.strictEqual(fs.readFileSync(s.fichier, 'utf8'), 'contenu de la base');
  assert.match(path.basename(s.fichier), /^avant-cloture-.*\.db$/);

  const distante = new ClotureService(prisma, service, moteur, immos, { urlBase: 'postgresql://u:p@hote/base' });
  const d = await distante.sauvegarder();
  assert.strictEqual(d.fichier, null);
  assert.match(d.message, /hébergeur/);
  await assert.rejects(new ClotureService(prisma, service, moteur, immos, { urlBase: `file:${path.join(dossierTmp, 'absent.db').replace(/\\/g, '/')}` }).sauvegarder(), (e) => e.code === 'SAUVEGARDE_IMPOSSIBLE');
});

test('contrôles de caisse : les ventes payées sans session sont chiffrées', async () => {
  await prisma.vente.create({ data: vente({ montantPaye: 5000, montantTotal: 5000, montantTva: 0, sousTotal: 5000, dateVente: new Date('2027-03-12T10:00:00Z'), sessionId: null }) });
  const k = await moteur.controles();
  assert.ok(k.caisse.ventesSansSession.nombre >= 1);
  assert.ok(k.caisse.ventesSansSession.montant >= 5000);
});

test('routes : règles, erreurs, liquidation de TVA', async () => {
  const regles = await (await fetch(`${base}/regles`, { headers: h })).json();
  assert.strictEqual(regles.data.effectives.comptes.tvaDue, '4441');
  const maj = await fetch(`${base}/regles`, { method: 'PUT', headers: h, body: JSON.stringify({ comptes: { caisse: '57999' } }) });
  assert.strictEqual(maj.status, 400);
  assert.strictEqual((await maj.json()).code, 'COMPTE_INTROUVABLE');
  const ok = await fetch(`${base}/regles`, { method: 'PUT', headers: h, body: JSON.stringify({ caisseManuelle: { motsCles: [['don', '758']] } }) });
  assert.strictEqual(ok.status, 200);
  assert.strictEqual((await (await fetch(`${base}/regles`, { method: 'DELETE', headers: h })).json()).data.surcharges && Object.keys((await (await fetch(`${base}/regles`, { headers: h })).json()).data.surcharges).length, 0);
  assert.strictEqual((await fetch(`${base}/erreurs`, { headers: h })).status, 200);
  const liq = await fetch(`${base}/etats/tva/liquider`, { method: 'POST', headers: h, body: JSON.stringify({ annee: 2027, mois: 4 }) });
  assert.strictEqual(liq.status, 201);
});
