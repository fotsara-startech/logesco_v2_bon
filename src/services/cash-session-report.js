/**
 * Sessions de caisse : fiche de comptage d'argent (billets et pièces comptés à la fermeture) et rapport imprimable.
 *
 * Le comptage est une table { "B10000": 3, "P100": 12, … } : « B » = billet, « P » = pièce, suivi de la valeur en FCFA. Il est
 * rangé dans les métadonnées de la session (colonne `metadata`), avec son total.
 */

/** Coupures du FCFA (billets puis pièces), de la plus grande à la plus petite */
const COUPURES = [
  { code: 'B10000', type: 'billet', valeur: 10000 },
  { code: 'B5000', type: 'billet', valeur: 5000 },
  { code: 'B2000', type: 'billet', valeur: 2000 },
  { code: 'B1000', type: 'billet', valeur: 1000 },
  { code: 'B500', type: 'billet', valeur: 500 },
  { code: 'P500', type: 'piece', valeur: 500 },
  { code: 'P250', type: 'piece', valeur: 250 },
  { code: 'P200', type: 'piece', valeur: 200 },
  { code: 'P100', type: 'piece', valeur: 100 },
  { code: 'P50', type: 'piece', valeur: 50 },
  { code: 'P25', type: 'piece', valeur: 25 },
  { code: 'P10', type: 'piece', valeur: 10 },
  { code: 'P5', type: 'piece', valeur: 5 },
  { code: 'P1', type: 'piece', valeur: 1 },
];
const VALEUR_PAR_CODE = new Map(COUPURES.map((c) => [c.code, c.valeur]));

/**
 * Valide un comptage reçu du client et en calcule le total.
 * @returns {{ comptage: Object<string, number>, total: number } | null} null si aucun comptage n'est fourni
 * @throws {Error} coupure inconnue, quantité invalide, ou total différent du solde déclaré
 */
function validerComptage(comptage, soldeFermeture) {
  if (comptage === undefined || comptage === null) return null;
  if (typeof comptage !== 'object' || Array.isArray(comptage)) throw new Error('Le comptage est invalide');

  const propre = {};
  let total = 0;
  for (const [code, quantite] of Object.entries(comptage)) {
    const valeur = VALEUR_PAR_CODE.get(code);
    if (valeur === undefined) throw new Error(`Coupure inconnue : ${code}`);
    if (!Number.isInteger(quantite) || quantite < 0 || quantite > 1000000) throw new Error(`Quantité invalide pour ${code}`);
    if (quantite === 0) continue;
    propre[code] = quantite;
    total += valeur * quantite;
  }
  if (Object.keys(propre).length === 0) return null; // comptage vide : comme s'il n'y en avait pas

  if (soldeFermeture !== undefined && Math.round(Number(soldeFermeture)) !== total) {
    throw new Error(`Le total du comptage (${total} FCFA) ne correspond pas au solde déclaré (${Math.round(Number(soldeFermeture))} FCFA)`);
  }
  return { comptage: propre, total };
}

/** Métadonnées de la session (JSON ou null) avec le comptage ajouté, sans perdre ce qui s'y trouvait déjà */
function metadataAvecComptage(metadataExistante, resultat) {
  let base = {};
  if (metadataExistante) {
    try { const m = JSON.parse(metadataExistante); if (m && typeof m === 'object' && !Array.isArray(m)) base = m; } catch (_) { /* illisible : repart de zéro */ }
  }
  return JSON.stringify({ ...base, comptage: resultat.comptage, comptageTotal: resultat.total });
}

function lireMetadata(metadata) {
  if (!metadata) return {};
  try { const m = JSON.parse(metadata); return m && typeof m === 'object' && !Array.isArray(m) ? m : {}; } catch (_) { return {}; }
}

const nombre = (v) => Number(v) || 0;
const nomClient = (c) => (c ? [c.prenom, c.nom].filter(Boolean).join(' ').trim() || c.nom || '' : '');

/**
 * Rapport complet d'une session : informations, récapitulatif, ventes, mouvements de caisse, dépenses, comptage.
 * @returns {Promise<object|null>} null si la session n'existe pas
 */
async function construireRapport(prisma, sessionId) {
  const session = await prisma.cashSession.findUnique({
    where: { id: Number(sessionId) },
    include: { caisse: true, utilisateur: true, boutique: true },
  });
  if (!session) return null;

  const [ventes, mouvementsCaisse, depenses] = await Promise.all([
    prisma.vente.findMany({
      where: { sessionId: session.id },
      orderBy: { dateVente: 'asc' },
      include: { client: { select: { nom: true, prenom: true } } },
    }),
    prisma.cashMovement.findMany({ where: { sessionId: session.id }, orderBy: { dateCreation: 'asc' } }),
    prisma.financialMovement.findMany({
      where: { sessionId: session.id, statut: { not: 'annule' } },
      orderBy: { date: 'asc' },
      include: { categorie: { select: { displayName: true } } },
    }),
  ]);

  const valides = ventes.filter((v) => v.statut !== 'annulee');
  const somme = (liste, champ) => liste.reduce((s, x) => s + nombre(x[champ]), 0);
  const parType = (type) => mouvementsCaisse.filter((m) => m.type === type);

  const meta = lireMetadata(session.metadata);
  const comptage = meta.comptage && typeof meta.comptage === 'object' ? meta.comptage : null;

  return {
    session: {
      id: session.id,
      caisse: { id: session.caisseId, nom: session.caisse?.nom || '' },
      utilisateur: { id: session.utilisateurId, nomUtilisateur: session.utilisateur?.nomUtilisateur || '' },
      boutique: session.boutique ? { id: session.boutique.id, nom: session.boutique.nom } : null,
      dateOuverture: session.dateOuverture,
      dateFermeture: session.dateFermeture,
      isActive: !!session.isActive,
      soldeOuverture: nombre(session.soldeOuverture),
      soldeFermeture: session.soldeFermeture == null ? null : nombre(session.soldeFermeture),
      soldeAttendu: session.soldeAttendu == null ? null : nombre(session.soldeAttendu),
      ecart: session.ecart == null ? null : nombre(session.ecart),
    },
    resume: {
      nombreVentes: valides.length,
      ventesAnnulees: ventes.length - valides.length,
      ventesTotal: somme(valides, 'montantTotal'),
      ventesAvance: somme(valides, 'avanceUtilisee'),
      ventesCredit: somme(valides, 'montantRestant'),
      ventesEspeces: somme(parType('vente'), 'montant'),
      autresEntrees: somme(parType('entree'), 'montant'),
      sortiesCaisse: somme(parType('sortie'), 'montant'),
      depenses: somme(depenses, 'montant'),
    },
    ventes: ventes.map((v) => ({
      numeroVente: v.numeroVente,
      date: v.dateVente,
      client: nomClient(v.client),
      statut: v.statut,
      total: nombre(v.montantTotal),
      paye: nombre(v.montantPaye),
      avanceUtilisee: nombre(v.avanceUtilisee),
      especes: Math.max(0, nombre(v.montantPaye) - nombre(v.avanceUtilisee)),
      restant: nombre(v.montantRestant),
    })),
    mouvements: mouvementsCaisse
      .filter((m) => !['vente', 'ouverture_session', 'fermeture_session'].includes(m.type))
      .map((m) => ({ type: m.type, montant: nombre(m.montant), description: m.description || '', date: m.dateCreation })),
    depenses: depenses.map((d) => ({ reference: d.reference, categorie: d.categorie?.displayName || '', description: d.description, montant: nombre(d.montant), date: d.date })),
    comptage: comptage ? {
      lignes: COUPURES.filter((c) => Number(comptage[c.code]) > 0).map((c) => ({ ...c, quantite: Number(comptage[c.code]), montant: c.valeur * Number(comptage[c.code]) })),
      total: nombre(meta.comptageTotal),
    } : null,
    coupures: COUPURES,
  };
}

module.exports = { COUPURES, validerComptage, metadataAvecComptage, lireMetadata, construireRapport };
