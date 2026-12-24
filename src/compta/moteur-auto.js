/**
 * Moteur d'écritures automatiques (phase 2) — voir docs/CONCEPTION_COMPTABILITE_OHADA.md §6 et §7.
 *
 * PRINCIPE : on ne rejoue pas l'historique des opérations (une vente peut être modifiée, partiellement
 * annulée, réglée par plusieurs chemins...). Pour chaque DOCUMENT source (vente, commande, dépense...) on
 * calcule la situation comptable qu'il doit produire AUJOURD'HUI (« cible » : un solde net par compte et par
 * tiers), on la compare à ce qui est déjà comptabilisé pour ce document, et on enregistre UNIQUEMENT la
 * différence. Conséquences :
 *   - idempotent : relancer ne change rien tant que le document ne bouge pas ;
 *   - une annulation ou une correction produit son écriture inverse sans logique propre à chaque cas ;
 *   - l'ordre dans lequel les postes ont synchronisé leurs données n'a pas d'importance.
 *
 * Les comptes utilisés viennent des règles d'imputation (regles-imputation.json + surcharges de l'utilisateur,
 * voir regles.js). Ne s'exécute que sur le poste de référence (voir peutGenerer) : les autres reçoivent les
 * écritures par synchronisation. Ignore tout ce qui est antérieur à la date d'ouverture de la comptabilité.
 * Les opérations impossibles à comptabiliser sont consignées dans la file persistante des erreurs (compta_erreurs).
 */
const installation = require('../utils/installation');
const { DEFAUTS: regles, fusionner } = require('./regles');
const { STATUTS_COMPTABILISES: STATUTS } = require('./compta-service');

const DECALAGE_DOUALA_MS = 60 * 60 * 1000; // UTC+1 (Cameroun) : un jour comptable = un jour local

/** Jour comptable (minuit UTC du jour local camerounais) d'un instant */
function jourComptable(date) {
  const d = new Date(new Date(date).getTime() + DECALAGE_DOUALA_MS);
  return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
}

const entier = (x) => Math.round(Number(x) || 0);

/** Poste habilité à générer : le poste 1 (ou sans identité de poste : serveur cloud, mode autonome) */
function peutGenerer() {
  const id = installation.getInstallationId();
  return !id || id === 1;
}

/** Minuscules, sans accents, apostrophes ramenées à une espace : « Frais d'approche » → « frais d approche » */
const sansAccent = (s) => String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/['’]/g, ' ').toLowerCase();

/** Compte de charge d'une catégorie de dépense (surcharge par catégorie, sinon mots-clés, sinon compte par défaut) */
function compteDepense(categorie, R = regles) {
  const par = R.depenses.parCategorie || {};
  if (categorie && par[categorie.nom]) return par[categorie.nom];
  const texte = sansAccent(`${categorie?.nom || ''} ${categorie?.displayName || ''}`);
  for (const [mot, compte] of R.depenses.motsCles) if (texte.includes(sansAccent(mot))) return compte;
  return R.depenses.compteParDefaut;
}

/** Agrège des lignes {compteNumero, tiersType, tiersId, net} (net = débit − crédit) en supprimant les nuls */
function agreger(lignes) {
  const m = new Map();
  for (const l of lignes) {
    const cle = `${l.compteNumero}|${l.tiersType || ''}|${l.tiersId || ''}`;
    const e = m.get(cle) || { compteNumero: l.compteNumero, tiersType: l.tiersType || null, tiersId: l.tiersId || null, net: 0 };
    e.net += entier(l.net);
    m.set(cle, e);
  }
  return [...m.values()].filter((l) => l.net !== 0);
}

// ───────────────────────────── Cibles par type de document ─────────────────────────────
// Chaque fonction accepte en dernier argument les règles d'imputation (par défaut : celles livrées avec l'application).

/**
 * Vente : chiffre d'affaires, remise accordée (709), TVA, créance client, avance consommée, encaissement en caisse.
 * Avec remisesEnRrr, le chiffre d'affaires est comptabilisé avant remise et la remise va au compte 709.
 */
function cibleVente(v, R = regles) {
  const C = R.comptes;
  if (v.statut !== 'terminee') return [];
  const total = Math.max(0, entier(v.montantTotal));
  const tva = Math.min(total, Math.max(0, entier(v.montantTva)));
  const ht = total - tva;
  const remise = R.ventes && R.ventes.remisesEnRrr ? Math.max(0, entier(v.montantRemise)) : 0;
  const paye = Math.min(total, Math.max(0, entier(v.montantPaye)));
  const avance = Math.min(paye, Math.max(0, entier(v.avanceUtilisee)));
  const caisse = paye - avance;
  const client = v.clientId ? { tiersType: 'client', tiersId: v.clientId } : {};
  return agreger([
    { compteNumero: C.ventesMarchandises, net: -(ht + remise) },
    { compteNumero: C.remisesAccordees, net: remise },
    { compteNumero: C.tvaFacturee, net: -tva },
    { compteNumero: C.clients, net: total - paye, ...client },
    { compteNumero: C.avancesClients, net: avance, ...client },
    { compteNumero: C.caisse, net: caisse },
  ]);
}

/**
 * Commande fournisseur : achats reçus, TVA récupérable, dette (ou avance versée) et règlements déjà effectués.
 * Quand la commande est marquée « TVA récupérable », les prix d'achat sont TTC : la TVA est extraite au taux par défaut.
 */
function cibleCommande(c, tauxTva = 0, R = regles) {
  const C = R.comptes;
  if (c.statut === 'annulee') return [];
  const valeur = entier(c.details.reduce((s, d) => s + (Number(d.quantiteRecue) || 0) * (Number(d.coutUnitaire) || 0), 0));
  const paye = Math.max(0, entier(c.montantPaye));
  if (valeur === 0 && paye === 0) return [];
  const dette = Math.max(0, valeur - paye);
  const avance = Math.max(0, paye - valeur);
  const tiers = { tiersType: 'fournisseur', tiersId: c.fournisseurId };
  const tva = c.tvaRecuperable && tauxTva > 0 ? Math.round((valeur * tauxTva) / (100 + tauxTva)) : 0;
  return agreger([
    { compteNumero: C.achatsMarchandises, net: valeur - tva },
    { compteNumero: C.tvaRecuperable, net: tva },
    { compteNumero: C.fournisseurs, net: -dette, ...tiers },
    { compteNumero: C.avancesFournisseurs, net: avance, ...tiers },
    { compteNumero: C.caisse, net: -paye },
  ]);
}

/** Préfixe de la référence du mouvement financier créé par le règlement d'un fournisseur (routes/accounts.js) */
const PREFIXE_REGLEMENT_FOURNISSEUR = 'PAY-FOUR-';

/**
 * Mouvement financier créé automatiquement par le règlement d'un fournisseur. Ce règlement est DÉJÀ écrit par son propre
 * document (règlement fournisseur : débit 401 / crédit caisse, ou part payée de la commande) : l'écrire aussi comme
 * dépense comptait la sortie d'argent deux fois (caisse créditée deux fois) et plaçait 9 000 en charges diverses.
 */
function estReglementFournisseurSysteme(m) {
  return String(m?.reference || '').startsWith(PREFIXE_REGLEMENT_FOURNISSEUR);
}

function cibleDepense(m, categorie, R = regles) {
  if (m.statut === 'annule') return [];
  // Cible vide : sur un poste où ce mouvement avait déjà été écrit en dépense, le moteur contre-passe l'écriture fautive
  if (estReglementFournisseurSysteme(m)) return [];
  const montant = Math.max(0, entier(m.montant));
  return agreger([
    { compteNumero: compteDepense(categorie, R), net: montant },
    { compteNumero: R.comptes.caisse, net: -montant },
  ]);
}

function cibleEcartCaisse(s, R = regles) {
  const C = R.comptes;
  const ecart = entier(s.ecart);
  if (!s.dateFermeture || ecart === 0) return [];
  return ecart < 0
    ? agreger([{ compteNumero: C.ecartCaisseNegatif, net: -ecart }, { compteNumero: C.caisse, net: ecart }])
    : agreger([{ compteNumero: C.caisse, net: ecart }, { compteNumero: C.ecartCaissePositif, net: -ecart }]);
}

/**
 * Entrée ou sortie de caisse saisie à la main : le compte de contrepartie se devine au libellé (apport, banque...),
 * à défaut c'est un compte d'attente à justifier.
 */
function cibleMouvementCaisse(m, R = regles) {
  const montant = Math.max(0, entier(m.montant));
  const entree = m.type === 'entree';
  const texte = sansAccent(m.description);
  const trouve = R.caisseManuelle.motsCles.find(([mot]) => texte.includes(sansAccent(mot)));
  const contrepartie = trouve ? trouve[1] : (entree ? R.caisseManuelle.attenteEntree : R.caisseManuelle.attenteSortie);
  return agreger([
    { compteNumero: R.comptes.caisse, net: entree ? montant : -montant },
    { compteNumero: contrepartie, net: entree ? -montant : montant },
  ]);
}

/** Mouvement de caisse déjà traduit par un autre document (règlement client, dépôt, paiement fournisseur) ? */
function mouvementDejaCouvert(meta) {
  if (!meta) return false;
  return ['paiement_client', 'depot_client'].includes(meta.categorie) || meta.typeTransaction === 'paiement_fournisseur';
}

/** Argent versé en caisse par un client sans lien avec une vente (dette, dépôt d'avance) */
function cibleCaisseClient(montant, compteCredite, clientId, R = regles) {
  const m = Math.max(0, entier(montant));
  return agreger([{ compteNumero: R.comptes.caisse, net: m }, { compteNumero: compteCredite, net: -m, tiersType: 'client', tiersId: clientId }]);
}

function cibleReglementFournisseur(montant, fournisseurId, R = regles) {
  const m = Math.max(0, entier(montant));
  return agreger([
    { compteNumero: R.comptes.fournisseurs, net: m, tiersType: 'fournisseur', tiersId: fournisseurId },
    { compteNumero: R.comptes.caisse, net: -m },
  ]);
}

// ───────────────────────────── Moteur ─────────────────────────────

class MoteurAuto {
  constructor(prisma, comptaService) {
    this.prisma = prisma;
    this.compta = comptaService;
    this.dernierRapport = null;
    this._enCours = false;
    this._timer = null;
  }

  /** Règles d'imputation effectives (défauts + surcharges enregistrées) */
  async regles() {
    return fusionner(await this.compta.getParametres());
  }

  /** Net (débit − crédit) déjà comptabilisé, par document source puis par compte/tiers */
  async _dejaComptabilise(sourceType) {
    const numeros = new Map((await this.prisma.comptaCompte.findMany({ select: { id: true, numero: true } })).map((c) => [c.id, c.numero]));
    const lignes = await this.prisma.comptaLigne.findMany({
      where: { ecriture: { sourceType, statut: { in: STATUTS } } },
      select: { compteId: true, tiersType: true, tiersId: true, debit: true, credit: true, ecriture: { select: { sourceId: true } } },
    });
    const cumul = new Map();
    for (const l of lignes) {
      const cle = `${l.ecriture.sourceId}|${l.compteId}|${l.tiersType || ''}|${l.tiersId || ''}`;
      const e = cumul.get(cle) || { sourceId: l.ecriture.sourceId, compteNumero: numeros.get(l.compteId), tiersType: l.tiersType || null, tiersId: l.tiersId || null, net: 0 };
      e.net += l.debit - l.credit;
      cumul.set(cle, e);
    }
    const parDoc = new Map();
    for (const e of cumul.values()) {
      if (e.net === 0) continue;
      const liste = parDoc.get(e.sourceId) || [];
      liste.push({ compteNumero: e.compteNumero, tiersType: e.tiersType, tiersId: e.tiersId, net: e.net });
      parDoc.set(e.sourceId, liste);
    }
    return parDoc;
  }

  /**
   * Met la comptabilité d'UN document en conformité avec sa cible.
   * @returns {Promise<'cree'|'inchange'>}
   */
  async rapprocherDocument({ sourceType, sourceId, journalCode, dateDocument, dateModification, libelle, boutiqueId, cible, deja, ouverture }) {
    const jourDoc = jourComptable(dateDocument);
    if (jourDoc < ouverture) return 'inchange'; // antérieur à l'ouverture : hors comptabilité

    // Différence cible − déjà comptabilisé
    const ecarts = new Map();
    const ajouter = (l, signe) => {
      const cle = `${l.compteNumero}|${l.tiersType || ''}|${l.tiersId || ''}`;
      const e = ecarts.get(cle) || { compteNumero: l.compteNumero, tiersType: l.tiersType, tiersId: l.tiersId, net: 0 };
      e.net += signe * l.net;
      ecarts.set(cle, e);
    };
    for (const l of cible) ajouter(l, 1);
    const existant = deja.get(sourceId) || [];
    for (const l of existant) ajouter(l, -1);
    const lignes = [...ecarts.values()].filter((l) => l.net !== 0);
    if (lignes.length === 0) return 'inchange';

    const somme = lignes.reduce((s, l) => s + l.net, 0);
    if (somme !== 0) throw new Error(`cible déséquilibrée (${somme}) pour ${sourceType} ${sourceId}`);

    // Première écriture : à la date du document. Correction ultérieure : à la date de modification du document
    // (jamais avant lui), ou aujourd'hui si cette période est verrouillée.
    const premiere = existant.length === 0;
    let date = jourDoc;
    if (!premiere) {
      const modif = dateModification ? jourComptable(dateModification) : jourComptable(new Date());
      date = modif > jourDoc ? modif : jourDoc;
    }

    const nbExistantes = premiere ? 0 : await this.prisma.comptaEcriture.count({ where: { sourceType, sourceId } });
    const creer = (dateEcriture) => this.compta.creerEcriture({
      journalCode,
      dateEcriture,
      libelle: premiere ? libelle : `${libelle} (régularisation)`,
      lignes: lignes.map((l) => ({
        compteNumero: l.compteNumero,
        tiersType: l.tiersType || undefined,
        tiersId: l.tiersId || undefined,
        debit: l.net > 0 ? l.net : 0,
        credit: l.net < 0 ? -l.net : 0,
        boutiqueId: boutiqueId || undefined,
      })),
      boutiqueId: boutiqueId || undefined,
      origine: 'auto',
      source: { type: sourceType, id: sourceId, role: `r${nbExistantes + 1}` },
      valider: true,
    });
    try {
      await creer(date);
    } catch (e) {
      // Période verrouillée : la correction est datée d'aujourd'hui, dans la première période ouverte
      if (e.code === 'PERIODE_VERROUILLEE' && !premiere) await creer(jourComptable(new Date()));
      else throw e;
    }
    return 'cree';
  }

  // ───────────────────────────── File persistante des erreurs ─────────────────────────────

  async _chargerErreursOuvertes() {
    try {
      const lignes = await this.prisma.comptaErreur.findMany({ where: { statut: { in: ['ouverte', 'ignoree'] } } });
      return new Map(lignes.map((e) => [`${e.sourceType}|${e.sourceId}`, e]));
    } catch (e) {
      console.warn('⚠️  [Compta] file des erreurs illisible :', e.message);
      return new Map();
    }
  }

  async _consignerErreur(ouvertes, type, id, e) {
    try {
      const cle = `${type}|${id}`;
      const existante = ouvertes.get(cle);
      const maintenant = new Date();
      if (existante) {
        const maj = await this.prisma.comptaErreur.update({
          where: { id: existante.id },
          data: { message: e.message, code: e.code || null, occurrences: { increment: 1 }, dateDerniere: maintenant },
        });
        ouvertes.set(cle, maj);
      } else {
        const cree = await this.prisma.comptaErreur.upsert({
          where: { sourceType_sourceId: { sourceType: type, sourceId: id } },
          create: { sourceType: type, sourceId: id, message: e.message, code: e.code || null },
          update: { message: e.message, code: e.code || null, statut: 'ouverte', occurrences: { increment: 1 }, dateDerniere: maintenant },
        });
        ouvertes.set(cle, cree);
      }
    } catch (err) {
      console.warn('⚠️  [Compta] erreur de génération non consignée :', err.message);
    }
  }

  async _resoudreErreur(ouvertes, type, id) {
    const cle = `${type}|${id}`;
    const existante = ouvertes.get(cle);
    if (!existante || existante.statut === 'ignoree') return;
    try {
      await this.prisma.comptaErreur.update({ where: { id: existante.id }, data: { statut: 'resolue', dateDerniere: new Date() } });
      ouvertes.delete(cle);
    } catch (err) {
      console.warn('⚠️  [Compta] erreur non marquée résolue :', err.message);
    }
  }

  /** Erreurs de génération encore à traiter (ou, avec statut, d'un autre état) */
  async listerErreurs({ statut = 'ouverte' } = {}) {
    return this.prisma.comptaErreur.findMany({ where: statut === 'toutes' ? {} : { statut }, orderBy: { dateDerniere: 'desc' }, take: 500 });
  }

  async ignorerErreur(id) {
    const e = await this.prisma.comptaErreur.findUnique({ where: { id: Number(id) } });
    if (!e) {
      const { ComptaError } = require('./compta-service');
      throw new ComptaError('Erreur introuvable', 404);
    }
    return this.prisma.comptaErreur.update({ where: { id: e.id }, data: { statut: 'ignoree' } });
  }

  async _traiter(rapport, type, documents, extraire) {
    const deja = await this._dejaComptabilise(type);
    for (const doc of documents) {
      const bilan = (rapport.parType[type] ||= { examines: 0, ecritures: 0, erreurs: 0 });
      bilan.examines += 1;
      try {
        const resultat = await this.rapprocherDocument({ sourceType: type, deja, ouverture: rapport.ouverture, ...extraire(doc) });
        if (resultat === 'cree') bilan.ecritures += 1;
        await this._resoudreErreur(rapport.erreursOuvertes, type, doc.id);
      } catch (e) {
        bilan.erreurs += 1;
        rapport.erreurs.push({ type, id: doc.id, message: e.message, code: e.code || null });
        await this._consignerErreur(rapport.erreursOuvertes, type, doc.id, e);
      }
    }
  }

  /**
   * Passe complète : rattrape tous les documents depuis la date d'ouverture.
   * @param {{ force?: boolean }} opts force : ignore le contrôle « poste de référence »
   */
  async generer({ force = false } = {}) {
    if (this._enCours) return { ignore: 'génération déjà en cours' };
    if (!force && !peutGenerer()) return { ignore: 'ce poste n\'est pas le poste de référence' };
    this._enCours = true;
    const debut = Date.now();
    try {
      const params = await this.compta.getParametres();
      if (!params.ouvertureValidee || !params.dateOuverture) return { ignore: 'ouverture de la comptabilité non enregistrée' };
      const R = fusionner(params);
      const C = R.comptes;
      const ouverture = jourComptable(params.dateOuverture);
      const depuis = new Date(ouverture.getTime() - 2 * 24 * 3600 * 1000);
      const rapport = { ouverture, parType: {}, erreurs: [], debut: new Date(debut), erreursOuvertes: await this._chargerErreursOuvertes() };
      const tauxTva = params.assujettiTva ? Number(params.tauxTvaDefaut) || 0 : 0;
      const p = this.prisma;

      // Ventes
      await this._traiter(rapport, 'vente', await p.vente.findMany({ where: { dateVente: { gte: depuis } }, orderBy: { id: 'asc' } }), (v) => ({
        sourceId: v.id, journalCode: R.journaux.ventes, dateDocument: v.dateVente, dateModification: v.dateModification,
        libelle: `Vente ${v.numeroVente}`, boutiqueId: v.boutiqueId, cible: cibleVente(v, R),
      }));

      // Commandes fournisseurs
      await this._traiter(rapport, 'achat', await p.commandeApprovisionnement.findMany({ where: { dateCommande: { gte: depuis } }, include: { details: true }, orderBy: { id: 'asc' } }), (c) => ({
        sourceId: c.id, journalCode: R.journaux.achats, dateDocument: c.dateCommande, dateModification: c.dateModification,
        libelle: `Commande ${c.numeroCommande}`, boutiqueId: c.boutiqueId, cible: cibleCommande(c, tauxTva, R),
      }));

      // Dépenses
      const categories = new Map((await p.movementCategory.findMany()).map((c) => [c.id, c]));
      await this._traiter(rapport, 'depense', await p.financialMovement.findMany({ where: { date: { gte: depuis } }, orderBy: { id: 'asc' } }), (m) => ({
        sourceId: m.id, journalCode: R.journaux.caisse, dateDocument: m.date, dateModification: m.dateModification,
        libelle: `Dépense ${m.reference} — ${m.description}`, boutiqueId: m.boutiqueId, cible: cibleDepense(m, categories.get(m.categorieId), R),
      }));

      // Écarts de caisse à la fermeture des sessions
      await this._traiter(rapport, 'ecart_caisse', await p.cashSession.findMany({ where: { dateFermeture: { gte: depuis } }, orderBy: { id: 'asc' } }), (s) => ({
        sourceId: s.id, journalCode: R.journaux.caisse, dateDocument: s.dateFermeture, dateModification: s.dateModification,
        libelle: `Écart de caisse — session ${s.id}`, boutiqueId: s.boutiqueId, cible: cibleEcartCaisse(s, R),
      }));

      // Paiements directs d'un client (hors vente) : mouvement de caisse « paiement_client »
      const mouvements = await p.cashMovement.findMany({ where: { type: { in: ['entree', 'sortie'] }, dateCreation: { gte: depuis } }, orderBy: { id: 'asc' } });
      const paiementsClients = [];
      const mouvementsManuels = [];
      for (const m of mouvements) {
        let meta = null;
        try { meta = m.metadata ? JSON.parse(m.metadata) : null; } catch { meta = null; }
        if (m.type === 'entree' && meta && meta.categorie === 'paiement_client' && meta.clientId) paiementsClients.push({ m, clientId: Number(meta.clientId) });
        else if (!mouvementDejaCouvert(meta)) mouvementsManuels.push(m);
      }
      await this._traiter(rapport, 'reglement_client', paiementsClients.map((x) => ({ id: x.m.id, ...x })), (x) => ({
        sourceId: x.m.id, journalCode: R.journaux.caisse, dateDocument: x.m.dateCreation, dateModification: null,
        libelle: x.m.description || `Règlement client ${x.clientId}`, boutiqueId: x.m.boutiqueId,
        cible: cibleCaisseClient(x.m.montant, C.clients, x.clientId, R),
      }));

      // Entrées et sorties de caisse saisies à la main (apports, retraits, remises en banque...)
      await this._traiter(rapport, 'mouvement_caisse', mouvementsManuels, (m) => ({
        sourceId: m.id, journalCode: R.journaux.caisse, dateDocument: m.dateCreation, dateModification: null,
        libelle: m.description || (m.type === 'entree' ? 'Entrée de caisse' : 'Sortie de caisse'), boutiqueId: m.boutiqueId,
        cible: cibleMouvementCaisse(m, R),
      }));

      // Mouvements du compte client : dépôts d'avance (hors paiement de dette, déjà porté par les ventes)
      const comptesClients = new Map((await p.compteClient.findMany()).map((c) => [c.id, c.clientId]));
      const depots = (await p.transactionCompte.findMany({
        where: { typeCompte: 'client', typeTransaction: 'depot', dateTransaction: { gte: depuis } }, orderBy: { id: 'asc' },
      })).filter((t) => comptesClients.has(t.compteId));
      await this._traiter(rapport, 'depot_client', depots, (t) => ({
        sourceId: t.id, journalCode: R.journaux.caisse, dateDocument: t.dateTransaction, dateModification: null,
        libelle: t.description || 'Dépôt client', boutiqueId: t.boutiqueId,
        cible: cibleCaisseClient(t.montant, C.avancesClients, comptesClients.get(t.compteId), R),
      }));

      // Règlements fournisseurs non rattachés à une commande (ceux d'une commande sont dans montantPaye)
      const comptesFournisseurs = new Map((await p.compteFournisseur.findMany()).map((c) => [c.id, c.fournisseurId]));
      const reglements = (await p.transactionCompte.findMany({
        where: { typeCompte: 'fournisseur', typeTransaction: { in: ['paiement', 'credit'] }, dateTransaction: { gte: depuis } }, orderBy: { id: 'asc' },
      })).filter((t) => comptesFournisseurs.has(t.compteId) && t.referenceType !== 'approvisionnement');
      await this._traiter(rapport, 'reglement_fournisseur', reglements, (t) => ({
        sourceId: t.id, journalCode: R.journaux.caisse, dateDocument: t.dateTransaction, dateModification: null,
        libelle: t.description || 'Règlement fournisseur', boutiqueId: t.boutiqueId,
        cible: cibleReglementFournisseur(t.montant, comptesFournisseurs.get(t.compteId), R),
      }));

      delete rapport.erreursOuvertes;
      rapport.duree = Date.now() - debut;
      rapport.fin = new Date();
      this.dernierRapport = rapport;
      return rapport;
    } finally {
      this._enCours = false;
    }
  }

  /** Lance une génération périodique (poste de référence uniquement) */
  demarrer(intervalleMs = 5 * 60 * 1000) {
    if (this._timer) return;
    this._timer = setInterval(() => {
      this.generer().catch((e) => console.warn('⚠️  [Compta] génération automatique :', e.message));
    }, intervalleMs);
    if (this._timer.unref) this._timer.unref();
  }

  arreter() {
    if (this._timer) clearInterval(this._timer);
    this._timer = null;
  }

  // ───────────────────────────── Contrôles de cohérence ─────────────────────────────

  /**
   * Compare les soldes tenus en comptabilité aux soldes « de gestion » : comptes clients, comptes
   * fournisseurs et caisses. Un écart signale une opération que le moteur ne sait pas (encore) traduire,
   * ou une anomalie des données de gestion — la caisse précise alors les ventes payées sans session de caisse.
   */
  async controles() {
    const C = (await this.regles()).comptes;
    const comptes = new Map((await this.prisma.comptaCompte.findMany({ select: { id: true, numero: true } })).map((x) => [x.numero, x.id]));
    // Net (débit − crédit) d'un compte, par tiers (null = tous les tiers confondus)
    const net = async (numero, tiersType) => {
      const groupes = await this.prisma.comptaLigne.groupBy({
        by: ['tiersId'],
        where: { compteId: comptes.get(numero), ecriture: { statut: { in: STATUTS } }, ...(tiersType ? { tiersType } : {}) },
        _sum: { debit: true, credit: true },
      });
      return new Map(groupes.map((g) => [g.tiersId === null ? null : Number(g.tiersId), (g._sum.debit || 0) - (g._sum.credit || 0)]));
    };

    // Clients : position comptable = créance (411, débit) − avance (4191, crédit) ; gestion : −solde
    const [creances, avances] = [await net(C.clients, 'client'), await net(C.avancesClients, 'client')];
    const clients = [];
    for (const cc of await this.prisma.compteClient.findMany({ include: { client: { select: { nom: true, prenom: true } } } })) {
      const comptable = (creances.get(cc.clientId) || 0) + (avances.get(cc.clientId) || 0);
      const gestion = -entier(cc.soldeActuel);
      if (comptable !== gestion) {
        clients.push({ clientId: cc.clientId, nom: `${cc.client?.nom || ''} ${cc.client?.prenom || ''}`.trim(), comptabilite: comptable, gestion, ecart: comptable - gestion });
      }
    }

    // Fournisseurs : position comptable = dette (401, crédit) − avance versée (4091, débit) ; gestion : solde (dette > 0)
    const [dettes, avancesF] = [await net(C.fournisseurs, 'fournisseur'), await net(C.avancesFournisseurs, 'fournisseur')];
    const fournisseurs = [];
    for (const cf of await this.prisma.compteFournisseur.findMany({ include: { fournisseur: { select: { nom: true } } } })) {
      const comptable = -((dettes.get(cf.fournisseurId) || 0) + (avancesF.get(cf.fournisseurId) || 0));
      const gestion = entier(cf.soldeActuel);
      if (comptable !== gestion) {
        fournisseurs.push({ fournisseurId: cf.fournisseurId, nom: cf.fournisseur?.nom || '', comptabilite: comptable, gestion, ecart: comptable - gestion });
      }
    }

    // Caisse : compte 571 (tous tiers confondus) contre la somme des caisses
    const caisseComptable = [...(await net(C.caisse)).values()].reduce((x, y) => x + y, 0);
    const caisseGestion = entier((await this.prisma.cashRegister.aggregate({ _sum: { soldeActuel: true } }))._sum.soldeActuel);

    // Une vente payée sans session de caisse n'entre dans aucune caisse : la comptabilité la voit, pas la gestion
    const params = await this.compta.getParametres();
    let ventesSansSession = { nombre: 0, montant: 0 };
    if (params.dateOuverture) {
      const ventes = await this.prisma.vente.findMany({
        where: { statut: 'terminee', sessionId: null, dateVente: { gte: params.dateOuverture } }, select: { montantPaye: true, avanceUtilisee: true },
      });
      ventesSansSession = { nombre: ventes.length, montant: ventes.reduce((s, v) => s + Math.max(0, entier(v.montantPaye) - entier(v.avanceUtilisee)), 0) };
    }
    const erreursOuvertes = await this.prisma.comptaErreur.count({ where: { statut: 'ouverte' } }).catch(() => 0);

    return {
      clients,
      fournisseurs,
      caisse: { comptabilite: caisseComptable, gestion: caisseGestion, ecart: caisseComptable - caisseGestion, ventesSansSession },
      erreursOuvertes,
      coherent: clients.length === 0 && fournisseurs.length === 0 && caisseComptable === caisseGestion && erreursOuvertes === 0,
    };
  }
}

module.exports = {
  MoteurAuto, peutGenerer, jourComptable, compteDepense, estReglementFournisseurSysteme,
  cibleVente, cibleCommande, cibleDepense, cibleEcartCaisse, cibleCaisseClient, cibleReglementFournisseur, cibleMouvementCaisse,
};
