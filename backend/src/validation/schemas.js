/**
 * Schémas de validation Joi pour toutes les entités LOGESCO
 * Validation des données d'entrée pour l'API REST
 */

const Joi = require('joi');

// Schémas de base réutilisables
const baseSchemas = {
  id: Joi.number().integer().positive(),
  email: Joi.string().email().max(100),
  telephone: Joi.string().max(50), // Accepte n'importe quel texte, max 50 caractères
  montant: Joi.number().precision(2).min(0),
  date: Joi.date().iso(),
  statut: Joi.string().valid('en_attente', 'partielle', 'terminee', 'annulee'),
  modePaiement: Joi.string().valid('comptant', 'credit')
};

// Validation des utilisateurs
const utilisateurSchemas = {
  create: Joi.object({
    nomUtilisateur: Joi.string().alphanum().min(3).max(50).required(),
    email: baseSchemas.email.required(),
    motDePasse: Joi.string().min(6).max(100).required()
  }),

  update: Joi.object({
    nomUtilisateur: Joi.string().alphanum().min(3).max(50),
    email: baseSchemas.email,
    motDePasse: Joi.string().min(6).max(100)
  }).min(1),

  login: Joi.object({
    nomUtilisateur: Joi.string().required(),
    motDePasse: Joi.string().required()
  })
};

// Validation des produits
const produitSchemas = {
  create: Joi.object({
    reference: Joi.string().pattern(/^[A-Z0-9\-_]+$/i).min(1).max(50).required(),
    nom: Joi.string().min(1).max(100).required(),
    description: Joi.string().max(500).allow('', null),
    prixUnitaire: baseSchemas.montant.required(),
    prixAchat: baseSchemas.montant.allow(null),
    codeBarre: Joi.string().max(50).allow('', null),
    categorie: Joi.string().max(50).allow('', null),
    seuilStockMinimum: Joi.number().integer().min(0).default(0),
    remiseMaxAutorisee: baseSchemas.montant.default(0),
    estActif: Joi.boolean().default(true),
    estService: Joi.boolean().default(false),
    gestionPeremption: Joi.boolean().default(false)
  }),

  update: Joi.object({
    reference: Joi.string().pattern(/^[A-Z0-9\-_]+$/i).min(1).max(50),
    nom: Joi.string().min(1).max(100),
    description: Joi.string().max(500).allow('', null),
    prixUnitaire: baseSchemas.montant.allow(null),
    prixAchat: baseSchemas.montant.allow(null),
    codeBarre: Joi.string().max(50).allow('', null),
    categorie: Joi.string().max(50).allow('', null),
    seuilStockMinimum: Joi.number().integer().min(0),
    remiseMaxAutorisee: baseSchemas.montant.allow(null),
    estActif: Joi.boolean(),
    estService: Joi.boolean(),
    gestionPeremption: Joi.boolean()
  }).min(1),

  search: Joi.object({
    q: Joi.string().max(100),
    categorie: Joi.string().max(50),
    estActif: Joi.boolean(),
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  checkReference: Joi.object({
    reference: Joi.string().alphanum().min(1).max(50).required(),
    exclude_id: Joi.number().integer().min(1)
  })
};

// Validation des clients
const clientSchemas = {
  create: Joi.object({
    nom: Joi.string().min(1).max(100).required(),
    prenom: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    adresse: Joi.string().max(500).allow('', null),
    nui: Joi.string().max(255).allow('', null), // Numéro d'Identification Unique
    rccm: Joi.string().max(255).allow('', null) // Registre du Commerce et du Crédit Mobilier
  }),

  update: Joi.object({
    nom: Joi.string().min(1).max(100),
    prenom: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    adresse: Joi.string().max(500).allow('', null),
    nui: Joi.string().max(255).allow('', null), // Numéro d'Identification Unique
    rccm: Joi.string().max(255).allow('', null) // Registre du Commerce et du Crédit Mobilier
  }).min(1),

  search: Joi.object({
    q: Joi.string().max(100),
    telephone: baseSchemas.telephone,
    email: baseSchemas.email,
    dette: Joi.string().valid('avec', 'sans'),
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  })
};

// Validation des fournisseurs
const fournisseurSchemas = {
  create: Joi.object({
    nom: Joi.string().min(1).max(100).required(),
    personneContact: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    adresse: Joi.string().max(500).allow('', null)
  }),

  update: Joi.object({
    nom: Joi.string().min(1).max(100),
    personneContact: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    adresse: Joi.string().max(500).allow('', null)
  }).min(1),

  search: Joi.object({
    q: Joi.string().max(100),
    telephone: baseSchemas.telephone,
    email: baseSchemas.email,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  })
};

// Validation des villes (commerciaux terrain)
const villeSchemas = {
  create: Joi.object({
    nom: Joi.string().min(1).max(100).required()
  }),

  update: Joi.object({
    nom: Joi.string().min(1).max(100)
  }).min(1)
};

// Validation des zones (quartiers, rattachées à une ville)
const zoneSchemas = {
  create: Joi.object({
    nom: Joi.string().min(1).max(100).required(),
    villeId: baseSchemas.id.required()
  }),

  update: Joi.object({
    nom: Joi.string().min(1).max(100),
    villeId: baseSchemas.id
  }).min(1),

  search: Joi.object({
    villeId: baseSchemas.id
  })
};

// Validation des commerciaux terrain (fiches de référence, pas des comptes)
const commercialSchemas = {
  create: Joi.object({
    nom: Joi.string().min(1).max(100).required(),
    prenom: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    zoneId: baseSchemas.id.required(),
    isActive: Joi.boolean().default(true)
  }),

  update: Joi.object({
    nom: Joi.string().min(1).max(100),
    prenom: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    zoneId: baseSchemas.id,
    isActive: Joi.boolean()
  }).min(1),

  search: Joi.object({
    zoneId: baseSchemas.id,
    villeId: baseSchemas.id,
    isActive: Joi.boolean(),
    q: Joi.string().max(100)
  })
};

// Validation des comptes
const compteSchemas = {
  updateSolde: Joi.object({
    montant: baseSchemas.montant.required(),
    typeTransaction: Joi.string().valid('debit', 'credit', 'paiement', 'achat').required(),
    description: Joi.string().max(500).allow('', null),
    referenceType: Joi.string().max(50).allow(null).optional(),
    referenceId: Joi.number().integer().positive().allow(null).optional(),
    createFinancialMovement: Joi.boolean().optional(),
    boutiqueId: Joi.number().integer().positive().allow(null).optional()
  }),

  updateLimite: Joi.object({
    limiteCredit: baseSchemas.montant.required()
  }),

  search: Joi.object({
    q: Joi.string().max(100),
    soldeMin: baseSchemas.montant,
    soldeMax: baseSchemas.montant,
    enDepassement: Joi.boolean(),
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  })
};

// Validation du stock
const stockSchemas = {
  create: Joi.object({
    produitId: baseSchemas.id.required(),
    boutiqueId: baseSchemas.id, // Ajout du boutiqueId
    quantiteInitiale: Joi.number().min(0).precision(3).default(0)
  }),

  ajustement: Joi.object({
    produitId: baseSchemas.id.required(),
    changementQuantite: Joi.number().precision(3).required(),
    notes: Joi.string().max(500).allow('', null)
  }),

  search: Joi.object({
    alerteStock: Joi.boolean(),
    produitId: baseSchemas.id,
    boutiqueId: baseSchemas.id, // Ajout du boutiqueId
    search: Joi.string().max(100).allow('', null),
    category: Joi.string().max(50).allow('', null),
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  mouvements: Joi.object({
    q: Joi.string().max(100).allow(''),
    produitId: baseSchemas.id,
    boutiqueId: baseSchemas.id,
    typeMouvement: Joi.string().valid('achat', 'vente', 'ajustement', 'retour'),
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  bulkAdjust: Joi.object({
    ajustements: Joi.array().items(
      Joi.object({
        produitId: baseSchemas.id.required(),
        changementQuantite: Joi.number().precision(3).required(),
        notes: Joi.string().max(500).allow('', null)
      })
    ).min(1).max(50).required(),
    notes: Joi.string().max(500).allow('', null)
  }),

  createMouvement: Joi.object({
    produitId: baseSchemas.id.required(),
    boutiqueId: baseSchemas.id,
    typeMouvement: Joi.string().valid('achat', 'vente', 'ajustement', 'retour', 'transfert', 'perte', 'correction').required(),
    changementQuantite: Joi.number().precision(3).required(),
    notes: Joi.string().max(500).allow('', null),
    referenceId: baseSchemas.id.allow(null),
    typeReference: Joi.string().max(50).allow('', null)
  })
};

// Validation des commandes d'approvisionnement
const commandeApprovisionnementSchemas = {
  create: Joi.object({
    fournisseurId: baseSchemas.id.required(),
    boutiqueId: baseSchemas.id.allow(null),
    dateLivraisonPrevue: baseSchemas.date.allow(null),
    modePaiement: baseSchemas.modePaiement.default('credit'),
    tvaRecuperable: Joi.boolean().default(false),
    notes: Joi.string().max(500).allow('', null),
    details: Joi.array().items(
      Joi.object({
        produitId: baseSchemas.id.required(),
        quantiteCommandee: Joi.number().min(0.001).precision(3).required(),
        coutUnitaire: baseSchemas.montant.required()
      })
    ).min(1).required()
  }),

  update: Joi.object({
    dateLivraisonPrevue: baseSchemas.date.allow(null),
    modePaiement: baseSchemas.modePaiement,
    tvaRecuperable: Joi.boolean(),
    notes: Joi.string().max(500).allow('', null),
    statut: baseSchemas.statut
  }).min(1),

  reception: Joi.object({
    details: Joi.array().items(
      Joi.object({
        detailId: baseSchemas.id.required(),
        quantiteRecue: Joi.number().min(0).precision(3).required()
      })
    ).min(1).required(),
    modePaiement: baseSchemas.modePaiement.optional() // Permettre de changer le mode de paiement lors de la réception
  }),

  search: Joi.object({
    fournisseurId: baseSchemas.id,
    boutiqueId: baseSchemas.id,
    statut: baseSchemas.statut,
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date,
    search: Joi.string().max(100).allow('', null),
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  })
};

// Validation des ventes
const venteSchemas = {
  create: Joi.object({
    clientId: baseSchemas.id.allow(null),
    vendeurId: baseSchemas.id.allow(null),
    commercialId: baseSchemas.id.allow(null),
    boutiqueId: baseSchemas.id.allow(null),
    modePaiement: baseSchemas.modePaiement.default('comptant'),
    montantRemise: baseSchemas.montant.default(0),
    montantPaye: baseSchemas.montant.default(0),
    // true : l'excédent payé est ajouté au solde du client (pas de monnaie) au lieu d'être rendu
    resteVersSolde: Joi.boolean().default(false),
    montantTva: baseSchemas.montant.default(0),
    tauxTva: Joi.number().min(0).max(100).allow(null).default(null),
    dateVente: baseSchemas.date.allow(null),
    details: Joi.array().items(
      Joi.object({
        produitId: baseSchemas.id.required(),
        quantite: Joi.number().min(0.001).precision(3).required(),
        prixUnitaire: baseSchemas.montant.required(),
        prixAffiche: baseSchemas.montant.required(),
        remiseAppliquee: baseSchemas.montant.default(0),
        justificationRemise: Joi.string().max(500).allow('', null)
      })
    ).min(1).required()
  }),

  // Validation spécifique pour les remises
  validateDiscount: Joi.object({
    produitId: baseSchemas.id.required(),
    remiseAppliquee: baseSchemas.montant.required(),
    justificationRemise: Joi.string().max(500).allow('', null)
  }),

  update: Joi.object({
    clientId: baseSchemas.id.allow(null),
    modePaiement: baseSchemas.modePaiement,
    montantRemise: baseSchemas.montant,
    montantPaye: baseSchemas.montant,
    statut: Joi.string().valid('terminee', 'annulee')
  }).min(1),

  search: Joi.object({
    clientId: baseSchemas.id,
    vendeurId: baseSchemas.id,
    commercialId: baseSchemas.id,
    boutiqueId: baseSchemas.id,
    statut: Joi.string().valid('terminee', 'annulee'),
    modePaiement: baseSchemas.modePaiement,
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  analyticsProducts: Joi.object({
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date,
    categorieId: baseSchemas.id,
    limit: Joi.number().integer().min(1).max(200).default(50),
    includeServices: Joi.string().valid('true', 'false').default('true')
  }),

  cancelItems: Joi.object({
    detailIds: Joi.array().items(baseSchemas.id).min(1).required()
  }),

  replaceItem: Joi.object({
    detailId: baseSchemas.id.required(),
    produitId: baseSchemas.id.required(),
    quantite: Joi.number().min(0.001).precision(3).required(),
    remiseAppliquee: baseSchemas.montant.default(0),
    montantVerse: baseSchemas.montant.default(0)
  })
};

// Validation des paramètres de pagination
const paginationSchema = Joi.object({
  page: Joi.number().integer().min(1).default(1),
  limit: Joi.number().integer().min(1).max(100).default(20),
  sortBy: Joi.string().max(50),
  sortOrder: Joi.string().valid('asc', 'desc').default('asc')
});

// Validation des paramètres d'entreprise
const parametresEntrepriseSchemas = {
  create: Joi.object({
    nomEntreprise: Joi.string().min(1).max(100).required(),
    adresse: Joi.string().max(500).allow('', null),
    localisation: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    nuiRccm: Joi.string().max(50).allow('', null),
    logo: Joi.string().max(500).allow('', null),
    slogan: Joi.string().max(200).allow('', null),
    langueFacture: Joi.string().valid('fr', 'en', 'es').default('fr'),
    tauxTva: Joi.number().min(0).max(100).allow(null), // TVA en pourcentage (optionnel)
    separerCommandeEncaissement: Joi.boolean(),
    vendeursVoientToutesVentes: Joi.boolean()
  }),

  update: Joi.object({
    nomEntreprise: Joi.string().min(1).max(100),
    adresse: Joi.string().max(500).allow('', null),
    localisation: Joi.string().max(100).allow('', null),
    telephone: baseSchemas.telephone.allow('', null),
    email: baseSchemas.email.allow('', null),
    nuiRccm: Joi.string().max(50).allow('', null),
    logo: Joi.string().max(500).allow('', null),
    slogan: Joi.string().max(200).allow('', null),
    langueFacture: Joi.string().valid('fr', 'en', 'es').default('fr'),
    tauxTva: Joi.number().min(0).max(100).allow(null), // TVA en pourcentage (optionnel)
    separerCommandeEncaissement: Joi.boolean(),
    vendeursVoientToutesVentes: Joi.boolean()
  }).min(1)
};

// Validation du système d'impression
const printingSchemas = {
  generateReceipt: Joi.object({
    venteId: baseSchemas.id.required(),
    formatImpression: Joi.string().valid('thermal', 'a4', 'a5').default('thermal'),
    utilisateurId: baseSchemas.id.allow(null)
  }),

  reprint: Joi.object({
    formatImpression: Joi.string().valid('thermal', 'a4', 'a5').default('thermal'),
    motifReimpression: Joi.string().max(500).allow('', null),
    utilisateurId: baseSchemas.id.allow(null)
  }),

  searchReceipts: Joi.object({
    venteId: baseSchemas.id,
    numeroVente: Joi.string().max(50),
    numeroRecu: Joi.string().max(50),
    clientNom: Joi.string().max(100),
    formatImpression: Joi.string().valid('thermal', 'a4', 'a5'),
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  stats: Joi.object({
    dateDebut: baseSchemas.date,
    dateFin: baseSchemas.date
  })
};

// Validation des dates de péremption
const datePeremptionSchemas = {
  create: Joi.object({
    produitId: baseSchemas.id.required(),
    datePeremption: baseSchemas.date.required(),
    quantite: Joi.number().min(0).precision(3).required(),
    numeroLot: Joi.string().max(50).allow('', null),
    notes: Joi.string().max(500).allow('', null),
    boutiqueId: baseSchemas.id
  }),

  update: Joi.object({
    datePeremption: baseSchemas.date,
    quantite: Joi.number().min(0).precision(3),
    numeroLot: Joi.string().max(50).allow('', null),
    notes: Joi.string().max(500).allow('', null),
    estEpuise: Joi.boolean()
  }).min(1),

  search: Joi.object({
    produitId: baseSchemas.id,
    estPerime: Joi.boolean(),
    joursRestants: Joi.number().integer(),
    estEpuise: Joi.boolean(),
    boutiqueId: baseSchemas.id,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  }),

  alertes: Joi.object({
    niveauAlerte: Joi.string().valid('perime', 'critique', 'avertissement', 'attention', 'normal'),
    joursMax: Joi.number().integer().min(0).max(365).default(30),
    boutiqueId: baseSchemas.id,
    page: Joi.number().integer().min(1).default(1),
    limit: Joi.number().integer().min(1).max(100).default(20)
  })
};

// Validation des paramètres d'ID
const idParamSchema = Joi.object({
  id: baseSchemas.id.required()
});

module.exports = {
  baseSchemas,
  utilisateurSchemas,
  produitSchemas,
  clientSchemas,
  fournisseurSchemas,
  villeSchemas,
  zoneSchemas,
  commercialSchemas,
  compteSchemas,
  stockSchemas,
  commandeApprovisionnementSchemas,
  venteSchemas,
  parametresEntrepriseSchemas,
  printingSchemas,
  paginationSchema,
  idParamSchema,
  datePeremptionSchemas
};