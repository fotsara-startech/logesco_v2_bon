/**
 * Fil des activités récentes du tableau de bord : TOUTES les opérations importantes, toutes tables confondues
 * (ventes, annulations, règlements clients et fournisseurs, dépenses, mouvements de stock, approvisionnements,
 * sessions de caisse, transferts, inventaires, créations de fiches…), triées de la plus récente à la plus ancienne.
 *
 * Chaque entrée : { id, type, title, description, timestamp, icon, color }
 *  - `title` est une CLÉ de traduction (préfixe dashboard_activity_) : l'application la traduit dans la langue de
 *    l'utilisateur ; `description` ne contient que des données (numéros, noms, montants), identiques dans toutes les langues ;
 *  - `icon` et `color` sont des noms que le widget convertit en icône et en couleur.
 *
 * Chaque source est lue séparément et protégée : une table en échec n'empêche jamais les autres d'apparaître.
 * Les opérations déjà racontées par une autre entrée ne sont pas répétées (ex. un mouvement de stock issu d'une vente,
 * le mouvement financier d'un règlement fournisseur déjà listé comme règlement).
 */

const LIMITE_PAR_DEFAUT = 30;
const LIMITE_MAX = 200;

/** Références de mouvements de stock déjà racontées par une autre entrée du fil */
const REFERENCES_STOCK_DEJA_RACONTEES = ['vente', 'vente_annulee', 'approvisionnement', 'inventaire', 'transfert'];

/** Nom technique de la catégorie créée par le règlement d'un fournisseur (voir routes/accounts.js) */
const CATEGORIE_PAIEMENT_FOURNISSEUR = 'paiement_fournisseur';

function fcfa(montant) {
  const n = Math.round(Number(montant) || 0);
  return `${n.toLocaleString('fr-FR').replace(/ | /g, ' ')} FCFA`;
}

function qte(q) {
  const n = Math.round((Number(q) || 0) * 1000) / 1000;
  return Number.isInteger(n) ? String(n) : String(n).replace('.', ',');
}

function nomClient(c) {
  if (!c) return '';
  return [c.prenom, c.nom].filter(Boolean).join(' ').trim() || c.nom || '';
}

function iso(d) {
  const date = d instanceof Date ? d : new Date(d);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

function assembler(...parties) {
  return parties.filter((p) => p !== null && p !== undefined && String(p).trim() !== '').join(' · ');
}

/**
 * Le rôle de l'utilisateur donne-t-il accès à l'un de ces modules ? Les administrateurs voient tout ; les ventes et
 * les fiches de base restent visibles de tous (comme les statistiques du tableau de bord), mais pas les dépenses, les
 * caisses ni les utilisateurs.
 */
function peutVoir(role, modules) {
  if (!role) return false;
  if (role.isAdmin) return true;
  let privileges = role.privileges;
  if (typeof privileges === 'string') {
    try { privileges = JSON.parse(privileges); } catch (_) { return false; }
  }
  if (!privileges || typeof privileges !== 'object') return false;
  return modules.some((m) => {
    const v = privileges[m];
    if (v === true) return true;
    if (Array.isArray(v)) return v.some((x) => ['READ', 'read', 'view', 'VIEW'].includes(x));
    if (v && typeof v === 'object') return v.view === true || v.read === true || v.READ === true;
    return false;
  });
}

/**
 * @param {import('@prisma/client').PrismaClient} prisma
 * @param {{ boutiqueId?: number|null, limit?: number, role?: object|null }} options
 * @returns {Promise<Array<object>>}
 */
async function recupererActivitesRecentes(prisma, { boutiqueId = null, limit = LIMITE_PAR_DEFAUT, role = null } = {}) {
  const max = Math.min(Math.max(parseInt(limit, 10) || LIMITE_PAR_DEFAUT, 1), LIMITE_MAX);
  const parSource = max; // une source seule peut remplir tout le fil
  const filtreBoutique = boutiqueId ? { boutiqueId } : {};
  const activites = [];
  const ajouter = (a) => { if (a.timestamp) activites.push(a); };

  const sources = [];

  // ── Ventes : enregistrée, annulée ────────────────────────────────────────
  sources.push(async () => {
    const ventes = await prisma.vente.findMany({
      where: filtreBoutique,
      take: parSource,
      orderBy: { dateVente: 'desc' },
      include: { client: { select: { nom: true, prenom: true } } },
    });
    for (const v of ventes) {
      const detail = assembler(v.numeroVente, nomClient(v.client), fcfa(v.montantTotal));
      ajouter({ id: `sale_${v.id}`, type: 'sale', title: 'dashboard_activity_sale', description: detail, timestamp: iso(v.dateVente), icon: 'sale', color: 'green' });
      if (v.statut === 'annulee') {
        ajouter({ id: `sale_cancelled_${v.id}`, type: 'sale', title: 'dashboard_activity_sale_cancelled', description: detail, timestamp: iso(v.dateModification || v.dateVente), icon: 'cancel', color: 'red' });
      }
    }
  });

  // ── Articles de vente annulés ou remplacés ──────────────────────────────
  sources.push(async () => {
    const lignes = await prisma.detailVente.findMany({
      where: { annule: true, dateAnnulation: { not: null }, ...(boutiqueId ? { vente: { boutiqueId } } : {}) },
      take: parSource,
      orderBy: { dateAnnulation: 'desc' },
      include: { produit: { select: { nom: true } }, vente: { select: { numeroVente: true } } },
    });
    for (const l of lignes) {
      ajouter({
        id: `sale_item_cancelled_${l.id}`, type: 'sale', title: 'dashboard_activity_sale_item_cancelled',
        description: assembler(l.vente?.numeroVente, `${qte(l.quantite)} × ${l.produit?.nom || ''}`.trim(), fcfa(l.prixTotal)),
        timestamp: iso(l.dateAnnulation), icon: 'cancel', color: 'orange',
      });
    }
  });

  // ── Proformas ────────────────────────────────────────────────────────────
  sources.push(async () => {
    const proformas = await prisma.venteProforma.findMany({
      where: filtreBoutique, take: parSource, orderBy: { dateCreation: 'desc' },
      include: { client: { select: { nom: true, prenom: true } } },
    });
    for (const p of proformas) {
      ajouter({ id: `proforma_${p.id}`, type: 'proforma', title: 'dashboard_activity_proforma', description: assembler(p.numeroProforma, nomClient(p.client), fcfa(p.montantTotal)), timestamp: iso(p.dateCreation), icon: 'document', color: 'teal' });
    }
  });

  // ── Règlements des clients (dettes payées, avances déposées) ───────────
  sources.push(async () => {
    const tx = await prisma.transactionCompte.findMany({
      where: {
        typeCompte: 'client',
        typeTransaction: { in: ['paiement', 'depot'] },
        OR: [{ typeTransactionDetail: { in: ['paiement_dette', 'depot_avance'] } }, { referenceType: 'paiement_direct' }],
        ...filtreBoutique,
      },
      take: parSource, orderBy: { dateTransaction: 'desc' },
    });
    if (!tx.length) return;
    const comptes = await prisma.compteClient.findMany({
      where: { id: { in: [...new Set(tx.map((t) => t.compteId))] } },
      include: { client: { select: { nom: true, prenom: true } } },
    });
    const parCompte = new Map(comptes.map((c) => [c.id, nomClient(c.client)]));
    for (const t of tx) {
      const depot = t.typeTransaction === 'depot';
      ajouter({
        id: `client_tx_${t.id}`, type: 'payment',
        title: depot ? 'dashboard_activity_customer_deposit' : 'dashboard_activity_customer_payment',
        description: assembler(parCompte.get(t.compteId), fcfa(t.montant), t.venteReference),
        timestamp: iso(t.dateTransaction), icon: 'payment', color: 'green',
      });
    }
  });

  // ── Règlements des fournisseurs ─────────────────────────────────────────
  sources.push(async () => {
    const tx = await prisma.transactionCompte.findMany({
      where: { typeCompte: 'fournisseur', typeTransaction: { in: ['paiement', 'paiement_fournisseur'] }, ...filtreBoutique },
      take: parSource, orderBy: { dateTransaction: 'desc' },
    });
    if (!tx.length) return;
    const comptes = await prisma.compteFournisseur.findMany({
      where: { id: { in: [...new Set(tx.map((t) => t.compteId))] } },
      include: { fournisseur: { select: { nom: true } } },
    });
    const parCompte = new Map(comptes.map((c) => [c.id, c.fournisseur?.nom || '']));
    for (const t of tx) {
      ajouter({
        id: `supplier_tx_${t.id}`, type: 'payment', title: 'dashboard_activity_supplier_payment',
        description: assembler(parCompte.get(t.compteId), fcfa(t.montant)),
        timestamp: iso(t.dateTransaction), icon: 'payment', color: 'purple',
      });
    }
  });

  // ── Dépenses (mouvements financiers hors règlements fournisseurs, déjà listés ci-dessus) ──
  if (peutVoir(role, ['financial_movements', 'financialMovements', 'expenses'])) {
    sources.push(async () => {
      const mouvements = await prisma.financialMovement.findMany({
        where: { statut: { not: 'annule' }, categorie: { nom: { not: CATEGORIE_PAIEMENT_FOURNISSEUR } }, ...filtreBoutique },
        take: parSource, orderBy: { date: 'desc' },
        include: { categorie: { select: { displayName: true } } },
      });
      for (const m of mouvements) {
        ajouter({ id: `expense_${m.id}`, type: 'expense', title: 'dashboard_activity_expense', description: assembler(m.categorie?.displayName, m.description, fcfa(m.montant)), timestamp: iso(m.date), icon: 'expense', color: 'red' });
      }
    });
  }

  // ── Mouvements de stock manuels (hors ceux déjà racontés par une vente, une commande, un transfert…) ──
  sources.push(async () => {
    const mouvements = await prisma.mouvementStock.findMany({
      where: {
        ...filtreBoutique,
        OR: [{ typeReference: null }, { typeReference: { notIn: REFERENCES_STOCK_DEJA_RACONTEES } }],
        NOT: { typeMouvement: 'vente' },
      },
      take: parSource, orderBy: { dateMouvement: 'desc' },
      include: { produit: { select: { nom: true } } },
    });
    for (const m of mouvements) {
      const q = Number(m.changementQuantite) || 0;
      const sortie = q < 0;
      const ajustement = ['ajustement', 'correction'].includes(m.typeMouvement);
      ajouter({
        id: `stock_${m.id}`, type: 'stock',
        title: ajustement ? 'dashboard_activity_stock_adjust' : (sortie ? 'dashboard_activity_stock_out' : 'dashboard_activity_stock_in'),
        description: assembler(m.produit?.nom, `${q > 0 ? '+' : ''}${qte(q)}`, `→ ${qte(m.stockFinal)}`),
        timestamp: iso(m.dateMouvement), icon: 'stock', color: ajustement ? 'orange' : (sortie ? 'red' : 'teal'),
      });
    }
  });

  // ── Transferts de stock entre boutiques ─────────────────────────────────
  sources.push(async () => {
    const transferts = await prisma.transfertStock.findMany({
      where: boutiqueId ? { OR: [{ sourceBoutiqueId: boutiqueId }, { destBoutiqueId: boutiqueId }] } : {},
      take: parSource, orderBy: { dateTransfert: 'desc' },
      include: { produit: { select: { nom: true } }, sourceBoutique: { select: { nom: true } }, destBoutique: { select: { nom: true } } },
    });
    for (const t of transferts) {
      ajouter({
        id: `transfer_${t.id}`, type: 'stock', title: 'dashboard_activity_transfer',
        description: assembler(t.produit?.nom, qte(t.quantite), `${t.sourceBoutique?.nom || ''} → ${t.destBoutique?.nom || ''}`),
        timestamp: iso(t.dateTransfert), icon: 'transfer', color: 'purple',
      });
    }
  });

  // ── Commandes d'approvisionnement : créées, reçues, annulées ───────────
  sources.push(async () => {
    const commandes = await prisma.commandeApprovisionnement.findMany({
      where: filtreBoutique, take: parSource, orderBy: { dateCommande: 'desc' },
      include: { fournisseur: { select: { nom: true } } },
    });
    for (const c of commandes) {
      const detail = assembler(c.numeroCommande, c.fournisseur?.nom, c.montantTotal ? fcfa(c.montantTotal) : null);
      ajouter({ id: `order_${c.id}`, type: 'procurement', title: 'dashboard_activity_purchase_order', description: detail, timestamp: iso(c.dateCommande), icon: 'order', color: 'blue' });
      if (c.statut === 'terminee') {
        ajouter({ id: `order_received_${c.id}`, type: 'procurement', title: 'dashboard_activity_purchase_order_received', description: detail, timestamp: iso(c.dateModification || c.dateCommande), icon: 'success', color: 'green' });
      } else if (c.statut === 'annulee') {
        ajouter({ id: `order_cancelled_${c.id}`, type: 'procurement', title: 'dashboard_activity_purchase_order_cancelled', description: detail, timestamp: iso(c.dateModification || c.dateCommande), icon: 'cancel', color: 'red' });
      }
    }
  });

  // ── Sessions de caisse : ouvertures et fermetures ──────────────────────
  if (peutVoir(role, ['cash_registers', 'cashRegister', 'cash_sessions'])) {
    sources.push(async () => {
      const sessions = await prisma.cashSession.findMany({
        where: filtreBoutique, take: parSource, orderBy: { dateOuverture: 'desc' },
        include: { caisse: { select: { nom: true } }, utilisateur: { select: { nomUtilisateur: true } } },
      });
      for (const s of sessions) {
        const base = [s.caisse?.nom, s.utilisateur?.nomUtilisateur];
        ajouter({ id: `cash_open_${s.id}`, type: 'cash', title: 'dashboard_activity_cash_opened', description: assembler(...base, fcfa(s.soldeOuverture)), timestamp: iso(s.dateOuverture), icon: 'cash', color: 'blue' });
        if (s.dateFermeture) {
          const ecart = Number(s.ecart) || 0;
          ajouter({ id: `cash_close_${s.id}`, type: 'cash', title: 'dashboard_activity_cash_closed', description: assembler(...base, fcfa(s.soldeFermeture), ecart ? `Δ ${fcfa(ecart)}` : null), timestamp: iso(s.dateFermeture), icon: 'cash', color: ecart ? 'orange' : 'teal' });
        }
      }
    });
  }

  // ── Inventaires physiques ───────────────────────────────────────────────
  sources.push(async () => {
    const inventaires = await prisma.stockInventory.findMany({ where: filtreBoutique, take: parSource, orderBy: { dateCreation: 'desc' } });
    for (const i of inventaires) {
      ajouter({ id: `inventory_${i.id}`, type: 'stock', title: 'dashboard_activity_inventory', description: assembler(i.nom, i.status), timestamp: iso(i.dateCreation), icon: 'inventory', color: 'teal' });
    }
  });

  // ── Nouvelles fiches : clients, fournisseurs, produits ─────────────────
  sources.push(async () => {
    const clients = await prisma.client.findMany({ take: parSource, orderBy: { dateCreation: 'desc' } });
    for (const c of clients) ajouter({ id: `customer_${c.id}`, type: 'customer', title: 'dashboard_activity_new_customer', description: assembler(nomClient(c), c.telephone), timestamp: iso(c.dateCreation), icon: 'user', color: 'blue' });
  });
  sources.push(async () => {
    const fournisseurs = await prisma.fournisseur.findMany({ take: parSource, orderBy: { dateCreation: 'desc' } });
    for (const f of fournisseurs) ajouter({ id: `supplier_${f.id}`, type: 'supplier', title: 'dashboard_activity_new_supplier', description: assembler(f.nom, f.telephone), timestamp: iso(f.dateCreation), icon: 'supplier', color: 'purple' });
  });
  sources.push(async () => {
    const produits = await prisma.produit.findMany({ take: parSource, orderBy: { dateCreation: 'desc' } });
    for (const p of produits) ajouter({ id: `product_${p.id}`, type: 'product', title: 'dashboard_activity_new_product', description: assembler(p.nom, fcfa(p.prixUnitaire)), timestamp: iso(p.dateCreation), icon: 'product', color: 'green' });
  });

  // ── Nouveaux utilisateurs ───────────────────────────────────────────────
  if (peutVoir(role, ['users', 'roles'])) {
    sources.push(async () => {
      const users = await prisma.utilisateur.findMany({ take: parSource, orderBy: { dateCreation: 'desc' }, include: { role: { select: { displayName: true } } } });
      for (const u of users) ajouter({ id: `user_${u.id}`, type: 'user', title: 'dashboard_activity_new_user', description: assembler(u.nomUtilisateur, u.role?.displayName), timestamp: iso(u.dateCreation), icon: 'user', color: 'blue' });
    });
  }

  // Les sources sont indépendantes : lancées ensemble, une en échec n'empêche pas les autres
  const resultats = await Promise.allSettled(sources.map((s) => s()));
  const echecs = resultats.filter((r) => r.status === 'rejected');
  if (echecs.length) console.warn(`⚠️  [Activités récentes] ${echecs.length} source(s) en échec :`, echecs.map((e) => e.reason?.message).join(' | '));

  activites.sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp));
  return activites.slice(0, max);
}

module.exports = { recupererActivitesRecentes, peutVoir, LIMITE_PAR_DEFAUT, LIMITE_MAX, REFERENCES_STOCK_DEJA_RACONTEES };
