/**
 * Routes pour la gestion des ventes
 * Gestion complète du système de ventes avec vérification de stock
 */

const { arrondirQte, stockSuffisant, montantLigne } = require('../utils/quantite');
const express = require('express');
const { appliquerFiltreDate, clauseDate, enMillisecondes } = require('../utils/filtre-date');
const { computeSaleSettlement } = require('../services/sale-settlement');
const { venteSchemas } = require('../validation/schemas');
const { validate, validateId, validatePagination } = require('../middleware/validation');
const { authenticateToken } = require('../middleware/auth');
const { buildSalesSearchConditions, generateSaleNumber } = require('../utils/transformers');
const { updateExpirationDatesAfterSale } = require('../utils/expiration-manager');
const { resolveBoutiqueId } = require('../utils/boutique-helper');

const SESSION_ORIGINE_FERMEE =
  "Opération impossible : la session de caisse qui a créé cette vente est clôturée. " +
  "Seule la session d'origine, tant qu'elle est ouverte, peut annuler ou échanger des articles.";

function sessionOrigineOuverte(session) {
  return !!session && session.isActive === true && !session.dateFermeture;
}

/** Session de caisse d'origine de la vente, relue dans la transaction ; erreur si clôturée ou absente. */
async function getOriginSessionOrThrow(db, vente) {
  const session = vente.sessionId ? await db.cashSession.findUnique({ where: { id: vente.sessionId } }) : null;
  if (!sessionOrigineOuverte(session)) {
    throw new Error(SESSION_ORIGINE_FERMEE);
  }
  return session;
}

/**
 * Remet en stock la quantité d'une ligne de vente annulée (produits physiques
 * uniquement) et journalise le mouvement.
 */
async function restoreStockForDetail(tx, vente, detail, note) {
  const produit = await tx.produit.findUnique({
    where: { id: detail.produitId },
    select: { estService: true }
  });

  if (produit?.estService) {
    console.log(`Service annulé: ${detail.produitId} - pas de restauration de stock`);
    return;
  }

  let stockInitial = 0;
  if (vente.boutiqueId) {
    const stockBoutique = await tx.stockBoutique.findUnique({
      where: { boutiqueId_produitId: { boutiqueId: vente.boutiqueId, produitId: detail.produitId } }
    });
    stockInitial = stockBoutique?.quantiteDisponible || 0;
    if (stockBoutique) {
      await tx.stockBoutique.update({
        where: { id: stockBoutique.id },
        data: { quantiteDisponible: { increment: detail.quantite } }
      });
    }
  } else {
    const stock = await tx.stock.findUnique({ where: { produitId: detail.produitId } });
    stockInitial = stock?.quantiteDisponible || 0;
    await tx.stock.update({
      where: { produitId: detail.produitId },
      data: { quantiteDisponible: { increment: detail.quantite } }
    });
  }

  await tx.mouvementStock.create({
    data: {
      produitId: detail.produitId,
      boutiqueId: vente.boutiqueId || null,
      typeMouvement: 'retour',
      changementQuantite: detail.quantite,
      stockInitial,
      stockFinal: arrondirQte(stockInitial + detail.quantite),
      notes: note,
      referenceId: vente.id,
      typeReference: 'vente_annulee'
    }
  });
}

/**
 * Règle une valeur TTC "libérée" sur une vente (articles annulés ou remplacés
 * par un moins cher). On réduit d'abord la dette de la vente (rien à
 * rembourser) ; seul l'excédent — déjà payé pour une valeur qui n'est plus
 * due — est restitué, avance en premier (recréditée au compte), puis espèces
 * depuis la caisse ouverte. Écrit le compte client et le mouvement de caisse
 * mais NE met PAS à jour la vente : l'appelant applique les montants renvoyés.
 */
async function settleReleasedValue(tx, vente, valeur, { req, description, transactionDetail, referenceType }) {
  const debtReduction = Math.min(vente.montantRestant, valeur);
  const excedent = valeur - debtReduction;
  const avanceRestituee = Math.min(vente.avanceUtilisee, excedent);
  const remboursementEspeces = excedent - avanceRestituee;

  let compteClientMaj = null;
  const creditARestituer = debtReduction + avanceRestituee;
  if (vente.clientId && creditARestituer > 0) {
    const compteClient = await tx.compteClient.findUnique({ where: { clientId: vente.clientId } });
    if (compteClient) {
      const nouveauSolde = compteClient.soldeActuel + creditARestituer;
      compteClientMaj = await tx.compteClient.update({
        where: { clientId: vente.clientId },
        data: { soldeActuel: nouveauSolde }
      });

      await tx.transactionCompte.create({
        data: {
          typeCompte: 'client',
          compteId: compteClient.id,
          typeTransaction: 'annulation',
          typeTransactionDetail: transactionDetail,
          montant: creditARestituer,
          description,
          referenceType,
          referenceId: vente.id,
          venteId: vente.id,
          venteReference: vente.numeroVente,
          soldeApres: nouveauSolde
        }
      });
    }
  }

  let cancelMovementCreated = null;
  let sessionCorrigee = null;
  if (remboursementEspeces > 0) {
    const sessionOuverte = await getOriginSessionOrThrow(tx, vente);

    cancelMovementCreated = await tx.cashMovement.create({
      data: {
        caisseId: sessionOuverte.caisseId,
        sessionId: sessionOuverte.id,
        boutiqueId: sessionOuverte.boutiqueId || vente.boutiqueId || null,
        type: 'annulation_vente',
        montant: -remboursementEspeces,
        description,
        utilisateurId: req.user?.id || null,
        metadata: JSON.stringify({
          categorie: 'annulation_vente',
          referenceType,
          referenceId: vente.id,
          venteReference: vente.numeroVente,
          montantOriginal: remboursementEspeces
        })
      }
    });

    const soldeCourant = sessionOuverte.soldeAttendu != null
      ? sessionOuverte.soldeAttendu
      : sessionOuverte.soldeOuverture;

    sessionCorrigee = await tx.cashSession.update({
      where: { id: sessionOuverte.id },
      data: { soldeAttendu: soldeCourant - remboursementEspeces }
    });

    await tx.cashRegister.update({
      where: { id: sessionOuverte.caisseId },
      data: { soldeActuel: { decrement: remboursementEspeces } }
    });
  }

  return {
    debtReduction,
    avanceRestituee,
    remboursementEspeces,
    nouveauMontantPaye: vente.montantPaye - (avanceRestituee + remboursementEspeces),
    nouveauMontantRestant: Math.max(0, vente.montantRestant - debtReduction),
    nouvelleAvanceUtilisee: vente.avanceUtilisee - avanceRestituee,
    compteClientMaj,
    cancelMovementCreated,
    sessionCorrigee
  };
}

function createSalesRouter({ prisma, authService, syncService }) {
  const router = express.Router();

  // Middleware d'authentification pour toutes les routes
  router.use(authenticateToken(authService));

  /**
   * POST /sales/validate-discount
   * Valider une remise avant application
   */
  router.post('/validate-discount',
    validate(venteSchemas.validateDiscount, 'body'),
    async (req, res) => {
      try {
        const { produitId, remiseAppliquee, justificationRemise } = req.body;

        // Récupérer les informations du produit
        const produit = await prisma.produit.findUnique({
          where: { id: produitId },
          select: {
            id: true,
            nom: true,
            reference: true,
            prixUnitaire: true,
            remiseMaxAutorisee: true
          }
        });

        if (!produit) {
          return res.status(404).json({
            success: false,
            message: 'Produit non trouvé'
          });
        }

        // Vérifier la remise
        const isValid = remiseAppliquee <= produit.remiseMaxAutorisee;
        const prixFinal = produit.prixUnitaire - remiseAppliquee;

        res.json({
          success: true,
          data: {
            isValid,
            produit: {
              id: produit.id,
              nom: produit.nom,
              reference: produit.reference,
              prixUnitaire: produit.prixUnitaire
            },
            remise: {
              appliquee: remiseAppliquee,
              maxAutorisee: produit.remiseMaxAutorisee,
              justification: justificationRemise
            },
            prixFinal,
            message: isValid 
              ? 'Remise autorisée' 
              : `Remise trop élevée. Maximum autorisé: ${produit.remiseMaxAutorisee} FCFA`
          }
        });
      } catch (error) {
        console.error('Erreur lors de la validation de la remise:', error);
        res.status(500).json({
          success: false,
          message: 'Erreur lors de la validation de la remise'
        });
      }
    }
  );

  /**
   * GET /sales
   * Liste des ventes avec recherche et pagination
   */
  router.get('/',
    validate(venteSchemas.search, 'query'),
    validatePagination,
    async (req, res) => {
      try {
        console.log('🔍 [SALES API] Requête reçue');
        console.log('   - Query params:', JSON.stringify(req.query));
        console.log('   - User:', req.user?.nomUtilisateur || 'inconnu');
        
        const { page = 1, limit = 20, dateDebut, dateFin, ...otherParams } = req.query;
        const skip = (page - 1) * limit;

        // Sécurité : un utilisateur non-admin ne doit voir que ses propres
        // ventes, sauf si l'admin a activé "les vendeurs voient toutes les
        // ventes" dans les paramètres d'entreprise. Avant cette vérification,
        // cette restriction n'existait que côté Flutter (contournable via un
        // appel API direct) — on la fait maintenant respecter ici, avant le
        // branchement ci-dessous, car les deux chemins de lecture (SQL brut
        // avec filtre date / Prisma sans filtre date) partagent `otherParams`.
        if (req.user?.id) {
          const [fullUser, companySettings] = await Promise.all([
            prisma.utilisateur.findUnique({ where: { id: req.user.id }, include: { role: true } }),
            prisma.parametresEntreprise.findFirst()
          ]);
          const isAdmin = !!fullUser?.role?.isAdmin;
          const vendeursVoientTout = !!companySettings?.vendeursVoientToutesVentes;
          if (!isAdmin && !vendeursVoientTout) {
            otherParams.vendeurId = req.user.id;
          }
        }

        // Si on a des filtres de date, utiliser une requête SQL brute pour éviter les problèmes de timezone
        if (dateDebut || dateFin) {
          console.log('📅 [SALES ROUTE] Utilisation de requête SQL brute pour filtrage par date');
          
          // Construire les autres conditions
          const conditions = buildSalesSearchConditions(otherParams);
          
          // Construire la clause WHERE SQL pour les dates
          let dateWhereClause = '';
          const params = [];
          
          if (dateDebut) {
            // Le paramètre peut être une string ou un objet Date
            let dateStr = String(dateDebut);
            
            // Si c'est un format ISO avec T, extraire les composants
            const isoMatch = dateStr.match(/(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/);
            if (isoMatch) {
              // SQLite stocke les dates en format ISO, donc on doit comparer avec ce format
              // Convertir la date locale en ISO UTC pour la comparaison
              const d = new Date(parseInt(isoMatch[1]), parseInt(isoMatch[2]) - 1, parseInt(isoMatch[3]), 
                                parseInt(isoMatch[4]), parseInt(isoMatch[5]), parseInt(isoMatch[6]));
              const dateISO = d.toISOString();
              dateWhereClause += ` AND ${enMillisecondes('date_vente')} >= ?`;
              params.push(new Date(dateISO).getTime());
              console.log('📅 [SQL] dateDebut (ISO):', dateISO);
            } else {
              // Sinon, essayer de parser comme Date et formater en ISO
              const d = new Date(dateDebut);
              const dateISO = d.toISOString();
              dateWhereClause += ` AND ${enMillisecondes('date_vente')} >= ?`;
              params.push(new Date(dateISO).getTime());
              console.log('📅 [SQL] dateDebut (parsed ISO):', dateISO);
            }
          }
          
          if (dateFin) {
            let dateStr = String(dateFin);
            
            const isoMatch = dateStr.match(/(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/);
            if (isoMatch) {
              const d = new Date(parseInt(isoMatch[1]), parseInt(isoMatch[2]) - 1, parseInt(isoMatch[3]), 
                                parseInt(isoMatch[4]), parseInt(isoMatch[5]), parseInt(isoMatch[6]));
              const dateISO = d.toISOString();
              dateWhereClause += ` AND ${enMillisecondes('date_vente')} <= ?`;
              params.push(new Date(dateISO).getTime());
              console.log('📅 [SQL] dateFin (ISO):', dateISO);
            } else {
              const d = new Date(dateFin);
              const dateISO = d.toISOString();
              dateWhereClause += ` AND ${enMillisecondes('date_vente')} <= ?`;
              params.push(new Date(dateISO).getTime());
              console.log('📅 [SQL] dateFin (parsed ISO):', dateISO);
            }
          }
          
          // Construire la clause WHERE complète
          let whereClause = '1=1' + dateWhereClause;
          
          // Ajouter les autres conditions (utiliser les noms de colonnes mappés)
          if (conditions.clientId) {
            whereClause += ' AND client_id = ?';
            params.push(conditions.clientId);
          }
          if (conditions.vendeurId) {
            whereClause += ' AND vendeur_id = ?';
            params.push(conditions.vendeurId);
          }
          if (conditions.commercialId) {
            whereClause += ' AND commercial_id = ?';
            params.push(conditions.commercialId);
          }
          if (conditions.statut) {
            whereClause += ' AND statut = ?';
            params.push(conditions.statut);
          }
          if (conditions.modePaiement) {
            whereClause += ' AND mode_paiement = ?';
            params.push(conditions.modePaiement);
          }
          if (conditions.boutiqueId) {
            whereClause += ' AND boutique_id = ?';
            params.push(conditions.boutiqueId);
          }
          
          console.log('📅 [SQL] WHERE clause:', whereClause);
          console.log('📅 [SQL] Params:', params);
          
          // DEBUG: Voir toutes les dates de vente pour comprendre le format
          const allDates = await prisma.$queryRawUnsafe(
            `SELECT id, date_vente FROM ventes WHERE boutique_id = ? ORDER BY id DESC LIMIT 5`,
            conditions.boutiqueId || 7
          );
          console.log('📅 [DEBUG] Dernières dates de vente:', allDates);
          
          // Exécuter la requête SQL brute (table name: ventes)
          // CORRECTION: Tri par ID DESC au lieu de date_vente DESC pour éviter le tri alphabétique
          const ventesRaw = await prisma.$queryRawUnsafe(
            `SELECT * FROM ventes WHERE ${whereClause} ORDER BY id DESC LIMIT ? OFFSET ?`,
            ...params,
            parseInt(limit),
            skip
          );
          
          const totalRaw = await prisma.$queryRawUnsafe(
            `SELECT COUNT(*) as count FROM ventes WHERE ${whereClause}`,
            ...params
          );
          
          // SQLite retourne BigInt, il faut le convertir en Number
          const total = Number(totalRaw[0].count);
          
          console.log('📅 [SQL] Résultats trouvés:', ventesRaw.length);
          
          // Enrichir les ventes avec les relations
          const ventes = await Promise.all(
            ventesRaw.map(async (vente) => {
              return await prisma.vente.findUnique({
                where: { id: vente.id },
                include: {
                  client: {
                    select: { id: true, nom: true, prenom: true, telephone: true, adresse: true, nui: true, rccm: true }
                  },
                  vendeur: {
                    select: { id: true, nomUtilisateur: true }
                  },
                  session: { select: { id: true, isActive: true, dateFermeture: true } },
                  commercial: {
                    select: {
                      id: true, nom: true, prenom: true,
                      zone: { select: { id: true, nom: true, ville: { select: { id: true, nom: true } } } }
                    }
                  },
                  details: {
                    include: {
                      produit: {
                        select: { id: true, nom: true, reference: true, prixAchat: true, cump: true }
                      }
                    }
                  }
                }
              });
            })
          );
          
          res.json({
            success: true,
            data: ventes,
            pagination: {
              page: parseInt(page),
              limit: parseInt(limit),
              total,
              pages: Math.ceil(total / limit)
            }
          });
        } else {
          // Pas de filtre de date, utiliser la méthode normale
          const conditions = buildSalesSearchConditions(otherParams);

          // CORRECTION: Tri par ID DESC au lieu de dateVente DESC pour éviter le tri alphabétique
          const [ventes, total] = await Promise.all([
            prisma.vente.findMany({
              where: conditions,
              include: {
                client: {
                  select: { id: true, nom: true, prenom: true, telephone: true, adresse: true, nui: true, rccm: true }
                },
                vendeur: {
                  select: { id: true, nomUtilisateur: true }
                },
                session: { select: { id: true, isActive: true, dateFermeture: true } },
                commercial: {
                  select: {
                    id: true, nom: true, prenom: true,
                    zone: { select: { id: true, nom: true, ville: { select: { id: true, nom: true } } } }
                  }
                },
                details: {
                  include: {
                    produit: {
                      select: { id: true, nom: true, reference: true, prixAchat: true, cump: true }
                    }
                  }
                }
              },
              orderBy: { id: 'desc' },
              skip,
              take: parseInt(limit)
            }),
            prisma.vente.count({ where: conditions })
          ]);

          res.json({
            success: true,
            data: ventes,
            pagination: {
              page: parseInt(page),
              limit: parseInt(limit),
              total,
              pages: Math.ceil(total / limit)
            }
          });
        }
      } catch (error) {
        console.error('❌ ====== ERREUR GET /SALES ======');
        console.error('Type:', error.constructor.name);
        console.error('Message:', error.message);
        console.error('Code:', error.code);
        console.error('Stack:', error.stack);
        console.error('Query params:', req.query);
        console.error('User:', req.user);
        console.error('=====================================');
        res.status(500).json({
          success: false,
          message: 'Erreur lors de la récupération des ventes',
          error: process.env.NODE_ENV === 'development' ? error.message : undefined
        });
      }
    }
  );

  /**
   * GET /sales/analytics/products
   * Analyse des ventes par produit sur une période définie
   * Retourne les produits triés par chiffre d'affaires décroissant
   */
  router.get('/analytics/products',
    validate(venteSchemas.analyticsProducts, 'query'),
    async (req, res) => {
      try {
        const { 
          dateDebut, 
          dateFin, 
          categorieId, 
          limit = 50,
          includeServices = true 
        } = req.query;

        // Construire les conditions de filtrage
        const whereConditions = {
          statut: { not: 'annulee' }, // Exclure les ventes annulées
        };

        // Filtrage par période
        // (filtre fiable : les dates peuvent être stockées en texte dans SQLite, voir utils/filtre-date.js)
        await appliquerFiltreDate(prisma, whereConditions, { table: 'ventes', colonne: 'date_vente', champ: 'dateVente' }, {
          gte: dateDebut ? new Date(dateDebut) : undefined,
          lte: dateFin ? new Date(dateFin) : undefined,
        });

        // Construire les conditions pour les produits
        const produitConditions = {};
        if (categorieId) {
          produitConditions.categorieId = parseInt(categorieId);
        }
        if (includeServices === 'false') {
          produitConditions.estService = false;
        }

        // CORRECTION FINALE: Calculer le chiffre d'affaires réel par produit
        // Récupérer toutes les ventes avec leurs détails pour un calcul précis
        const ventesAvecDetails = await prisma.vente.findMany({
          where: whereConditions,
          select: {
            id: true,
            sousTotal: true,
            montantTotal: true,
            details: {
              where: {
                annule: false,
                ...(produitConditions.categorieId || produitConditions.estService !== undefined ? { produit: produitConditions } : {})
              },
              select: {
                produitId: true,
                quantite: true,
                prixTotal: true
              }
            }
          }
        });

        // Calculer les statistiques par produit avec le ratio de remise correct
        const statsParProduit = new Map();
        
        ventesAvecDetails.forEach(vente => {
          // Calculer le ratio de remise pour cette vente
          const ratioRemise = vente.sousTotal > 0 ? vente.montantTotal / vente.sousTotal : 1;
          
          vente.details.forEach(detail => {
            const produitId = detail.produitId;
            const chiffreAffairesReel = detail.prixTotal * ratioRemise;
            
            if (!statsParProduit.has(produitId)) {
              statsParProduit.set(produitId, {
                quantiteVendue: 0,
                chiffreAffaires: 0,
                nombreTransactions: 0
              });
            }
            
            const stats = statsParProduit.get(produitId);
            stats.quantiteVendue += detail.quantite;
            stats.chiffreAffaires += chiffreAffairesReel;
            stats.nombreTransactions += 1;
          });
        });

        // Convertir en format attendu pour la suite du code
        const ventesData = Array.from(statsParProduit.entries()).map(([produitId, stats]) => ({
          produitId: parseInt(produitId),
          _sum: {
            quantite: stats.quantiteVendue,
            prixTotal: stats.chiffreAffaires // Utiliser le CA réel calculé
          },
          _count: {
            id: stats.nombreTransactions
          }
        }));

        // Enrichir avec les informations des produits
        const produitsAnalytics = await Promise.all(
          ventesData.map(async (data) => {
            const produit = await prisma.produit.findUnique({
              where: { id: data.produitId },
              include: {
                categorie: {
                  select: { id: true, nom: true }
                }
              }
            });

            if (!produit) return null;

            const quantiteVendue = data._sum.quantite || 0;
            const chiffreAffaires = data._sum.prixTotal || 0; // Maintenant c'est le CA réel
            const nombreTransactions = data._count.id || 0;
            const prixMoyenVente = quantiteVendue > 0 ? chiffreAffaires / quantiteVendue : 0;

            // Calculer le pourcentage de marge si prix d'achat disponible
            let margeUnitaire = 0;
            let pourcentageMarge = 0;
            if (produit.prixAchat && produit.prixAchat > 0) {
              margeUnitaire = prixMoyenVente - produit.prixAchat;
              pourcentageMarge = (margeUnitaire / prixMoyenVente) * 100;
            }

            return {
              produit: {
                id: produit.id,
                nom: produit.nom,
                reference: produit.reference,
                prixUnitaire: produit.prixUnitaire,
                prixAchat: produit.prixAchat,
                estService: produit.estService,
                categorie: produit.categorie
              },
              statistiques: {
                quantiteVendue,
                chiffreAffaires,
                nombreTransactions,
                prixMoyenVente: Math.round(prixMoyenVente * 100) / 100,
                margeUnitaire: Math.round(margeUnitaire * 100) / 100,
                pourcentageMarge: Math.round(pourcentageMarge * 100) / 100
              }
            };
          })
        );

        // Filtrer les résultats null et trier par chiffre d'affaires décroissant
        const resultats = produitsAnalytics
          .filter(item => item !== null)
          .sort((a, b) => b.statistiques.chiffreAffaires - a.statistiques.chiffreAffaires)
          .slice(0, parseInt(limit));

        // Calculer les statistiques globales
        const statistiquesGlobales = {
          nombreProduitsVendus: resultats.length,
          chiffreAffairesTotal: resultats.reduce((sum, item) => sum + item.statistiques.chiffreAffaires, 0),
          quantiteTotaleVendue: resultats.reduce((sum, item) => sum + item.statistiques.quantiteVendue, 0),
          nombreTransactionsTotal: resultats.reduce((sum, item) => sum + item.statistiques.nombreTransactions, 0)
        };

        // Identifier les produits à faible performance (bottom 20%)
        const seuilFaiblePerformance = Math.ceil(resultats.length * 0.2);
        const produitsFaiblePerformance = resultats.slice(-seuilFaiblePerformance);

        res.json({
          success: true,
          data: {
            periode: {
              dateDebut: dateDebut || null,
              dateFin: dateFin || null
            },
            filtres: {
              categorieId: categorieId ? parseInt(categorieId) : null,
              includeServices: includeServices !== 'false'
            },
            statistiquesGlobales,
            produits: resultats,
            produitsAFaiblePerformance: produitsFaiblePerformance.map(p => ({
              ...p,
              recommandation: 'Analyser les raisons de la faible performance et envisager des actions correctives'
            }))
          },
          message: 'Analyse des ventes par produit récupérée avec succès'
        });

      } catch (error) {
        console.error('Erreur lors de l\'analyse des ventes par produit:', error);
        res.status(500).json({
          success: false,
          message: 'Erreur lors de l\'analyse des ventes par produit'
        });
      }
    }
  );

  /**
   * GET /sales/:id
   * Détails d'une vente spécifique
   */
  router.get('/:id',
    validateId,
    async (req, res) => {
      try {
        const { id } = req.params;

        const vente = await prisma.vente.findUnique({
          where: { id: parseInt(id) },
          include: {
            client: true,
            vendeur: {
              select: { id: true, nomUtilisateur: true }
            },
            commercial: {
              select: {
                id: true, nom: true, prenom: true,
                zone: { select: { id: true, nom: true, ville: { select: { id: true, nom: true } } } }
              }
            },
            details: {
              include: {
                produit: {
                  select: {
                    id: true,
                    nom: true,
                    reference: true,
                    prixUnitaire: true,
                    prixAchat: true,
                    cump: true
                  }
                }
              }
            }
          }
        });

        if (!vente) {
          return res.status(404).json({
            success: false,
            message: 'Vente non trouvée'
          });
        }

        res.json({
          success: true,
          data: vente
        });
      } catch (error) {
        console.error('Erreur lors de la récupération de la vente:', error);
        res.status(500).json({
          success: false,
          message: 'Erreur lors de la récupération de la vente'
        });
      }
    }
  );  /**
  
 * POST /sales
   * Créer une nouvelle vente avec vérification de stock
   */
  router.post('/',
    validate(venteSchemas.create, 'body'),
    async (req, res) => {
      try {
        // Extraire boutiqueId depuis le body, header ou query params
        const boutiqueIdFromRequest = req.body.boutiqueId || 
                                     req.headers['x-boutique-id'] || 
                                     req.query.boutiqueId;

        console.log('🏪 [Sales] boutiqueId reçu:', {
          body: req.body.boutiqueId,
          header: req.headers['x-boutique-id'],
          query: req.query.boutiqueId,
          final: boutiqueIdFromRequest
        });

        const { clientId, commercialId, modePaiement, montantRemise, montantPaye, montantTva, tauxTva, details, dateVente, resteVersSolde } = req.body;
        const boutiqueId = boutiqueIdFromRequest;

        // DEBUG: Log des données reçues
        console.log('📥 Données reçues pour création vente:');
        console.log(`   - clientId: ${clientId}`);
        console.log(`   - modePaiement: ${modePaiement}`);
        console.log(`   - montantRemise: ${montantRemise}`);
        console.log(`   - montantTva: ${montantTva}`);
        console.log(`   - tauxTva: ${tauxTva}`);
        console.log(`   - montantPaye: ${montantPaye} (type: ${typeof montantPaye})`);
        console.log(`   - dateVente: ${dateVente}`);
        console.log(`   - nombre de détails: ${details?.length}`);

        // Vérifier les privilèges d'antidatage si une date personnalisée est fournie
        if (dateVente) {
          const customDate = new Date(dateVente);
          const today = new Date();
          today.setHours(0, 0, 0, 0);
          customDate.setHours(0, 0, 0, 0);

          // Si la date est antérieure à aujourd'hui, vérifier les privilèges
          if (customDate < today) {
            const user = req.user;
            if (!user) {
              return res.status(401).json({
                success: false,
                message: 'Utilisateur non authentifié'
              });
            }

            // Récupérer les informations complètes de l'utilisateur avec son rôle
            const fullUser = await prisma.utilisateur.findUnique({
              where: { id: user.id },
              include: {
                role: true
              }
            });

            if (!fullUser) {
              return res.status(401).json({
                success: false,
                message: 'Utilisateur non trouvé'
              });
            }

            // Vérifier si l'utilisateur a le privilège d'antidatage
            let hasBackdatePrivilege = false;

            // Les admins ont automatiquement tous les privilèges
            if (fullUser.role && fullUser.role.isAdmin) {
              hasBackdatePrivilege = true;
            } else if (fullUser.role && fullUser.role.privileges) {
              // Parser les privilèges JSON
              try {
                const privileges = JSON.parse(fullUser.role.privileges);
                hasBackdatePrivilege = privileges.sales && privileges.sales.includes('BACKDATE');
              } catch (e) {
                console.error('Erreur parsing privilèges:', e);
                hasBackdatePrivilege = false;
              }
            }

            console.log(`🔐 Vérification privilège BACKDATE pour ${fullUser.nomUtilisateur}:`);
            console.log(`   - Est admin: ${fullUser.role?.isAdmin}`);
            console.log(`   - Privilèges: ${fullUser.role?.privileges}`);
            console.log(`   - A privilège BACKDATE: ${hasBackdatePrivilege}`);

            if (!hasBackdatePrivilege) {
              return res.status(403).json({
                success: false,
                message: 'Vous n\'avez pas l\'autorisation d\'antidater les ventes'
              });
            }
          }
        }

        // Vérifier les remises autorisées et la disponibilité du stock
        const stockChecks = await Promise.all(
          details.map(async (detail) => {
            // D'abord, récupérer les informations du produit
            const produit = await prisma.produit.findUnique({
              where: { id: detail.produitId },
              select: { 
                id: true, 
                nom: true, 
                reference: true, 
                estService: true,
                remiseMaxAutorisee: true,
                prixUnitaire: true
              }
            });

            if (!produit) {
              throw new Error(`Produit ${detail.produitId} non trouvé`);
            }

            // Vérifier la remise autorisée
            const remiseAppliquee = detail.remiseAppliquee || 0;
            if (remiseAppliquee > produit.remiseMaxAutorisee) {
              throw new Error(
                `Remise non autorisée pour ${produit.nom} (${produit.reference}). ` +
                `Maximum autorisé: ${produit.remiseMaxAutorisee} FCFA, Demandé: ${remiseAppliquee} FCFA`
              );
            }

            // Vérifier que le prix affiché est cohérent (peut être majoré)
            // Pour les majorations, le prix affiché peut être supérieur au prix système
            if (detail.prixAffiche < produit.prixUnitaire && detail.remiseAppliquee === 0) {
              throw new Error(
                `Prix affiché incorrect pour ${produit.nom}. ` +
                `Prix système: ${produit.prixUnitaire} FCFA, Prix affiché: ${detail.prixAffiche} FCFA`
              );
            }

            // Vérifier que le prix unitaire final est cohérent
            const prixAttendu = detail.prixAffiche - remiseAppliquee;
            
            // Pour les majorations (quand prixAffiche > prix système et remise = 0)
            const isMajoration = detail.prixAffiche > produit.prixUnitaire && remiseAppliquee === 0;
            
            if (!isMajoration && Math.abs(detail.prixUnitaire - prixAttendu) > 0.01) {
              throw new Error(
                `Prix final incohérent pour ${produit.nom}. ` +
                `Attendu: ${prixAttendu} FCFA, Reçu: ${detail.prixUnitaire} FCFA`
              );
            }
            
            // Pour les majorations, vérifier que prixUnitaire = prixAffiche
            if (isMajoration && Math.abs(detail.prixUnitaire - detail.prixAffiche) > 0.01) {
              throw new Error(
                `Prix majoré incohérent pour ${produit.nom}. ` +
                `Prix affiché: ${detail.prixAffiche} FCFA, Prix unitaire: ${detail.prixUnitaire} FCFA`
              );
            }

            // Si c'est un service, pas besoin de vérifier le stock
            if (produit.estService) {
              return { 
                stock: null, 
                detail, 
                produit,
                isService: true 
              };
            }

            // Pour les produits physiques, vérifier le stock
            // Si boutiqueId fourni → vérifier StockBoutique, sinon Stock global
            let stock;
            if (boutiqueId) {
              const boutiqueIdInt = parseInt(boutiqueId);
              stock = await prisma.stockBoutique.findUnique({
                where: { boutiqueId_produitId: { boutiqueId: boutiqueIdInt, produitId: detail.produitId } },
                include: { produit: { select: { nom: true, reference: true } } }
              });
              if (stock) stock._isBoutiqueStock = true;
            } else {
              stock = await prisma.stock.findUnique({
                where: { produitId: detail.produitId },
                include: { produit: { select: { nom: true, reference: true } } }
              });
            }

            if (!stock) {
              throw new Error(`Produit physique ${detail.produitId} non trouvé en stock`);
            }

            if (!stockSuffisant(stock.quantiteDisponible, detail.quantite)) {
              throw new Error(
                `Stock insuffisant pour ${stock.produit.nom} (${stock.produit.reference}). ` +
                `Disponible: ${stock.quantiteDisponible}, Demandé: ${detail.quantite}`
              );
            }

            return { 
              stock, 
              detail, 
              produit,
              isService: false 
            };
          })
        );

        // Calculer le montant total de la vente
        const montantVente = details.reduce((total, detail) => {
          return total + montantLigne(detail.quantite, detail.prixUnitaire);
        }, 0);

        const montantVenteNet = montantVente - (montantRemise || 0);
        const montantTvaVal = montantTva || 0;
        const montantVenteTotal = montantVenteNet + montantTvaVal; // HT - remise + TVA = TTC

        // Solde du compte client AVANT la vente (signé : < 0 dette, > 0 avance)
        let soldeClientAvant = 0;
        if (clientId) {
          const compteClient = await prisma.compteClient.findUnique({
            where: { clientId },
            include: { client: { select: { nom: true, prenom: true } } }
          });
          if (compteClient) {
            soldeClientAvant = parseFloat(compteClient.soldeActuel) || 0;
            console.log(`Client ${compteClient.client.nom} : solde avant vente = ${soldeClientAvant} FCFA`);
          }
        }

        // Règlement de la vente : dette, avance utilisée, monnaie ou reste ajouté au solde.
        // (calcul pur et testé : services/sale-settlement.js)
        const montantVerse = montantPaye || 0;
        const reglement = computeSaleSettlement({
          soldeAvant: soldeClientAvant,
          montantVenteTotal,
          montantVerse,
          resteVersSolde: !!resteVersSolde,
          hasClient: !!clientId
        });
        const {
          dettePrecedente,
          avanceUtilisee,
          montantTotalAPayer,
          monnaieARendre,
          ajouteAuSolde,
          especesConservees,
          montantRestant,
          montantPayePourCetteVente
        } = reglement;
        const modeDeTermine = reglement.mode;

        console.log(`Mode de paiement déterminé: ${modeDeTermine}`);
        console.log(`Espèces données: ${montantVerse} FCFA | avance utilisée: ${avanceUtilisee} FCFA`);
        console.log(`Montant restant: ${montantRestant} FCFA`);
        console.log(`Monnaie à rendre: ${monnaieARendre} FCFA | ajouté au solde: ${ajouteAuSolde} FCFA`);
        console.log(`Espèces conservées en caisse: ${especesConservees} FCFA`);
        console.log(`💰 Montant payé pour cette vente (reçu): ${montantPayePourCetteVente} FCFA`);

        // Générer le numéro de vente
        const numeroVente = await generateSaleNumber(prisma);

        // Créer la vente dans une transaction avec timeout augmenté
        const result = await prisma.$transaction(async (tx) => {
          // Récupérer la session active de l'utilisateur connecté (filtrée par boutique)
          const sessionWhere = {
            utilisateurId: req.user.id,
            isActive: true,
            dateFermeture: null
          };
          let compteClientToSync = null;
          let createdTransactionIds = [];
          if (boutiqueId) sessionWhere.boutiqueId = parseInt(boutiqueId);

          const activeSession = await tx.cashSession.findFirst({
            where: sessionWhere
          });

          const sessionId = activeSession ? activeSession.id : null;
          
          if (!activeSession) {
            console.log('⚠️ Aucune session active trouvée - la vente sera créée sans session');
          } else {
            console.log(`✅ Session active trouvée: ID ${activeSession.id}`);
          }

          // Zone/ville du commercial FIGÉES au moment de cette vente (pas
          // recalculées à la lecture) : sinon une réaffectation ultérieure
          // du commercial réécrirait silencieusement l'historique du
          // rapport par zone/ville. Voir commercial-report.js.
          let zoneIdVente = null;
          let villeIdVente = null;
          if (commercialId) {
            const commercialActuel = await tx.commercial.findUnique({
              where: { id: commercialId },
              select: { zoneId: true, zone: { select: { villeId: true } } }
            });
            if (commercialActuel) {
              zoneIdVente = commercialActuel.zoneId;
              villeIdVente = commercialActuel.zone.villeId;
            }
          }

          // Créer la vente avec la logique automatique
          // SOLUTION 2: Toutes les ventes sont marquées "terminee"
          // Le compte client gère les dettes, pas le statut de la vente
          const nouvelleVente = await tx.vente.create({
            data: {
              numeroVente,
              ...(clientId ? { client: { connect: { id: clientId } } } : {}),
              ...(sessionId ? { session: { connect: { id: sessionId } } } : {}),
              ...(req.user?.id ? { vendeur: { connect: { id: req.user.id } } } : {}),
              ...(commercialId ? { commercial: { connect: { id: commercialId } } } : {}),
              ...(zoneIdVente ? { zone: { connect: { id: zoneIdVente } } } : {}),
              ...(villeIdVente ? { ville: { connect: { id: villeIdVente } } } : {}),
              ...(boutiqueId ? { boutique: { connect: { id: parseInt(boutiqueId) } } } : {}),
              modePaiement: modeDeTermine,
              sousTotal: montantVente,
              montantRemise: montantRemise || 0,
              montantTva: montantTvaVal,
              tauxTva: tauxTva || null,
              montantTotal: montantVenteTotal, // Montant TTC (HT - remise + TVA)
              montantPaye: montantPayePourCetteVente,
              montantRestant: Math.max(0, montantVenteTotal - montantPayePourCetteVente),
              avanceUtilisee: avanceUtilisee, // Stocker l'avance utilisée
              statut: 'terminee',
              dateVente: dateVente ? new Date(dateVente) : new Date(),
              details: {
                create: details.map(detail => ({
                  produitId: detail.produitId,
                  quantite: detail.quantite,
                  prixUnitaire: detail.prixUnitaire,
                  prixAffiche: detail.prixAffiche,
                  remiseAppliquee: detail.remiseAppliquee || 0,
                  justificationRemise: detail.justificationRemise || null,
                  prixTotal: montantLigne(detail.quantite, detail.prixUnitaire)
                }))
              }
            },
            include: {
              client: true,
              commercial: {
                select: {
                  id: true, nom: true, prenom: true,
                  zone: { select: { id: true, nom: true, ville: { select: { id: true, nom: true } } } }
                }
              },
              details: {
                include: {
                  produit: {
                    select: { id: true, nom: true, reference: true, prixAchat: true, cump: true }
                  }
                }
              }
            }
          });

          // Mettre à jour le stock pour les produits physiques uniquement
          for (const { stock, detail, isService } of stockChecks) {
            if (isService) {
              console.log(`Service vendu: ${detail.produitId} - pas de gestion de stock`);
              continue;
            }

            // 1. Récupérer le stock AVANT le mouvement
            let stockInitial = 0;
            if (stock._isBoutiqueStock) {
              stockInitial = stock.quantiteDisponible;
              await tx.stockBoutique.update({
                where: { id: stock.id },
                data: { quantiteDisponible: arrondirQte(stock.quantiteDisponible - detail.quantite) }
              });
            } else {
              stockInitial = stock.quantiteDisponible;
              await tx.stock.update({
                where: { id: stock.id },
                data: { quantiteDisponible: arrondirQte(stock.quantiteDisponible - detail.quantite) }
              });
            }

            // 2. Calculer le stock APRÈS le mouvement
            const stockFinal = arrondirQte(stockInitial - detail.quantite);

            // Créer le mouvement de stock avec snapshots
            await tx.mouvementStock.create({
              data: {
                produitId: detail.produitId,
                boutiqueId: boutiqueId ? parseInt(boutiqueId) : null,
                typeMouvement: 'vente',
                changementQuantite: -detail.quantite,
                stockInitial,
                stockFinal,
                notes: `Vente ${numeroVente}`,
                referenceId: nouvelleVente.id,
                typeReference: 'vente'
              }
            });

            // Mettre à jour automatiquement les dates de péremption (FEFO)
            try {
              const resultatPeremption = await updateExpirationDatesAfterSale(
                tx,
                detail.produitId,
                detail.quantite
              );

              if (resultatPeremption.updated) {
                console.log(`✅ Dates de péremption mises à jour pour produit ${detail.produitId}`);
                if (resultatPeremption.quantiteNonCouverte > 0) {
                  console.log(`⚠️ Attention: ${resultatPeremption.quantiteNonCouverte} unités non couvertes par les dates de péremption`);
                }
              }
            } catch (errorPeremption) {
              // Ne pas bloquer la vente si la mise à jour des dates échoue
              console.error(`⚠️ Erreur mise à jour dates de péremption pour produit ${detail.produitId}:`, errorPeremption);
            }
          }

          // SOLUTION 2: Gestion centralisée du compte client
          // Le compte client est la seule source de vérité pour les dettes
          if (clientId) {
            // Récupérer les ventes impayées du client (de la plus ancienne à la plus récente)
            const ventesImpayees = await tx.vente.findMany({
              where: {
                clientId,
                montantRestant: { gt: 0 },
                statut: { not: 'annulee' }
              },
              orderBy: { id: 'asc' }, // Plus ancienne en premier (ordre d'insertion)
              select: {
                id: true,
                numeroVente: true,
                montantTotal: true,
                montantPaye: true,
                montantRestant: true,
                dateVente: true
              }
            });

            console.log('=== DISTRIBUTION DU PAIEMENT (COMMANDE PRIORITAIRE) ===');
            console.log(`Ventes impayées trouvées: ${ventesImpayees.length}`);
            console.log(`Montant nouvelle commande: ${montantVenteNet} FCFA`);
            console.log(`Montant versé total: ${montantVerse} FCFA`);
            
            const transactionsCreees = [];

            // Étape 1: Payer d'abord la nouvelle commande (PRIORITAIRE)
            const montantPourNouvelleVente = Math.min(montantVerse, montantVenteNet);
            let montantRestantADistribuer = montantVerse - montantPourNouvelleVente;

            console.log(`📝 Paiement nouvelle vente ${numeroVente}: ${montantPourNouvelleVente} FCFA`);
            
            if (montantPourNouvelleVente > 0) {
              transactionsCreees.push({
                type: montantPourNouvelleVente >= montantVenteNet ? 'paiement_comptant' : 'paiement',
                montant: montantPourNouvelleVente,
                venteId: nouvelleVente.id,
                venteReference: numeroVente,
                description: `Paiement de ${montantPourNouvelleVente} FCFA pour vente ${numeroVente}`
              });
            }

            // Étape 2: Distribuer l'excédent sur les anciennes dettes (de la plus ancienne à la plus récente)
            if (montantRestantADistribuer > 0) {
              console.log(`💰 Excédent à distribuer sur anciennes dettes: ${montantRestantADistribuer} FCFA`);
              
              for (const venteImpayee of ventesImpayees) {
                if (montantRestantADistribuer <= 0) break;

                const montantARembourser = Math.min(montantRestantADistribuer, venteImpayee.montantRestant);
                
                console.log(`📝 Remboursement vente ${venteImpayee.numeroVente}:`);
                console.log(`   Dette: ${venteImpayee.montantRestant} FCFA`);
                console.log(`   Montant remboursé: ${montantARembourser} FCFA`);

                // Mettre à jour la vente
                await tx.vente.update({
                  where: { id: venteImpayee.id },
                  data: {
                    montantPaye: venteImpayee.montantPaye + montantARembourser,
                    montantRestant: venteImpayee.montantRestant - montantARembourser
                  }
                });

                transactionsCreees.push({
                  type: 'paiement_dette',
                  montant: montantARembourser,
                  venteId: venteImpayee.id,
                  venteReference: venteImpayee.numeroVente,
                  description: `Paiement de ${montantARembourser} FCFA pour vente ${venteImpayee.numeroVente} (dette)`
                });

                montantRestantADistribuer -= montantARembourser;
              }
            }

            // Nouveau solde = ancien solde + espèces conservées − montant de la vente.
            // (une avance existante n'est donc plus écrasée ; la monnaie rendue
            // n'est jamais créditée ; le reste "ajouté au solde" l'est.)
            const nouveauSolde = reglement.soldeApres;

            // Vérifier si le compte client existe déjà
            let compteClientUpdated = await tx.compteClient.findUnique({
              where: { clientId }
            });

            if (compteClientUpdated) {
              // Mise à jour du compte existant
              compteClientUpdated = await tx.compteClient.update({
                where: { clientId },
                data: {
                  soldeActuel: nouveauSolde
                }
              });
            } else {
              // Création d'un nouveau compte
              compteClientUpdated = await tx.compteClient.create({
                data: {
                  clientId,
                  soldeActuel: nouveauSolde,
                  limiteCredit: 0
                }
              });
            }

            console.log('=== CRÉATION DES TRANSACTIONS ===');
            console.log(`Dette précédente: ${dettePrecedente} FCFA`);
            console.log(`Montant vente: ${montantVenteNet} FCFA`);
            console.log(`Montant versé: ${montantVerse} FCFA`);
            console.log(`Nouveau solde: ${nouveauSolde} FCFA`);
            console.log(`Compte client ID: ${compteClientUpdated.id}`);
            
            // Transaction 1: Achat (débit) - Pour la nouvelle vente
            console.log(`✅ Création transaction ACHAT: -${montantVenteNet} FCFA`);
            
            const achatTx = await tx.transactionCompte.create({
              data: {
                typeCompte: 'client',
                compteId: compteClientUpdated.id,
                typeTransaction: 'achat_credit',
                typeTransactionDetail: montantPourNouvelleVente >= montantVenteNet ? 'achat_comptant' : 'achat_credit',
                montant: montantVenteNet,
                description: `Achat ${montantPourNouvelleVente >= montantVenteNet ? 'comptant' : 'à crédit'} - Vente ${numeroVente}`,
                referenceType: 'vente',
                referenceId: nouvelleVente.id,
                venteId: nouvelleVente.id,
                venteReference: numeroVente,
                soldeApres: nouveauSolde
              }
            });

            // Transactions 2+: Paiements distribués
            // Pas de « const » : une déclaration locale masquait la liste déclarée plus haut, qui restait vide, et les
            // écritures de compte d'une vente à crédit n'étaient jamais envoyées au cloud
            createdTransactionIds.push(achatTx.id);
            for (const transaction of transactionsCreees) {
              console.log(`✅ Création transaction ${transaction.type.toUpperCase()}: +${transaction.montant} FCFA`);
              
              const createdTx = await tx.transactionCompte.create({
                data: {
                  typeCompte: 'client',
                  compteId: compteClientUpdated.id,
                  typeTransaction: 'paiement',
                  typeTransactionDetail: transaction.type,
                  montant: transaction.montant,
                  description: transaction.description,
                  referenceType: 'vente',
                  referenceId: transaction.venteId,
                  venteId: transaction.venteId,
                  venteReference: transaction.venteReference,
                  soldeApres: nouveauSolde
                }
              });
              createdTransactionIds.push(createdTx.id);
            }
            
            // Avance du client utilisée pour cette vente
            if (avanceUtilisee > 0) {
              const avanceTx = await tx.transactionCompte.create({
                data: {
                  typeCompte: 'client',
                  compteId: compteClientUpdated.id,
                  typeTransaction: 'paiement',
                  typeTransactionDetail: 'utilisation_avance',
                  montant: avanceUtilisee,
                  description: `Avance utilisée pour la vente ${numeroVente}`,
                  referenceType: 'vente',
                  referenceId: nouvelleVente.id,
                  venteId: nouvelleVente.id,
                  venteReference: numeroVente,
                  soldeApres: nouveauSolde
                }
              });
              createdTransactionIds.push(avanceTx.id);
            }

            // Reste d'argent (pas de monnaie) ajouté au solde du client
            if (ajouteAuSolde > 0) {
              const resteTx = await tx.transactionCompte.create({
                data: {
                  typeCompte: 'client',
                  compteId: compteClientUpdated.id,
                  typeTransaction: 'depot',
                  typeTransactionDetail: 'reste_ajoute_au_solde',
                  montant: ajouteAuSolde,
                  description: `Reste ajouté au solde (pas de monnaie) - Vente ${numeroVente}`,
                  referenceType: 'vente',
                  referenceId: nouvelleVente.id,
                  venteId: nouvelleVente.id,
                  venteReference: numeroVente,
                  soldeApres: nouveauSolde
                }
              });
              createdTransactionIds.push(resteTx.id);
            }

            console.log('=== FIN CRÉATION TRANSACTIONS ===');

            // Afficher le statut du compte
            if (nouveauSolde < 0) {
              console.log(`⚠️ Dette restante pour le client: ${Math.abs(nouveauSolde)} FCFA`);
            } else if (nouveauSolde > 0) {
              console.log(`✅ Crédit positif pour le client: ${nouveauSolde} FCFA`);
            } else {
              console.log(`✅ Compte soldé (solde = 0)`);
            }

            // Stocker pour sync après transaction
            compteClientToSync = compteClientUpdated;
          }

          // CORRECTION: Créer un mouvement de caisse pour traçabilité (DANS la transaction)
          let cashMovementCreated = null;
          if (sessionId && especesConservees > 0) {
            const clientInfo = nouvelleVente.client;
            cashMovementCreated = await tx.cashMovement.create({
              data: {
                caisseId: activeSession.caisseId,
                sessionId: sessionId,
                boutiqueId: activeSession.boutiqueId || null,
                type: 'vente',
                montant: especesConservees,
                description: `Vente ${nouvelleVente.numeroVente}${clientInfo ? ` - Client: ${clientInfo.nom} ${clientInfo.prenom || ''}` : ''}`,
                utilisateurId: req.user?.id || null,
                metadata: JSON.stringify({
                  categorie: 'vente',
                  referenceType: 'vente',
                  referenceId: nouvelleVente.id,
                  venteReference: nouvelleVente.numeroVente,
                  clientId: clientInfo?.id || null,
                  clientNom: clientInfo ? `${clientInfo.nom} ${clientInfo.prenom || ''}` : null,
                  montantTotal: montantVenteNet,
                  montantVerse: montantVerse,
                  monnaieRendue: monnaieARendre,
                  avanceUtilisee: avanceUtilisee,
                  ajouteAuSolde: ajouteAuSolde,
                  montantRestant: montantRestant
                })
              }
            });
            console.log(`✅ Mouvement de caisse créé pour la vente (${especesConservees} FCFA conservés sur ${montantVerse} donnés)`);
          }

          return { vente: nouvelleVente, cashMovement: cashMovementCreated, compteClient: compteClientToSync, transactionIds: createdTransactionIds };
        }, {
          timeout: 15000 // Augmenter le timeout à 15 secondes pour les transactions complexes
        });

        const vente = result.vente;

        // Synchroniser manuellement les mouvements de stock et stock_boutiques vers Neon
        // (Les extensions Prisma ne s'appliquent pas aux transactions)
        // IMPORTANT: Exécuter de manière asynchrone pour ne pas bloquer la réponse
        if (process.env.CLOUD_DB_URL) {
          // Utiliser setImmediate pour exécuter la sync APRÈS avoir renvoyé la réponse
          setImmediate(async () => {
            try {
              console.log('🔧 [Sync] Début de la synchronisation manuelle...');
              console.log('🔧 [Sync] Nombre de détails à synchroniser:', details.length);
              const syncSvc = syncService || require('../services/sync-service');
              
              // Synchroniser le cash_movement si créé
              if (result.cashMovement) {
                try {
                  await syncSvc.enqueue('cash_movements', 'INSERT', result.cashMovement);
                  console.log(`✅ [Manual Sync] Cash movement synchronisé: ${result.cashMovement.id}`);
                } catch (syncError) {
                  console.error('❌ Erreur sync cash_movement:', syncError.message);
                }
              }

              // Synchroniser le compte client si mis à jour
              if (result.compteClient) {
                try {
                  // result.compteClient est un instantané pris DANS la transaction de la vente. Cet envoi a lieu après
                  // la réponse : un paiement enregistré entre-temps serait écrasé par ce solde périmé (la fusion des
                  // opérations en attente donne le dernier mot au dernier arrivé). On envoie donc la valeur ACTUELLE.
                  const compteActuel = await prisma.compteClient.findUnique({ where: { id: result.compteClient.id } });
                  await syncSvc.enqueue('comptes_clients', 'UPDATE', compteActuel || result.compteClient);
                  console.log(`✅ [Manual Sync] Compte client synchronisé: ${result.compteClient.id}`);
                } catch (syncError) {
                  console.error('❌ Erreur sync compte client:', syncError.message);
                }
              }

              // Synchroniser les transactions de compte créées
              if (result.compteClient && result.transactionIds?.length > 0) {
                try {
                  const txComptes = await prisma.transactionCompte.findMany({
                    where: { id: { in: result.transactionIds } }
                  });
                  for (const txC of txComptes) {
                    await syncSvc.enqueue('transactions_comptes', 'INSERT', txC);
                  }
                  console.log(`✅ [Manual Sync] ${txComptes.length} transaction(s) compte synchronisée(s)`);
                } catch (syncError) {
                  console.error('❌ Erreur sync transactions_comptes:', syncError.message);
                }
              }
              
              // IMPORTANT: Synchroniser d'abord la vente principale
              try {
                await syncSvc.enqueue('ventes', 'INSERT', {
                  id: vente.id,
                  numero_vente: vente.numeroVente,
                  client_id: vente.clientId,
                  sous_total: vente.sousTotal,
                  montant_remise: vente.montantRemise,
                  montant_tva: vente.montantTva,
                  taux_tva: vente.tauxTva,
                  montant_total: vente.montantTotal,
                  montant_paye: vente.montantPaye,
                  montant_restant: vente.montantRestant,
                  statut: vente.statut,
                  date_vente: vente.dateVente,
                  boutique_id: boutiqueId ? parseInt(boutiqueId) : null,
                  vendeur_id: vente.utilisateurId,
                  commercial_id: vente.commercialId,
                  zone_id: vente.zoneId,
                  ville_id: vente.villeId,
                  session_id: vente.sessionId,
                  mode_paiement: vente.modePaiement,
                });
                console.log(`✅ [Manual Sync] Vente principale synchronisée: ${vente.id}`);
              } catch (syncError) {
                console.error('❌ Erreur sync vente principale:', syncError.message);
              }

              // IMPORTANT: Synchroniser les détails de vente
              try {
                for (const detail of vente.details) {
                  await syncSvc.enqueue('details_ventes', 'INSERT', {
                    id: detail.id,
                    vente_id: detail.venteId,
                    produit_id: detail.produitId,
                    quantite: detail.quantite,
                    prix_unitaire: detail.prixUnitaire,
                    prix_affiche: detail.prixAffiche,
                    remise_appliquee: detail.remiseAppliquee,
                    justification_remise: detail.justificationRemise,
                    prix_total: detail.prixTotal,
                  });
                  console.log(`✅ [Manual Sync] Détail de vente synchronisé: ${detail.id} (produit ${detail.produitId})`);
                }
              } catch (syncError) {
                console.error('❌ Erreur sync détails vente:', syncError.message);
              }
              
              // Synchroniser les mouvements de stock créés
              for (const detail of details) {
                console.log(`🔧 [Sync] Traitement produit ${detail.produitId}, type: ${detail.type}`);
                if (detail.type !== 'service') {
              try {
                // Récupérer le mouvement de stock créé
                const mouvement = await prisma.mouvementStock.findFirst({
                  where: {
                    produitId: detail.produitId,
                    referenceId: vente.id,
                    typeReference: 'vente'
                  },
                  orderBy: { id: 'desc' } // Utiliser id au lieu de dateModification
                });
                
                if (mouvement) {
                  console.log(`🔄 [Manual Sync] mouvements_stock trouvé: ${mouvement.id}`);
                  await syncSvc.enqueue('mouvements_stock', 'INSERT', {
                    id: mouvement.id,
                    produit_id: mouvement.produitId,
                    boutique_id: mouvement.boutiqueId,
                    type_mouvement: mouvement.typeMouvement,
                    changement_quantite: mouvement.changementQuantite,
                    stock_initial: mouvement.stockInitial,
                    stock_final: mouvement.stockFinal,
                    reference_id: mouvement.referenceId,
                    type_reference: mouvement.typeReference,
                    date_mouvement: mouvement.dateMouvement,
                    notes: mouvement.notes
                  });
                  
                  console.log(`✅ [Manual Sync] mouvements_stock synchronisé: ${mouvement.id}`);
                } else {
                  console.log(`⚠️  [Manual Sync] Mouvement de stock non trouvé pour produit ${detail.produitId}`);
                }
                
                // Synchroniser le stock_boutiques mis à jour
                if (boutiqueId) {
                  const stockBoutique = await prisma.stockBoutique.findUnique({
                    where: {
                      boutiqueId_produitId: {
                        boutiqueId: parseInt(boutiqueId),
                        produitId: detail.produitId
                      }
                    }
                  });
                  
                  if (stockBoutique) {
                    console.log(`🔄 [Manual Sync] stock_boutiques trouvé: ${stockBoutique.id}`);
                    await syncSvc.enqueue('stock_boutiques', 'UPDATE', {
                      id: stockBoutique.id,
                      boutique_id: stockBoutique.boutiqueId,
                      produit_id: stockBoutique.produitId,
                      quantite_disponible: stockBoutique.quantiteDisponible,
                      quantite_reservee: stockBoutique.quantiteReservee,
                      derniere_maj: stockBoutique.derniereMaj,
                      date_modification: stockBoutique.dateModification
                    });
                    
                    console.log(`✅ [Manual Sync] stock_boutiques synchronisé: ${stockBoutique.id}`);
                  } else {
                    console.log(`⚠️  [Manual Sync] stock_boutiques non trouvé pour produit ${detail.produitId}`);
                  }
                } else {
                  // Synchroniser le stock global
                  const stock = await prisma.stock.findUnique({
                    where: { produitId: detail.produitId }
                  });
                  
                  if (stock) {
                    await syncSvc.enqueue('stock', 'UPDATE', {
                      id: stock.id,
                      produit_id: stock.produitId,
                      quantite_disponible: stock.quantiteDisponible,
                      quantite_reservee: stock.quantiteReservee,
                      derniere_maj: stock.derniereMaj,
                      date_modification: stock.dateModification
                    });
                    
                    console.log(`✅ [Manual Sync] stock synchronisé: ${stock.id}`);
                  } else {
                    console.log(`⚠️  [Manual Sync] stock non trouvé pour produit ${detail.produitId}`);
                  }
                }
              } catch (syncError) {
                console.error('❌ Erreur sync manuelle:', syncError.message);
                console.error('   Stack:', syncError.stack);
                // Ne pas bloquer la vente si la sync échoue
              }
            }
          }
          console.log('✅ [Sync] Synchronisation manuelle terminée');
            } catch (error) {
              console.error('❌ Erreur sync manuelle globale:', error.message);
            }
          });
        } else {
          console.log('ℹ️  [Sync] CLOUD_DB_URL non défini, sync manuelle ignorée');
        }

        // Mettre à jour le solde attendu de la session de caisse active
        try {
          const boutiqueIdForSession = boutiqueId ? parseInt(boutiqueId) : null;
          const sessionWhere = {
            utilisateurId: req.user.id,
            isActive: true,
            dateFermeture: null
          };
          if (boutiqueIdForSession) sessionWhere.boutiqueId = boutiqueIdForSession;

          const activeSession = await prisma.cashSession.findFirst({
            where: sessionWhere
          });

          if (activeSession) {
            const currentSoldeAttendu = activeSession.soldeAttendu ? parseFloat(activeSession.soldeAttendu) : parseFloat(activeSession.soldeOuverture);
            const newSoldeAttendu = currentSoldeAttendu + especesConservees; // Espèces qui restent en caisse (monnaie rendue déduite)

            await prisma.cashSession.update({
              where: { id: activeSession.id },
              data: {
                soldeAttendu: newSoldeAttendu
              }
            });

            console.log(`💰 Session de caisse mise à jour:`);
            console.log(`   Solde attendu avant: ${currentSoldeAttendu} FCFA`);
            console.log(`   Espèces conservées: +${especesConservees} FCFA`);
            console.log(`   Solde attendu après: ${newSoldeAttendu} FCFA`);

            // CORRECTION: Mettre à jour aussi le solde de la caisse (pas seulement la session)
            console.log(`💰 Mise à jour atomique du solde de la caisse (ID: ${activeSession.caisseId})`);
            const caisseUpdated = await prisma.cashRegister.update({
              where: { id: activeSession.caisseId },
              data: {
                soldeActuel: {
                  increment: especesConservees
                }
              }
            });
            console.log(`✅ Solde caisse mis à jour: ${caisseUpdated.soldeActuel} FCFA`);

            // Sync cash_session et cash_register vers Neon
            try {
              const syncSvc = syncService || require('../services/sync-service');
              const updatedSession = await prisma.cashSession.findUnique({ where: { id: activeSession.id } });
              if (updatedSession) {
                await syncSvc.enqueue('cash_sessions', 'UPDATE', {
                  id: updatedSession.id,
                  caisse_id: updatedSession.caisseId,
                  utilisateur_id: updatedSession.utilisateurId,
                  boutique_id: updatedSession.boutiqueId,
                  solde_ouverture: updatedSession.soldeOuverture,
                  solde_attendu: updatedSession.soldeAttendu,
                  solde_fermeture: updatedSession.soldeFermeture,
                  ecart: updatedSession.ecart,
                  date_ouverture: updatedSession.dateOuverture,
                  date_fermeture: updatedSession.dateFermeture,
                  is_active: updatedSession.isActive,
                });
              }
              await syncSvc.enqueue('cash_registers', 'UPDATE', caisseUpdated);
            } catch (syncErr) {
              console.warn('⚠️ Erreur sync session/caisse après vente:', syncErr.message);
            }
          }
        } catch (error) {
          console.error('⚠️ Erreur lors de la mise à jour de la session de caisse:', error);
          // Ne pas bloquer la vente si la mise à jour de la session échoue
        }

        // Préparer les informations de paiement pour le frontend
        const paiementInfo = {
          modeDeTermine,
          montantVente: montantVenteNet,
          dettePrecedente,
          montantTotalAPayer,
          montantVerse,
          montantRestant,
          monnaieARendre,
          avanceUtilisee,
          ajouteAuSolde,
          soldeClientAvant,
          soldeClientApres: reglement.soldeApres
        };

        res.status(201).json({
          success: true,
          message: 'Vente créée avec succès',
          data: vente,
          paiement: paiementInfo
        });
      } catch (error) {
        console.error('Erreur lors de la création de la vente:', error);
        res.status(400).json({
          success: false,
          message: error.message || 'Erreur lors de la création de la vente'
        });
      }
    }
  ); 
 /**
   * PUT /sales/:id
   * Mettre à jour une vente (statut uniquement)
   */
  router.put('/:id',
    validateId,
    validate(venteSchemas.update, 'body'),
    async (req, res) => {
      try {
        const { id } = req.params;
        const updateData = req.body;

        const vente = await prisma.vente.findUnique({
          where: { id: parseInt(id) }
        });

        if (!vente) {
          return res.status(404).json({
            success: false,
            message: 'Vente non trouvée'
          });
        }

        if (vente.statut === 'annulee') {
          return res.status(400).json({
            success: false,
            message: 'Impossible de modifier une vente annulée'
          });
        }

        const venteModifiee = await prisma.vente.update({
          where: { id: parseInt(id) },
          data: updateData,
          include: {
            client: true,
            details: {
              include: {
                produit: {
                  select: { id: true, nom: true, reference: true, prixAchat: true, cump: true }
                }
              }
            }
          }
        });

        res.json({
          success: true,
          message: 'Vente modifiée avec succès',
          data: venteModifiee
        });
      } catch (error) {
        console.error('Erreur lors de la modification de la vente:', error);
        res.status(500).json({
          success: false,
          message: 'Erreur lors de la modification de la vente'
        });
      }
    }
  );

  /**
   * DELETE /sales/:id
   * Annuler une vente (restaurer le stock, déduire de la session de caisse, exclure de la comptabilité)
   */
  router.delete('/:id',
    validateId,
    async (req, res) => {
      try {
        const { id } = req.params;

        const vente = await prisma.vente.findUnique({
          where: { id: parseInt(id) },
          include: {
            details: true,
            client: true,
            session: true
          }
        });

        if (!vente) {
          return res.status(404).json({
            success: false,
            message: 'Vente non trouvée'
          });
        }

        if (vente.statut === 'annulee') {
          return res.status(400).json({
            success: false,
            message: 'Cette vente est déjà annulée'
          });
        }

        if (!sessionOrigineOuverte(vente.session)) {
          return res.status(409).json({ success: false, message: SESSION_ORIGINE_FERMEE });
        }

        console.log(`🔄 Annulation de la vente ${vente.numeroVente}`);
        console.log(`   - Montant: ${vente.montantTotal} FCFA`);
        console.log(`   - Montant payé: ${vente.montantPaye} FCFA`);
        console.log(`   - Session ID: ${vente.sessionId}`);

        const result = await prisma.$transaction(async (tx) => {
          // Marquer la vente comme annulée
          const venteAnnulee = await tx.vente.update({
            where: { id: parseInt(id) },
            data: { statut: 'annulee' }
          });

          // Restaurer le stock pour les produits physiques uniquement
          for (const detail of vente.details) {
            const produit = await tx.produit.findUnique({
              where: { id: detail.produitId },
              select: { estService: true }
            });

            if (produit?.estService) {
              console.log(`Service annulé: ${detail.produitId} - pas de restauration de stock`);
              continue;
            }

            // 1. Récupérer le stock AVANT le mouvement
            let stockInitial = 0;
            if (vente.boutiqueId) {
              const stockBoutique = await tx.stockBoutique.findUnique({
                where: { boutiqueId_produitId: { boutiqueId: vente.boutiqueId, produitId: detail.produitId } }
              });
              stockInitial = stockBoutique?.quantiteDisponible || 0;
              if (stockBoutique) {
                await tx.stockBoutique.update({
                  where: { id: stockBoutique.id },
                  data: { quantiteDisponible: { increment: detail.quantite } }
                });
              }
            } else {
              const stock = await tx.stock.findUnique({
                where: { produitId: detail.produitId }
              });
              stockInitial = stock?.quantiteDisponible || 0;
              await tx.stock.update({
                where: { produitId: detail.produitId },
                data: { quantiteDisponible: { increment: detail.quantite } }
              });
            }

            // 2. Calculer le stock APRÈS le mouvement
            const stockFinal = arrondirQte(stockInitial + detail.quantite);

            // Créer le mouvement de stock d'annulation avec snapshots
            await tx.mouvementStock.create({
              data: {
                produitId: detail.produitId,
                boutiqueId: vente.boutiqueId || null,
                typeMouvement: 'retour',
                changementQuantite: detail.quantite,
                stockInitial,
                stockFinal,
                notes: `Annulation vente ${vente.numeroVente}`,
                referenceId: parseInt(id),
                typeReference: 'vente_annulee'
              }
            });
          }

          // CORRECTION 1 : restituer le montant payé au client dans la caisse.
          //
          // Imputé à la session OUVERTE au moment de l'annulation, jamais à
          // vente.sessionId (la session d'origine, parfois clôturée depuis).
          // Rouvrir une session déjà clôturée reviendrait à modifier un écart
          // de caisse déjà validé par le caissier — un état arrêté ne se
          // corrige pas rétroactivement, on compense dans la période courante.
          // Part de la vente payée avec l'AVANCE du client : ce n'est pas de
          // l'espèce, donc rien à rembourser en caisse. Elle est restituée sur
          // le compte du client (voir plus bas).
          let avanceUtilisee = 0;
          if (vente.clientId) {
            const avanceTxs = await tx.transactionCompte.findMany({
              where: { venteId: parseInt(id), typeTransactionDetail: 'utilisation_avance' }
            });
            avanceUtilisee = avanceTxs.reduce((somme, t) => somme + (parseFloat(t.montant) || 0), 0);
          }
          const remboursementEspeces = Math.max(0, vente.montantPaye - avanceUtilisee);

          let cancelMovementCreated = null;
          let sessionCorrigee = null;
          if (remboursementEspeces > 0) {
            const sessionOuverte = await getOriginSessionOrThrow(tx, vente);

            console.log(`💰 Remboursement de ${remboursementEspeces} FCFA sur la session d'origine ${sessionOuverte.id}`);

            // Montant NÉGATIF : une vente comptant avait fait ENTRER l'argent
            // en caisse ; l'annuler consiste à rembourser le client, donc à le
            // faire SORTIR. (Sens inverse d'une annulation de dépense, où
            // l'argent revient en caisse.)
            cancelMovementCreated = await tx.cashMovement.create({
              data: {
                caisseId: sessionOuverte.caisseId,
                sessionId: sessionOuverte.id,
                boutiqueId: sessionOuverte.boutiqueId || vente.boutiqueId || null,
                type: 'annulation_vente',
                montant: -remboursementEspeces,
                description: `Annulation vente ${vente.numeroVente}`,
                utilisateurId: req.user?.id || null,
                metadata: JSON.stringify({
                  categorie: 'annulation_vente',
                  referenceType: 'vente_annulee',
                  referenceId: parseInt(id),
                  venteReference: vente.numeroVente,
                  montantOriginal: remboursementEspeces,
                  sessionOrigine: vente.sessionId
                })
              }
            });

            const soldeCourant = sessionOuverte.soldeAttendu != null
              ? sessionOuverte.soldeAttendu
              : sessionOuverte.soldeOuverture;
            const nouveauSoldeAttendu = soldeCourant - remboursementEspeces;

            sessionCorrigee = await tx.cashSession.update({
              where: { id: sessionOuverte.id },
              data: { soldeAttendu: nouveauSoldeAttendu }
            });

            await tx.cashRegister.update({
              where: { id: sessionOuverte.caisseId },
              data: { soldeActuel: { decrement: remboursementEspeces } }
            });

            console.log(`✅ Solde attendu de la session ${sessionOuverte.id}: ${nouveauSoldeAttendu} FCFA`);
          }

          // CORRECTION 2: Supprimer les mouvements financiers liés à cette vente
          // pour l'exclure de la comptabilité
          const mouvementsFinanciers = await tx.financialMovement.findMany({
            where: {
              OR: [
                { reference: { contains: `VENTE-${vente.numeroVente}` } },
                { description: { contains: vente.numeroVente } }
              ]
            }
          });

          if (mouvementsFinanciers.length > 0) {
            console.log(`🗑️ Suppression de ${mouvementsFinanciers.length} mouvement(s) financier(s)`);
            
            for (const mouvement of mouvementsFinanciers) {
              // Supprimer les pièces jointes d'abord
              await tx.movementAttachment.deleteMany({
                where: { mouvementId: mouvement.id }
              });

              // Supprimer le mouvement financier
              await tx.financialMovement.delete({
                where: { id: mouvement.id }
              });
            }
          }

          // Annuler la DETTE créée par cette vente — et elle seule.
          //
          // Seule la part non payée (montantRestant) a été portée au débit du
          // client à la création. Créditer le montant total, comme le faisait
          // l'ancien code, fabriquait un avoir fictif sur les ventes réglées
          // comptant : un client ayant tout payé se retrouvait créditeur du
          // montant de la vente annulée.
          let compteClientAnnulation = null;
          const detteAAnnuler = vente.montantRestant || 0;

          // Crédité sur le compte : la dette de la vente (non payée) + l'avance utilisée
          const creditARestituer = detteAAnnuler + avanceUtilisee;

          if (vente.clientId && creditARestituer > 0) {
            console.log(`👤 Annulation vente client ${vente.clientId} : dette ${detteAAnnuler} FCFA + avance restituée ${avanceUtilisee} FCFA`);

            const compteClient = await tx.compteClient.findUnique({
              where: { clientId: vente.clientId }
            });

            if (compteClient) {
              // Le solde est négatif lorsqu'il y a dette : on la résorbe
              const nouveauSolde = compteClient.soldeActuel + creditARestituer;

              compteClientAnnulation = await tx.compteClient.update({
                where: { clientId: vente.clientId },
                data: { soldeActuel: nouveauSolde }
              });

              console.log(`   Solde: ${compteClient.soldeActuel} -> ${nouveauSolde} FCFA`);

              // Écriture de contre-passation. L'historique des paiements est
              // CONSERVÉ : l'ancien code supprimait toutes les transactions
              // portant ce referenceId — y compris celle-ci, créée juste avant,
              // ce qui effaçait la trace de l'annulation elle-même.
              await tx.transactionCompte.create({
                data: {
                  typeCompte: 'client',
                  compteId: compteClient.id,
                  typeTransaction: 'annulation',
                  typeTransactionDetail: 'annulation_vente',
                  montant: creditARestituer,
                  description: `Annulation vente ${vente.numeroVente}${avanceUtilisee > 0 ? ` (dont ${avanceUtilisee} FCFA d'avance restituée)` : ''}`,
                  referenceType: 'vente_annulee',
                  referenceId: parseInt(id),
                  venteId: parseInt(id),
                  venteReference: vente.numeroVente,
                  soldeApres: nouveauSolde
                }
              });
            }
          } else if (vente.clientId) {
            console.log(`👤 Vente réglée intégralement : aucune dette à annuler, compte client inchangé`);
          }

          return {
            updatedVente: venteAnnulee,
            cancelMovement: cancelMovementCreated,
            sessionCorrigee,
            compteClient: compteClientAnnulation
          };
        });

        const updatedVente = result.updatedVente;

        // Sync cash_movement + session corrigée si un remboursement a eu lieu
        if (result.cancelMovement && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('cash_movements', 'INSERT', result.cancelMovement);
              if (result.sessionCorrigee) {
                await syncSvc.enqueue('cash_sessions', 'UPDATE', result.sessionCorrigee);
                const caisseMaj = await prisma.cashRegister.findUnique({
                  where: { id: result.cancelMovement.caisseId }
                });
                if (caisseMaj) await syncSvc.enqueue('cash_registers', 'UPDATE', caisseMaj);
              }
              console.log(`✅ [Cancel Sync] Remboursement d'annulation synchronisé: ${result.cancelMovement.id}`);
            } catch (syncError) {
              console.error('❌ Erreur sync cash_movement annulation:', syncError.message);
            }
          });
        }

        if (result.compteClient && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('comptes_clients', 'UPDATE', result.compteClient);
              console.log(`✅ [Cancel Sync] Compte client synchronisé après annulation: ${result.compteClient.id}`);
            } catch (syncError) {
              console.error('❌ Erreur sync compte client annulation:', syncError.message);
            }
          });
        }

        // L'annulation est un changement de statut, pas une suppression.
        // La réponse ne portant pas de données, le middleware de sync ne peut
        // rien intercepter : sans cet appel, la vente resterait « terminée »
        // dans Neon et sur tous les autres postes.
        try {
          const syncSvc = syncService || require('../services/sync-service');
          if (syncSvc && updatedVente) {
            await syncSvc.enqueue('ventes', 'UPDATE', updatedVente, req.user?.id);
          }
        } catch (syncErr) {
          console.warn('⚠️  Sync annulation vente:', syncErr.message);
        }

        const message = 'Vente annulée avec succès - montant remboursé depuis la session de caisse';

        res.json({ success: true, message });
      } catch (error) {
        console.error('Erreur lors de l\'annulation de la vente:', error);

        if (error.message?.includes('Aucune caisse ouverte') || error.message === SESSION_ORIGINE_FERMEE) {
          return res.status(409).json({ success: false, message: error.message });
        }

        res.status(500).json({
          success: false,
          message: 'Erreur lors de l\'annulation de la vente'
        });
      }
    }
  );

  /**
   * POST /sales/:id/cancel-items
   * Annuler certains articles d'une vente (pas la vente entière) : restaure
   * le stock des articles choisis et réduit le total de la vente au prorata
   * (même ratio que l'attribution de CA par produit, voir
   * GET /sales/analytics/products).
   *
   * Le montant à "défaire" réduit d'abord la dette de cette vente (rien à
   * rembourser, c'est juste moins dû) ; seul l'éventuel excédent — le client
   * avait déjà payé plus que le nouveau total — est restitué, en priorité
   * sur l'avance utilisée (recréditée au compte client), puis en espèces
   * depuis la caisse ouverte.
   *
   * Si les articles annulés couvrent tous ceux qui restaient actifs sur la
   * vente, celle-ci passe entièrement au statut "annulee" (les formules
   * ci-dessous se réduisent alors exactement à celles de DELETE /:id).
   */
  router.post('/:id/cancel-items',
    validateId,
    validate(venteSchemas.cancelItems, 'body'),
    async (req, res) => {
      try {
        const { id } = req.params;
        const { detailIds } = req.body;
        const venteId = parseInt(id);

        const vente = await prisma.vente.findUnique({
          where: { id: venteId },
          include: { details: true, client: true, session: true }
        });

        if (!vente) {
          return res.status(404).json({ success: false, message: 'Vente non trouvée' });
        }
        if (vente.statut === 'annulee') {
          return res.status(400).json({ success: false, message: 'Cette vente est déjà annulée' });
        }
        if (!sessionOrigineOuverte(vente.session)) {
          return res.status(409).json({ success: false, message: SESSION_ORIGINE_FERMEE });
        }

        const activeDetails = vente.details.filter((d) => !d.annule);
        const detailsToCancel = activeDetails.filter((d) => detailIds.includes(d.id));

        if (detailsToCancel.length === 0) {
          return res.status(400).json({ success: false, message: 'Aucun article valide à annuler' });
        }

        const isFullCancellation = detailsToCancel.length === activeDetails.length;

        console.log(`🔄 Annulation de ${detailsToCancel.length} article(s) sur la vente ${vente.numeroVente}` +
          (isFullCancellation ? ' (derniers articles actifs — annulation complète)' : ''));

        const result = await prisma.$transaction(async (tx) => {
          // 1. Restaurer le stock des articles annulés (produits physiques uniquement)
          for (const detail of detailsToCancel) {
            await restoreStockForDetail(tx, vente, detail, `Annulation article (vente ${vente.numeroVente})`);
          }

          // 2. Marquer les lignes annulées (conservées pour l'historique du reçu)
          const detailsAnnulesMaj = [];
          for (const detail of detailsToCancel) {
            const maj = await tx.detailVente.update({
              where: { id: detail.id },
              data: { annule: true, dateAnnulation: new Date() }
            });
            detailsAnnulesMaj.push(maj);
          }

          // 3. Recalcul des totaux de la vente, au prorata de la remise/TVA globale
          const prixArticlesAnnulesHT = detailsToCancel.reduce((somme, d) => somme + (parseFloat(d.prixTotal) || 0), 0);
          const ancienSousTotal = vente.sousTotal;
          const nouveauSousTotal = isFullCancellation ? 0 : Math.max(0, ancienSousTotal - prixArticlesAnnulesHT);
          const ratioRestant = isFullCancellation ? 0 : (ancienSousTotal > 0 ? nouveauSousTotal / ancienSousTotal : 0);

          const nouveauMontantRemise = vente.montantRemise * ratioRestant;
          const nouveauMontantTva = vente.montantTva * ratioRestant;
          const nouveauTotal = isFullCancellation ? 0 : (nouveauSousTotal - nouveauMontantRemise + nouveauMontantTva);
          const valeurAnnuleeTTC = vente.montantTotal - nouveauTotal;

          // 4. Règlement de la valeur libérée : dette réduite d'abord, puis
          //    excédent restitué (avance, puis espèces) — voir settleReleasedValue.
          const libelle = isFullCancellation
            ? `Annulation vente ${vente.numeroVente}`
            : `Annulation de ${detailsToCancel.length} article(s) sur la vente ${vente.numeroVente}`;
          const reglement = await settleReleasedValue(tx, vente, valeurAnnuleeTTC, {
            req,
            description: libelle,
            transactionDetail: isFullCancellation ? 'annulation_vente' : 'annulation_article',
            referenceType: isFullCancellation ? 'vente_annulee' : 'vente_article_annule'
          });
          const { compteClientMaj, cancelMovementCreated, sessionCorrigee } = reglement;

          const venteMaj = await tx.vente.update({
            where: { id: venteId },
            data: {
              sousTotal: nouveauSousTotal,
              montantRemise: nouveauMontantRemise,
              montantTva: nouveauMontantTva,
              montantTotal: nouveauTotal,
              montantPaye: reglement.nouveauMontantPaye,
              montantRestant: reglement.nouveauMontantRestant,
              avanceUtilisee: reglement.nouvelleAvanceUtilisee,
              ...(isFullCancellation ? { statut: 'annulee' } : {})
            }
          });

          return { venteMaj, detailsAnnulesMaj, compteClientMaj, cancelMovementCreated, sessionCorrigee };
        });

        // Sync : la vente et les lignes modifiées ne sont pas couvertes par les
        // hooks Prisma automatiques (voir prisma-sync-hooks.js), il faut les
        // enqueuer explicitement — sans quoi elles restent "actives" sur Neon
        // et sur les autres postes (même limitation que DELETE /:id).
        try {
          const syncSvc = syncService || require('../services/sync-service');
          await syncSvc.enqueue('ventes', 'UPDATE', result.venteMaj, req.user?.id);
          for (const detail of result.detailsAnnulesMaj) {
            await syncSvc.enqueue('details_ventes', 'UPDATE', detail, req.user?.id);
          }
        } catch (syncErr) {
          console.warn('⚠️  Sync annulation articles vente:', syncErr.message);
        }

        if (result.compteClientMaj && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('comptes_clients', 'UPDATE', result.compteClientMaj);
            } catch (syncError) {
              console.error('❌ Erreur sync compte client annulation article:', syncError.message);
            }
          });
        }

        if (result.cancelMovementCreated && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('cash_movements', 'INSERT', result.cancelMovementCreated);
              if (result.sessionCorrigee) {
                await syncSvc.enqueue('cash_sessions', 'UPDATE', result.sessionCorrigee);
                const caisseMaj = await prisma.cashRegister.findUnique({
                  where: { id: result.cancelMovementCreated.caisseId }
                });
                if (caisseMaj) await syncSvc.enqueue('cash_registers', 'UPDATE', caisseMaj);
              }
            } catch (syncError) {
              console.error('❌ Erreur sync cash_movement annulation article:', syncError.message);
            }
          });
        }

        const venteFinale = await prisma.vente.findUnique({
          where: { id: venteId },
          include: {
            client: true,
            details: {
              include: {
                produit: { select: { id: true, nom: true, reference: true, prixAchat: true, cump: true } }
              }
            }
          }
        });

        res.json({
          success: true,
          message: isFullCancellation
            ? 'Tous les articles restants ont été annulés — la vente est entièrement annulée'
            : `${detailsToCancel.length} article(s) annulé(s) avec succès`,
          data: venteFinale
        });
      } catch (error) {
        console.error('Erreur lors de l\'annulation d\'articles:', error);

        if (error.message?.includes('Aucune caisse ouverte') || error.message === SESSION_ORIGINE_FERMEE) {
          return res.status(409).json({ success: false, message: error.message });
        }

        res.status(500).json({
          success: false,
          message: 'Erreur lors de l\'annulation des articles'
        });
      }
    }
  );

  /**
   * POST /sales/:id/replace-item
   * Annule un article de la vente ET le remplace par un autre produit, en une
   * seule opération : stock de l'ancien remis, stock du nouveau décrémenté,
   * totaux recalculés au prorata de la remise/TVA globale.
   *
   * Écart de prix (nouveau total − ancien total) :
   *  - négatif : valeur libérée, réglée comme une annulation (dette réduite
   *    d'abord, puis excédent restitué en avance / espèces) ;
   *  - positif : montant dû en plus ; `montantVerse` est encaissé en caisse,
   *    le reste est mis à crédit sur le compte du client (client obligatoire).
   */
  router.post('/:id/replace-item',
    validateId,
    validate(venteSchemas.replaceItem, 'body'),
    async (req, res) => {
      try {
        const venteId = parseInt(req.params.id);
        const { detailId, produitId, quantite, remiseAppliquee, montantVerse } = req.body;

        const vente = await prisma.vente.findUnique({
          where: { id: venteId },
          include: { details: true, client: true, session: true }
        });

        if (!vente) {
          return res.status(404).json({ success: false, message: 'Vente non trouvée' });
        }
        if (vente.statut === 'annulee') {
          return res.status(400).json({ success: false, message: 'Cette vente est annulée' });
        }
        if (!sessionOrigineOuverte(vente.session)) {
          return res.status(409).json({ success: false, message: SESSION_ORIGINE_FERMEE });
        }

        const ancienDetail = vente.details.find((d) => d.id === detailId && !d.annule);
        if (!ancienDetail) {
          return res.status(400).json({ success: false, message: 'Article à remplacer introuvable ou déjà annulé' });
        }

        const nouveauProduit = await prisma.produit.findUnique({
          where: { id: produitId },
          select: { id: true, nom: true, reference: true, estService: true, estActif: true, remiseMaxAutorisee: true, prixUnitaire: true }
        });
        if (!nouveauProduit || nouveauProduit.estActif === false) {
          return res.status(400).json({ success: false, message: 'Produit de remplacement introuvable ou inactif' });
        }
        if (remiseAppliquee > nouveauProduit.remiseMaxAutorisee) {
          return res.status(400).json({
            success: false,
            message: `Remise non autorisée pour ${nouveauProduit.nom}. Maximum autorisé: ${nouveauProduit.remiseMaxAutorisee} FCFA`
          });
        }

        const prixAffiche = nouveauProduit.prixUnitaire;
        const prixUnitaire = prixAffiche - remiseAppliquee;
        if (prixUnitaire < 0) {
          return res.status(400).json({ success: false, message: 'Remise supérieure au prix du produit' });
        }
        const nouveauPrixHT = montantLigne(quantite, prixUnitaire);

        // Contrôle de stock en amont (message clair avant tout calcul d'argent) ;
        // la vérification faisant foi est refaite dans la transaction.
        if (!nouveauProduit.estService) {
          const stockActuel = vente.boutiqueId
            ? await prisma.stockBoutique.findUnique({ where: { boutiqueId_produitId: { boutiqueId: vente.boutiqueId, produitId } } })
            : await prisma.stock.findUnique({ where: { produitId } });
          const rendu = ancienDetail.produitId === produitId ? ancienDetail.quantite : 0;
          const disponible = (stockActuel?.quantiteDisponible || 0) + rendu;
          if (!stockSuffisant(disponible, quantite)) {
            return res.status(400).json({
              success: false,
              message: `Stock insuffisant pour ${nouveauProduit.nom} (${nouveauProduit.reference}). Disponible: ${disponible}, Demandé: ${quantite}`
            });
          }
        }

        // Totaux recalculés : la remise et la TVA globales suivent le sous-total
        const ancienSousTotal = vente.sousTotal;
        const nouveauSousTotal = Math.max(0, ancienSousTotal - ancienDetail.prixTotal + nouveauPrixHT);
        const ratio = ancienSousTotal > 0 ? nouveauSousTotal / ancienSousTotal : 1;
        const nouveauMontantRemise = vente.montantRemise * ratio;
        const nouveauMontantTva = vente.montantTva * ratio;
        const nouveauTotal = nouveauSousTotal - nouveauMontantRemise + nouveauMontantTva;
        const ecart = Math.round((nouveauTotal - vente.montantTotal) * 100) / 100;

        const supplementDu = Math.max(0, ecart);
        if (montantVerse > supplementDu + 0.005) {
          return res.status(400).json({
            success: false,
            message: `Le montant versé (${montantVerse} FCFA) dépasse le supplément dû (${supplementDu} FCFA)`
          });
        }
        const montantEncaisse = Math.min(montantVerse, supplementDu);
        const resteACredit = Math.round((supplementDu - montantEncaisse) * 100) / 100;
        if (resteACredit > 0 && !vente.clientId) {
          return res.status(400).json({
            success: false,
            message: `Supplément de ${supplementDu} FCFA : encaissez-le en totalité ou associez un client pour mettre le reste à crédit`
          });
        }

        console.log(`🔁 Remplacement article ${ancienDetail.id} par produit ${produitId} (vente ${vente.numeroVente}), écart ${ecart} FCFA`);

        const result = await prisma.$transaction(async (tx) => {
          // 1. Ancien article : stock remis, ligne marquée annulée
          await restoreStockForDetail(tx, vente, ancienDetail, `Remplacement article (vente ${vente.numeroVente})`);
          const ancienDetailMaj = await tx.detailVente.update({
            where: { id: ancienDetail.id },
            data: { annule: true, dateAnnulation: new Date() }
          });

          // 2. Nouvel article : vérification et décrément du stock
          if (!nouveauProduit.estService) {
            let stockInitial = 0;
            if (vente.boutiqueId) {
              const stockBoutique = await tx.stockBoutique.findUnique({
                where: { boutiqueId_produitId: { boutiqueId: vente.boutiqueId, produitId } }
              });
              stockInitial = stockBoutique?.quantiteDisponible || 0;
              if (!stockBoutique || !stockSuffisant(stockInitial, quantite)) {
                throw new Error(`Stock insuffisant pour ${nouveauProduit.nom} (${nouveauProduit.reference}). Disponible: ${stockInitial}, Demandé: ${quantite}`);
              }
              await tx.stockBoutique.update({
                where: { id: stockBoutique.id },
                data: { quantiteDisponible: arrondirQte(stockInitial - quantite) }
              });
            } else {
              const stock = await tx.stock.findUnique({ where: { produitId } });
              stockInitial = stock?.quantiteDisponible || 0;
              if (!stock || !stockSuffisant(stockInitial, quantite)) {
                throw new Error(`Stock insuffisant pour ${nouveauProduit.nom} (${nouveauProduit.reference}). Disponible: ${stockInitial}, Demandé: ${quantite}`);
              }
              await tx.stock.update({
                where: { id: stock.id },
                data: { quantiteDisponible: arrondirQte(stockInitial - quantite) }
              });
            }

            await tx.mouvementStock.create({
              data: {
                produitId,
                boutiqueId: vente.boutiqueId || null,
                typeMouvement: 'vente',
                changementQuantite: -quantite,
                stockInitial,
                stockFinal: arrondirQte(stockInitial - quantite),
                notes: `Remplacement article (vente ${vente.numeroVente})`,
                referenceId: venteId,
                typeReference: 'vente'
              }
            });

            try {
              await updateExpirationDatesAfterSale(tx, produitId, quantite);
            } catch (peremptionErr) {
              console.warn('⚠️ Péremption non mise à jour (remplacement):', peremptionErr.message);
            }
          }

          const nouveauDetail = await tx.detailVente.create({
            data: {
              venteId,
              produitId,
              quantite,
              prixUnitaire,
              prixAffiche,
              remiseAppliquee,
              justificationRemise: null,
              prixTotal: nouveauPrixHT
            }
          });

          // 3. Règlement de l'écart
          let venteChamps = { montantPaye: vente.montantPaye, montantRestant: vente.montantRestant, avanceUtilisee: vente.avanceUtilisee };
          let compteClientMaj = null;
          let mouvementCaisse = null;
          let sessionMaj = null;

          if (ecart < -0.005) {
            const reglement = await settleReleasedValue(tx, vente, -ecart, {
              req,
              description: `Remplacement d'article moins cher sur la vente ${vente.numeroVente}`,
              transactionDetail: 'remplacement_article',
              referenceType: 'vente_article_remplace'
            });
            venteChamps = {
              montantPaye: reglement.nouveauMontantPaye,
              montantRestant: reglement.nouveauMontantRestant,
              avanceUtilisee: reglement.nouvelleAvanceUtilisee
            };
            compteClientMaj = reglement.compteClientMaj;
            mouvementCaisse = reglement.cancelMovementCreated;
            sessionMaj = reglement.sessionCorrigee;
          } else if (supplementDu > 0.005) {
            if (montantEncaisse > 0) {
              const sessionOuverte = await getOriginSessionOrThrow(tx, vente);

              mouvementCaisse = await tx.cashMovement.create({
                data: {
                  caisseId: sessionOuverte.caisseId,
                  sessionId: sessionOuverte.id,
                  boutiqueId: sessionOuverte.boutiqueId || vente.boutiqueId || null,
                  type: 'vente',
                  montant: montantEncaisse,
                  description: `Supplément remplacement article - Vente ${vente.numeroVente}`,
                  utilisateurId: req.user?.id || null,
                  metadata: JSON.stringify({
                    categorie: 'vente',
                    referenceType: 'vente_article_remplace',
                    referenceId: venteId,
                    venteReference: vente.numeroVente,
                    supplementDu,
                    montantEncaisse,
                    resteACredit
                  })
                }
              });

              const soldeCourant = sessionOuverte.soldeAttendu != null ? sessionOuverte.soldeAttendu : sessionOuverte.soldeOuverture;
              sessionMaj = await tx.cashSession.update({
                where: { id: sessionOuverte.id },
                data: { soldeAttendu: soldeCourant + montantEncaisse }
              });
              await tx.cashRegister.update({
                where: { id: sessionOuverte.caisseId },
                data: { soldeActuel: { increment: montantEncaisse } }
              });
            }

            if (vente.clientId) {
              let compteClient = await tx.compteClient.findUnique({ where: { clientId: vente.clientId } });
              if (!compteClient) {
                compteClient = await tx.compteClient.create({ data: { clientId: vente.clientId, soldeActuel: 0, limiteCredit: 0 } });
              }
              const soldeApresDebit = compteClient.soldeActuel - supplementDu;
              const nouveauSolde = soldeApresDebit + montantEncaisse;

              compteClientMaj = await tx.compteClient.update({
                where: { clientId: vente.clientId },
                data: { soldeActuel: nouveauSolde }
              });

              await tx.transactionCompte.create({
                data: {
                  typeCompte: 'client',
                  compteId: compteClient.id,
                  typeTransaction: 'achat_credit',
                  typeTransactionDetail: 'remplacement_article',
                  montant: supplementDu,
                  description: `Supplément remplacement article - Vente ${vente.numeroVente}`,
                  referenceType: 'vente_article_remplace',
                  referenceId: venteId,
                  venteId,
                  venteReference: vente.numeroVente,
                  soldeApres: soldeApresDebit
                }
              });
              if (montantEncaisse > 0) {
                await tx.transactionCompte.create({
                  data: {
                    typeCompte: 'client',
                    compteId: compteClient.id,
                    typeTransaction: 'paiement',
                    typeTransactionDetail: 'remplacement_paiement',
                    montant: montantEncaisse,
                    description: `Paiement supplément remplacement article - Vente ${vente.numeroVente}`,
                    referenceType: 'vente_article_remplace',
                    referenceId: venteId,
                    venteId,
                    venteReference: vente.numeroVente,
                    soldeApres: nouveauSolde
                  }
                });
              }
            }

            venteChamps = {
              montantPaye: vente.montantPaye + montantEncaisse,
              montantRestant: vente.montantRestant + resteACredit,
              avanceUtilisee: vente.avanceUtilisee
            };
          }

          const venteMaj = await tx.vente.update({
            where: { id: venteId },
            data: {
              sousTotal: nouveauSousTotal,
              montantRemise: nouveauMontantRemise,
              montantTva: nouveauMontantTva,
              montantTotal: nouveauTotal,
              ...venteChamps,
              ...(venteChamps.montantRestant > 0 && vente.modePaiement === 'comptant' ? { modePaiement: 'credit' } : {})
            }
          });

          return { venteMaj, ancienDetailMaj, nouveauDetail, compteClientMaj, mouvementCaisse, sessionMaj };
        });

        try {
          const syncSvc = syncService || require('../services/sync-service');
          await syncSvc.enqueue('ventes', 'UPDATE', result.venteMaj, req.user?.id);
          await syncSvc.enqueue('details_ventes', 'UPDATE', result.ancienDetailMaj, req.user?.id);
          await syncSvc.enqueue('details_ventes', 'INSERT', result.nouveauDetail, req.user?.id);
        } catch (syncErr) {
          console.warn('⚠️  Sync remplacement article:', syncErr.message);
        }

        if (result.compteClientMaj && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('comptes_clients', 'UPDATE', result.compteClientMaj);
            } catch (syncError) {
              console.error('❌ Erreur sync compte client remplacement article:', syncError.message);
            }
          });
        }

        if (result.mouvementCaisse && syncService) {
          setImmediate(async () => {
            try {
              const syncSvc = syncService || require('../services/sync-service');
              await syncSvc.enqueue('cash_movements', 'INSERT', result.mouvementCaisse);
              if (result.sessionMaj) {
                await syncSvc.enqueue('cash_sessions', 'UPDATE', result.sessionMaj);
                const caisseMaj = await prisma.cashRegister.findUnique({ where: { id: result.mouvementCaisse.caisseId } });
                if (caisseMaj) await syncSvc.enqueue('cash_registers', 'UPDATE', caisseMaj);
              }
            } catch (syncError) {
              console.error('❌ Erreur sync caisse remplacement article:', syncError.message);
            }
          });
        }

        const venteFinale = await prisma.vente.findUnique({
          where: { id: venteId },
          include: {
            client: true,
            details: {
              include: {
                produit: { select: { id: true, nom: true, reference: true, prixAchat: true, cump: true } }
              }
            }
          }
        });

        res.json({
          success: true,
          message: 'Article remplacé avec succès',
          data: venteFinale,
          ecart
        });
      } catch (error) {
        console.error('Erreur lors du remplacement d\'article:', error);

        if (error.message?.includes('Aucune caisse ouverte') || error.message === SESSION_ORIGINE_FERMEE) {
          return res.status(409).json({ success: false, message: error.message });
        }
        if (error.message?.includes('Stock insuffisant')) {
          return res.status(400).json({ success: false, message: error.message });
        }

        res.status(500).json({ success: false, message: 'Erreur lors du remplacement de l\'article' });
      }
    }
  );

  return router;
}

module.exports = createSalesRouter;