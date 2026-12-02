const test = require('node:test');
const assert = require('node:assert');
const { arrondirQte, stockSuffisant, montantLigne } = require('../src/utils/quantite');
const { venteSchemas, stockSchemas } = require('../src/validation/schemas');

test('arrondirQte supprime la dérive des flottants', () => {
  assert.strictEqual(arrondirQte(0.3 - 0.1), 0.2);
  assert.strictEqual(arrondirQte(10 - 2.5 - 0.5 - 0.1 - 0.2), 6.7);
  assert.strictEqual(arrondirQte(0.12345), 0.123);
  assert.strictEqual(arrondirQte(undefined), 0);
});

test('stockSuffisant tolère un écart infime mais refuse un vrai manque', () => {
  assert.ok(stockSuffisant(0.19999999999999998, 0.2));
  assert.ok(stockSuffisant(2.5, 2.5));
  assert.ok(!stockSuffisant(2.4, 2.5));
});

test('montantLigne : exact pour une quantité entière, arrondi au FCFA sinon', () => {
  assert.strictEqual(montantLigne(3, 333), 999);
  assert.strictEqual(montantLigne(2.5, 1500), 3750);
  assert.strictEqual(montantLigne(0.5, 333), 167);
  assert.ok(Number.isInteger(montantLigne(1.5, 333)));
  assert.strictEqual(montantLigne(2, 12.5), 25); // prix décimal avec quantité entière : inchangé
});

const ligne = (quantite) => ({ produitId: 1, quantite, prixUnitaire: 1500, prixAffiche: 1500 });
const vente = (quantite) => ({ modePaiement: 'comptant', montantPaye: 0, details: [ligne(quantite)] });

test('la validation d\'une vente accepte 0,5 et 2,5, refuse 0 et arrondit à 3 décimales', () => {
  assert.strictEqual(venteSchemas.create.validate(vente(0.5)).error, undefined);
  assert.strictEqual(venteSchemas.create.validate(vente(2.5)).value.details[0].quantite, 2.5);
  assert.ok(venteSchemas.create.validate(vente(0)).error);
  assert.strictEqual(venteSchemas.create.validate(vente(0.1234)).value.details[0].quantite, 0.123);
});

test('un ajustement de stock peut être décimal et négatif', () => {
  assert.strictEqual(stockSchemas.ajustement.validate({ produitId: 1, changementQuantite: -0.5 }).error, undefined);
  assert.strictEqual(stockSchemas.ajustement.validate({ produitId: 1, changementQuantite: 2.25 }).error, undefined);
});
