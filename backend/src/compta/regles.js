/**
 * Règles d'imputation : valeurs par défaut (regles-imputation.json) et surcharges de l'utilisateur
 * (ComptaParametres.reglesImputation, JSON). Fonctions pures : la vérification des comptes en base est faite par le service.
 */
const DEFAUTS = require('./regles-imputation.json');

const CLES_COMPTES = Object.keys(DEFAUTS.comptes);
const CLES_JOURNAUX = Object.keys(DEFAUTS.journaux);

const copie = (o) => JSON.parse(JSON.stringify(o));

/** Surcharge enregistrée (JSON) → objet ; une valeur illisible est ignorée */
function lireSurcharge(params) {
  if (!params || !params.reglesImputation) return {};
  try {
    const o = JSON.parse(params.reglesImputation);
    return o && typeof o === 'object' ? o : {};
  } catch {
    return {};
  }
}

/** Règles effectives : défauts + surcharge (les listes de mots-clés fournies remplacent celles par défaut) */
function fusionner(params) {
  const s = lireSurcharge(params);
  const r = copie(DEFAUTS);
  Object.assign(r.comptes, s.comptes || {});
  Object.assign(r.journaux, s.journaux || {});
  if (s.depenses) {
    if (s.depenses.compteParDefaut) r.depenses.compteParDefaut = s.depenses.compteParDefaut;
    if (s.depenses.parCategorie) r.depenses.parCategorie = { ...r.depenses.parCategorie, ...s.depenses.parCategorie };
    if (Array.isArray(s.depenses.motsCles)) r.depenses.motsCles = s.depenses.motsCles;
  }
  if (s.caisseManuelle) {
    for (const k of ['attenteEntree', 'attenteSortie']) if (s.caisseManuelle[k]) r.caisseManuelle[k] = s.caisseManuelle[k];
    if (Array.isArray(s.caisseManuelle.motsCles)) r.caisseManuelle.motsCles = s.caisseManuelle.motsCles;
  }
  if (s.ventes && typeof s.ventes.remisesEnRrr === 'boolean') r.ventes.remisesEnRrr = s.ventes.remisesEnRrr;
  return r;
}

const numeroValide = (n) => typeof n === 'string' && /^[1-8]\d{1,7}$/.test(n);

/**
 * Vérifie la forme d'une surcharge et la renvoie nettoyée, avec la liste des numéros de comptes à contrôler en base.
 * @returns {{ patch: object, comptes: string[], journaux: string[] }}
 * @throws {Error} message lisible
 */
function nettoyerSurcharge(patch) {
  if (!patch || typeof patch !== 'object') throw new Error('Règles invalides');
  const propre = {};
  const comptes = new Set();
  const journaux = new Set();

  if (patch.comptes !== undefined) {
    propre.comptes = {};
    for (const [cle, numero] of Object.entries(patch.comptes || {})) {
      if (!CLES_COMPTES.includes(cle)) throw new Error(`Règle de compte inconnue : ${cle}`);
      if (!numeroValide(String(numero))) throw new Error(`Numéro de compte invalide pour ${cle} : ${numero}`);
      propre.comptes[cle] = String(numero);
      comptes.add(String(numero));
    }
  }
  if (patch.journaux !== undefined) {
    propre.journaux = {};
    for (const [cle, code] of Object.entries(patch.journaux || {})) {
      if (!CLES_JOURNAUX.includes(cle)) throw new Error(`Journal inconnu : ${cle}`);
      propre.journaux[cle] = String(code);
      journaux.add(String(code));
    }
  }
  const motsCles = (liste, nom) => {
    if (!Array.isArray(liste)) throw new Error(`${nom} : liste attendue`);
    return liste.map((x) => {
      if (!Array.isArray(x) || x.length !== 2 || !String(x[0]).trim() || !numeroValide(String(x[1]))) throw new Error(`${nom} : chaque ligne doit être [mot, numéro de compte]`);
      comptes.add(String(x[1]));
      return [String(x[0]).trim(), String(x[1])];
    });
  };
  if (patch.depenses !== undefined) {
    propre.depenses = {};
    const d = patch.depenses || {};
    if (d.compteParDefaut !== undefined) {
      if (!numeroValide(String(d.compteParDefaut))) throw new Error('Compte de dépense par défaut invalide');
      propre.depenses.compteParDefaut = String(d.compteParDefaut);
      comptes.add(String(d.compteParDefaut));
    }
    if (d.parCategorie !== undefined) {
      propre.depenses.parCategorie = {};
      for (const [nom, numero] of Object.entries(d.parCategorie || {})) {
        if (!numeroValide(String(numero))) throw new Error(`Compte invalide pour la catégorie ${nom}`);
        propre.depenses.parCategorie[nom] = String(numero);
        comptes.add(String(numero));
      }
    }
    if (d.motsCles !== undefined) propre.depenses.motsCles = motsCles(d.motsCles, 'Mots-clés des dépenses');
  }
  if (patch.caisseManuelle !== undefined) {
    propre.caisseManuelle = {};
    const c = patch.caisseManuelle || {};
    for (const k of ['attenteEntree', 'attenteSortie']) {
      if (c[k] === undefined) continue;
      if (!numeroValide(String(c[k]))) throw new Error(`Compte invalide pour ${k}`);
      propre.caisseManuelle[k] = String(c[k]);
      comptes.add(String(c[k]));
    }
    if (c.motsCles !== undefined) propre.caisseManuelle.motsCles = motsCles(c.motsCles, 'Mots-clés de la caisse');
  }
  if (patch.ventes !== undefined) {
    propre.ventes = {};
    if (patch.ventes && patch.ventes.remisesEnRrr !== undefined) propre.ventes.remisesEnRrr = Boolean(patch.ventes.remisesEnRrr);
  }
  return { patch: propre, comptes: [...comptes], journaux: [...journaux] };
}

/** Fusion de deux surcharges (la seconde l'emporte, section par section) */
function combinerSurcharges(ancienne, nouvelle) {
  const r = copie(ancienne || {});
  for (const [section, valeur] of Object.entries(nouvelle)) {
    r[section] = { ...(r[section] || {}), ...valeur };
  }
  return r;
}

module.exports = { DEFAUTS, CLES_COMPTES, fusionner, lireSurcharge, nettoyerSurcharge, combinerSurcharges };
