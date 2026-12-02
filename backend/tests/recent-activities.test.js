const test = require('node:test');
const assert = require('node:assert');
const { recupererActivitesRecentes, peutVoir } = require('../src/services/recent-activities');

const il_y_a = (minutes) => new Date(Date.now() - minutes * 60000);

/** Faux client Prisma : chaque modèle renvoie les lignes données (ou lève une erreur) */
function fauxPrisma(donnees = {}, enEchec = []) {
  const modele = (nom) => ({
    findMany: async () => {
      if (enEchec.includes(nom)) throw new Error(`table ${nom} indisponible`);
      return donnees[nom] || [];
    },
  });
  return new Proxy({}, { get: (_, nom) => modele(nom) });
}

const admin = { isAdmin: true, privileges: '{}' };

test('le fil mélange toutes les sources, de la plus récente à la plus ancienne', async () => {
  const prisma = fauxPrisma({
    vente: [{ id: 1, numeroVente: 'VTE-1', montantTotal: 11500, dateVente: il_y_a(10), statut: 'terminee', client: { nom: 'DUPONT', prenom: 'Jean' } }],
    produit: [{ id: 5, nom: 'Riz', prixUnitaire: 1500, dateCreation: il_y_a(60) }],
    financialMovement: [{ id: 9, montant: 15000, date: il_y_a(5), description: 'Loyer', categorie: { displayName: 'Loyer' } }],
  });
  const a = await recupererActivitesRecentes(prisma, { role: admin });
  assert.deepStrictEqual(a.map((x) => x.title), ['dashboard_activity_expense', 'dashboard_activity_sale', 'dashboard_activity_new_product']);
  assert.match(a[1].description, /VTE-1 · Jean DUPONT · 11 500 FCFA/);
});

test('une vente annulée produit deux entrées : la vente et son annulation', async () => {
  const prisma = fauxPrisma({ vente: [{ id: 2, numeroVente: 'VTE-2', montantTotal: 500, dateVente: il_y_a(60), dateModification: il_y_a(5), statut: 'annulee' }] });
  const a = await recupererActivitesRecentes(prisma, { role: admin });
  assert.deepStrictEqual(a.map((x) => x.title), ['dashboard_activity_sale_cancelled', 'dashboard_activity_sale']);
});

test('une table en échec n\'empêche pas les autres d\'apparaître', async () => {
  const prisma = fauxPrisma({ produit: [{ id: 1, nom: 'Sucre', prixUnitaire: 800, dateCreation: il_y_a(1) }] }, ['vente', 'client']);
  const a = await recupererActivitesRecentes(prisma, { role: admin });
  assert.strictEqual(a.length, 1);
  assert.strictEqual(a[0].title, 'dashboard_activity_new_product');
});

test('la limite est respectée et bornée', async () => {
  const produits = Array.from({ length: 50 }, (_, i) => ({ id: i, nom: `P${i}`, prixUnitaire: 1, dateCreation: il_y_a(i) }));
  const prisma = fauxPrisma({ produit: produits });
  assert.strictEqual((await recupererActivitesRecentes(prisma, { role: admin, limit: 7 })).length, 7);
  assert.strictEqual((await recupererActivitesRecentes(prisma, { role: admin, limit: 'abc' })).length, 30);
  assert.strictEqual((await recupererActivitesRecentes(prisma, { role: admin, limit: 99999 })).length, 50);
});

test('dépenses, caisses et utilisateurs sont réservés aux rôles qui y ont accès', async () => {
  const prisma = fauxPrisma({
    financialMovement: [{ id: 1, montant: 100, date: il_y_a(1), description: 'x', categorie: { displayName: 'Loyer' } }],
    cashSession: [{ id: 1, dateOuverture: il_y_a(2), soldeOuverture: 1, caisse: { nom: 'C' }, utilisateur: { nomUtilisateur: 'u' } }],
    utilisateur: [{ id: 1, nomUtilisateur: 'bob', dateCreation: il_y_a(3), role: null }],
    produit: [{ id: 1, nom: 'Riz', prixUnitaire: 1, dateCreation: il_y_a(4) }],
  });
  const vendeur = { isAdmin: false, privileges: JSON.stringify({ sales: { view: true } }) };
  const titres = (await recupererActivitesRecentes(prisma, { role: vendeur })).map((x) => x.title);
  assert.deepStrictEqual(titres, ['dashboard_activity_new_product']);
  const comptable = { isAdmin: false, privileges: JSON.stringify({ financial_movements: ['READ'] }) };
  assert.ok((await recupererActivitesRecentes(prisma, { role: comptable })).some((x) => x.title === 'dashboard_activity_expense'));
  assert.strictEqual((await recupererActivitesRecentes(prisma, { role: null })).length, 1, 'sans rôle connu : seulement le non sensible');
});

test('peutVoir : administrateur, formats de privilèges et privilèges illisibles', () => {
  assert.ok(peutVoir({ isAdmin: true }, ['users']));
  assert.ok(peutVoir({ privileges: { users: { view: true } } }, ['users']));
  assert.ok(peutVoir({ privileges: JSON.stringify({ users: ['READ', 'UPDATE'] }) }, ['roles', 'users']));
  assert.ok(!peutVoir({ privileges: JSON.stringify({ users: { view: false } }) }, ['users']));
  assert.ok(!peutVoir({ privileges: '{pas du json' }, ['users']));
  assert.ok(!peutVoir(null, ['users']));
});
