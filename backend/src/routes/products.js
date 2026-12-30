/**
 * Routes pour la gestion des produits - LOGESCO v2
 * Endpoints CRUD complets avec recherche, filtrage et pagination
 */

const express = require('express');
const { like } = require('../utils/search');
const { messageProduitService, stockTotalProduit, produitsServiceAvecStock } = require('../utils/service-guard');
const multer = require('multer');
const path = require('path');
const fs = require('fs');
const { validate, validateId, validatePagination } = require('../middleware/validation');
const { authenticateToken } = require('../middleware/auth');
const { BaseResponseDTO, PaginatedResponseDTO, ProduitDTO } = require('../dto');
const { produitSchemas } = require('../validation/schemas');
const logger = require('../utils/logger');
const {
  buildProductSearchConditions,
  buildPrismaQuery,
  sanitizeInput
} = require('../utils/transformers');
const { enregistrerPrixAchatEtRecalculerCump } = require('../services/cump-service');
const installation = require('../utils/installation');
const { prochaineReferenceProduit } = require('../utils/product-reference');
const { normaliserNom, trouverProduitParNom } = require('../services/produit-nom');

// Configuration multer pour les images de produits
const productImageUpload = multer({
  storage: multer.diskStorage({
    destination: (req, file, cb) => {
      const uploadsDir = path.join(
        process.env.LOGESCO_DATA_DIR || process.cwd(),
        'uploads', 'products'
      );
      if (!fs.existsSync(uploadsDir)) {
        fs.mkdirSync(uploadsDir, { recursive: true });
      }
      cb(null, uploadsDir);
    },
    filename: (req, file, cb) => {
      const ext = path.extname(file.originalname).toLowerCase();
      const uniqueName = `product-${Date.now()}-${Math.round(Math.random() * 1e9)}${ext}`;
      cb(null, uniqueName);
    }
  }),
  limits: { fileSize: 5 * 1024 * 1024 }, // 5 MB
  fileFilter: (req, file, cb) => {
    const allowed = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];
    if (allowed.includes(file.mimetype)) {
      cb(null, true);
    } else {
      cb(new Error('Format non supporté. Utilisez JPEG, PNG, WebP ou GIF.'));
    }
  }
});

/**
 * Crée le routeur pour les produits
 * @param {Object} models - Factory de modèles
 * @returns {Object} Routeur Express
 */
function createProductRouter(models) {
  const router = express.Router();

  function getSyncService(req) {
    return req.app.locals.syncService || models.syncService || null;
  }

  /**
   * GET /products
   * Liste tous les produits avec recherche, filtrage et pagination
   */
  router.get('/',
    validatePagination,
    validate(produitSchemas.search, 'query'),
    async (req, res) => {
      try {
        const { page, limit, ...searchParams } = req.query;

        // Construire les conditions de recherche
        const where = buildProductSearchConditions(searchParams);

        // Options de pagination
        const options = buildPrismaQuery({ page, limit });
        options.where = where;
        options.include = { 
          stock: true,
          categorie: true // Inclure les données de catégorie
        };
        options.orderBy = { dateModification: 'desc' };

        // Exécuter la recherche
        const result = await models.produit.search(searchParams, options);

        // Transformer en DTOs
        const produitsDTO = ProduitDTO.fromEntities(result.produits);

        // Réponse paginée
        const response = new PaginatedResponseDTO(
          produitsDTO,
          {
            page: parseInt(page),
            limit: parseInt(limit),
            total: result.total
          },
          'Produits récupérés avec succès'
        );

        res.json(response);

      } catch (error) {
        logger.error('❌ [Products GET] Erreur liste produits', { error: error.message, stack: error.stack });
        console.error('❌ [Products GET] Erreur liste produits:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la récupération des produits')
        );
      }
    }
  );

  /**
   * GET /products/generate-reference
   * Génère automatiquement une nouvelle référence produit
   */
  router.get('/generate-reference',
    async (req, res) => {
      try {
        // Format : PRD + année + séquence 4 chiffres (+ « -P<poste> » hors poste 1) → PRD20260001, PRD20260001-P15
        // Le suffixe de poste évite que deux postes non encore synchronisés donnent la même référence à deux produits.
        const annee = new Date().getFullYear();
        const existants = await models.prisma.produit.findMany({
          where: { reference: { startsWith: `PRD${annee}` } },
          select: { reference: true }
        });
        const newReference = prochaineReferenceProduit({
          annee,
          references: existants.map(p => p.reference),
          suffixe: installation.documentSuffix()
        });

        res.json(BaseResponseDTO.success({ reference: newReference }, 'Référence générée avec succès'));

      } catch (error) {
        console.error('Erreur génération référence:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la génération de la référence')
        );
      }
    }
  );

  /**
   * GET /products/all
   * Récupère tous les produits (pour export)
   */
  router.get('/all', 
    authenticateToken(models.authService),
    async (req, res) => {
      try {
        console.log('📤 Export - Récupération de tous les produits');

        const produits = await models.produit.findMany({
          where: {
            companyId: req.user.companyId
          },
          include: {
            categorie: true,
            stock: true
          },
          orderBy: { nom: 'asc' }
        });

        console.log(`📦 ${produits.length} produits trouvés pour l'export`);

        const produitsDTO = ProduitDTO.fromEntities(produits);
        const response = BaseResponseDTO.success(
          produitsDTO,
          'Tous les produits récupérés pour export'
        );

        res.json(response);

      } catch (error) {
        console.error('Erreur export produits:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de l\'export des produits')
        );
      }
    }
  );

  /**
   * GET /products/barcode/:barcode
   * Recherche un produit par son code-barre
   */
  router.get('/barcode/:barcode',
    async (req, res) => {
      try {
        const { barcode } = req.params;
        
        if (!barcode || barcode.trim() === '') {
          return res.status(400).json(
            BaseResponseDTO.error('Code-barre requis')
          );
        }

        // Rechercher le produit par code-barre exact
        const produit = await models.prisma.produit.findFirst({
          where: {
            codeBarre: barcode.trim(),
            estActif: true
          },
          include: {
            stock: true,
            categorie: true // Inclure les données de catégorie
          }
        });

        if (!produit) {
          return res.status(404).json(
            BaseResponseDTO.error('Aucun produit trouvé avec ce code-barre')
          );
        }

        const produitDTO = ProduitDTO.fromEntity(produit);
        res.json(BaseResponseDTO.success(produitDTO, 'Produit trouvé par code-barre'));

      } catch (error) {
        console.error('Erreur recherche par code-barre:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la recherche par code-barre')
        );
      }
    }
  );

  /**
   * GET /products/categories
   * Liste des catégories de produits
   */
  router.get('/categories',
    async (req, res) => {
      try {
        // Récupérer toutes les catégories depuis la table Category
        const categories = await models.prisma.category.findMany({
          select: { nom: true },
          orderBy: { nom: 'asc' }
        });

        const categoriesList = categories
          .map(c => c.nom)
          .filter(nom => nom && nom.trim().length > 0);

        res.json(BaseResponseDTO.success(categoriesList, 'Catégories récupérées'));

      } catch (error) {
        console.error('Erreur catégories:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la récupération des catégories')
        );
      }
    }
  );

  /**
   * GET /products/:id
   * Récupère un produit par son ID
   */
  /**
   * GET /products/service-with-stock
   * Produits marqués « service » qui ont pourtant reçu du stock (probablement des produits
   * physiques mal marqués) : quantités reçues, vendues sans sortie de stock, stock affiché.
   */
  router.get('/service-with-stock',
    authenticateToken(models.authService),
    async (req, res) => {
      try {
        const produits = await produitsServiceAvecStock(models.prisma);
        res.json(BaseResponseDTO.success({
          produits,
          total: produits.length,
          unitesVenduesSansSortie: produits.reduce((s, p) => s + p.quantiteVendue, 0)
        }, 'Produits à vérifier'));
      } catch (error) {
        console.error('Erreur liste produits service avec stock:', error);
        res.status(500).json(BaseResponseDTO.error('Erreur lors de la recherche des produits à vérifier'));
      }
    }
  );

  /**
   * POST /products/:id/mark-physical
   * Corrige un produit marqué « service » à tort : il redevient un produit physique géré en stock.
   * (Ne modifie ni le stock ni l'historique : la régularisation des ventes passées est une
   * décision à part.)
   */
  router.post('/:id/mark-physical',
    authenticateToken(models.authService),
    validateId,
    async (req, res) => {
      try {
        const produit = await models.prisma.produit.findUnique({ where: { id: parseInt(req.params.id) } });
        if (!produit) {
          return res.status(404).json(BaseResponseDTO.error('Produit non trouvé'));
        }
        if (!produit.estService) {
          return res.json(BaseResponseDTO.success({ id: produit.id, estService: false }, 'Ce produit est déjà un produit physique'));
        }
        const maj = await models.prisma.produit.update({
          where: { id: produit.id },
          data: { estService: false },
          select: { id: true, nom: true, estService: true }
        });
        res.json(BaseResponseDTO.success(maj, 'Produit remis en produit physique'));
      } catch (error) {
        console.error('Erreur mark-physical:', error);
        res.status(500).json(BaseResponseDTO.error('Erreur lors de la modification du produit'));
      }
    }
  );

  router.get('/:id',
    validateId,
    async (req, res) => {
      try {
        const produit = await models.produit.findById(req.params.id, {
          include: {
            stock: true,
            categorie: true, // Inclure les données de catégorie
            mouvementsStock: {
              take: 10,
              orderBy: { dateMouvement: 'desc' }
            }
          }
        });

        if (!produit) {
          return res.status(404).json(
            BaseResponseDTO.error('Produit non trouvé')
          );
        }

        const produitDTO = ProduitDTO.fromEntity(produit);
        res.json(BaseResponseDTO.success(produitDTO, 'Produit récupéré avec succès'));

      } catch (error) {
        console.error('Erreur récupération produit:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la récupération du produit')
        );
      }
    }
  );

  /**
   * POST /products
   * Crée un nouveau produit
   */
  router.post('/',
    authenticateToken(models.authService),
    validate(produitSchemas.create),
    async (req, res) => {
      try {
        const produitData = req.body;

        // Vérifier l'unicité de la référence
        const existingProduct = await models.prisma.produit.findMany({
          where: { reference: produitData.reference }
        });

        if (existingProduct.length > 0) {
          return res.status(409).json(
            BaseResponseDTO.error('Cette référence produit existe déjà', [
              {
                field: 'reference',
                message: 'La référence doit être unique',
                value: produitData.reference
              }
            ])
          );
        }

        // Deux articles ne peuvent pas porter le même nom
        const memeNom = await trouverProduitParNom(models.prisma, produitData.nom);
        if (memeNom) {
          return res.status(409).json(
            BaseResponseDTO.error(`Un article nommé « ${memeNom.nom} » existe déjà (référence ${memeNom.reference})`, [
              { field: 'nom', message: 'Le nom doit être unique', value: produitData.nom }
            ])
          );
        }

        // Gérer la conversion de catégorie nom -> ID
        let categorieId = null;
        if (produitData.categorie && produitData.categorie.trim() !== '') {
          const category = await models.prisma.category.findUnique({
            where: { nom: produitData.categorie.trim() }
          });
          
          if (category) {
            categorieId = category.id;
          }
        }

        // Créer le produit avec le nouveau schema
        const produit = await models.prisma.produit.create({
          data: {
            reference: produitData.reference,
            nom: produitData.nom,
            description: produitData.description || null,
            prixUnitaire: produitData.prixUnitaire,
            prixAchat: produitData.prixAchat || null,
            codeBarre: produitData.codeBarre || null,
            categorieId: categorieId,
            seuilStockMinimum: produitData.seuilStockMinimum || 0,
            remiseMaxAutorisee: produitData.remiseMaxAutorisee || 0,
            estActif: produitData.estActif !== undefined ? produitData.estActif : true,
            estService: produitData.estService !== undefined ? produitData.estService : false
          },
          include: {
            categorie: true // Inclure les données de catégorie dans la réponse
          }
        });

        // Créer automatiquement une entrée de stock pour les produits physiques
        if (!produit.estService) {
          await models.prisma.stock.create({
            data: {
              produitId: produit.id,
              quantiteDisponible: produitData.quantiteInitiale || 0,
              quantiteReservee: 0
            }
          });

          // Alimenter stock_boutiques pour la boutique de l'utilisateur connecté
          const quantiteInitiale = produitData.quantiteInitiale || 0;
          let boutiqueId = null;

          // Chercher la boutique de l'utilisateur
          if (req.user?.id) {
            const assignment = await models.prisma.userBoutiqueAssignment.findFirst({
              where: { utilisateurId: req.user.id, isActive: true },
              orderBy: { id: 'desc' }
            });
            boutiqueId = assignment?.boutiqueId ?? null;
          }

          // Fallback : boutique principale
          if (!boutiqueId) {
            const boutiquePrincipale = await models.prisma.boutique.findFirst({
              where: { estPrincipale: true }
            });
            boutiqueId = boutiquePrincipale?.id ?? null;
          }

          if (boutiqueId) {
            await models.prisma.stockBoutique.upsert({
              where: { boutiqueId_produitId: { boutiqueId, produitId: produit.id } },
              update: { quantiteDisponible: quantiteInitiale },
              create: {
                boutiqueId,
                produitId: produit.id,
                quantiteDisponible: quantiteInitiale,
                quantiteReservee: 0
              }
            });
            // Note: le hook Prisma stockBoutique.upsert → syncRecord déclenche la sync automatiquement
          }
          // Note: le hook Prisma stock.create → syncRecord déclenche la sync automatiquement
        }

        const produitDTO = ProduitDTO.fromEntity(produit);
        res.status(201).json(
          BaseResponseDTO.success(produitDTO, 'Produit créé avec succès')
        );

        // Synchronisation cloud
        const syncService = getSyncService(req);
        if (syncService) {
          await syncService.logOperation('produits', 'INSERT', produit, req.user?.id);
        }

      } catch (error) {
        console.error('Erreur création produit:', error.message);

        if (error.code === 'P2002') {
          return res.status(409).json(
            BaseResponseDTO.error('Référence produit déjà utilisée')
          );
        }

        // Erreur de validation Joi
        if (error.name === 'ValidationError') {
          return res.status(400).json(
            BaseResponseDTO.error('Erreur de validation', error.details)
          );
        }

        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la création du produit: ' + error.message)
        );
      }
    }
  );

  /**
   * PUT /products/:id
   * Met à jour un produit existant
   */
  router.put('/:id',
    authenticateToken(models.authService),
    validateId,
    validate(produitSchemas.update),
    async (req, res) => {
      try {
        const produitId = req.params.id;
        const updateData = sanitizeInput(req.body);

        // Vérifier que le produit existe
        const existingProduct = await models.produit.findById(produitId);
        if (!existingProduct) {
          return res.status(404).json(
            BaseResponseDTO.error('Produit non trouvé')
          );
        }

        // Passer un produit en « service » alors qu'il a du stock le ferait sortir de la gestion de
        // stock : ses ventes ne le diminueraient plus jamais.
        if (updateData.estService === true && !existingProduct.estService) {
          const enStock = await stockTotalProduit(models.prisma, produitId);
          if (enStock !== 0) {
            return res.status(409).json(BaseResponseDTO.error(
              `Ce produit a ${enStock} unité(s) en stock : il ne peut pas être marqué « service » (un service n'a pas de stock). `
              + `Videz d'abord son stock, ou laissez-le comme produit physique.`
            ));
          }
        }

        // Vérifier l'unicité de la référence si elle est modifiée
        if (updateData.reference && updateData.reference !== existingProduct.reference) {
          const duplicateRef = await models.prisma.produit.findMany({
            where: {
              reference: updateData.reference,
              id: { not: parseInt(produitId) }
            }
          });

          if (duplicateRef.length > 0) {
            return res.status(409).json(
              BaseResponseDTO.error('Cette référence produit existe déjà')
            );
          }
        }

        // Nom unique (contrôlé seulement s'il change : un doublon déjà présent ne bloque pas les autres modifications)
        if (updateData.nom && normaliserNom(updateData.nom) !== normaliserNom(existingProduct.nom)) {
          const memeNom = await trouverProduitParNom(models.prisma, updateData.nom, produitId);
          if (memeNom) {
            return res.status(409).json(
              BaseResponseDTO.error(`Un article nommé « ${memeNom.nom} » existe déjà (référence ${memeNom.reference})`, [
              { field: 'nom', message: 'Le nom doit être unique', value: updateData.nom }
            ])
            );
          }
        }

        // Préparer les données de mise à jour avec conversion de types
        const dataToUpdate = {};

        // Copier tous les champs et convertir les types si nécessaire
        for (const [key, value] of Object.entries(updateData)) {
          if (key === 'categorie') {
            // Gérer la conversion de catégorie nom -> ID
            if (value && value.trim() !== '') {
              const category = await models.prisma.category.findUnique({
                where: { nom: value.trim() }
              });
              
              if (category) {
                dataToUpdate.categorieId = category.id;
              } else {
                dataToUpdate.categorieId = null;
              }
            } else {
              dataToUpdate.categorieId = null;
            }
          } else if (key === 'prixUnitaire' || key === 'prixAchat' || key === 'remiseMaxAutorisee') {
            // Convertir les prix en Float
            if (value !== null && value !== undefined && value !== '') {
              dataToUpdate[key] = parseFloat(value);
            }
          } else if (key === 'seuilStockMinimum') {
            // Convertir le seuil en Int
            if (value !== null && value !== undefined && value !== '') {
              dataToUpdate[key] = parseInt(value);
            }
          } else if (key === 'estActif' || key === 'estService' || key === 'gestionPeremption') {
            // Convertir les booléens
            if (typeof value === 'string') {
              dataToUpdate[key] = value === 'true' || value === true;
            } else {
              dataToUpdate[key] = !!value;
            }
          } else if (key !== 'categorieId') {
            // Copier les autres champs
            dataToUpdate[key] = value;
          }
        }

        // Réactivation explicite d'un produit désactivé : seule une modification de ce type peut annuler une
        // désactivation dans le cloud (voir actifCollant dans sync-service.js)
        const reactivation = existingProduct.estActif === false && dataToUpdate.estActif === true;

        // Mettre à jour le produit avec Prisma directement
        const produitUpdated = await models.prisma.produit.update({
          where: { id: parseInt(produitId) },
          data: dataToUpdate,
          include: { 
            stock: true,
            categorie: true // Inclure les données de catégorie
          }
        });

        // Si le prixAchat a été modifié, enregistrer dans l'historique et recalculer le CUMP
        if (dataToUpdate.prixAchat !== undefined && dataToUpdate.prixAchat > 0) {
          await enregistrerPrixAchatEtRecalculerCump(
            models.prisma,
            parseInt(produitId),
            dataToUpdate.prixAchat,
            'manuel'
          );
          // Recharger le produit pour avoir le cump à jour
          const produitAvecCump = await models.prisma.produit.findUnique({
            where: { id: parseInt(produitId) },
            include: { stock: true, categorie: true }
          });
          const produitDTO = ProduitDTO.fromEntity(produitAvecCump);
          // Synchronisation cloud
          const syncService = getSyncService(req);
          if (syncService) {
            await syncService.logOperation('produits', 'UPDATE', reactivation ? { ...produitAvecCump, __reactivation: true } : produitAvecCump, req.user?.id);
          }
          return res.json(BaseResponseDTO.success(produitDTO, 'Produit mis à jour avec succès'));
        }

        const produitDTO = ProduitDTO.fromEntity(produitUpdated);
        // Synchronisation cloud
        const syncServiceUpd = getSyncService(req);
        if (syncServiceUpd) {
          await syncServiceUpd.logOperation('produits', 'UPDATE', reactivation ? { ...produitUpdated, __reactivation: true } : produitUpdated, req.user?.id);
        }
        res.json(BaseResponseDTO.success(produitDTO, 'Produit mis à jour avec succès'));

      } catch (error) {
        console.error('Erreur mise à jour produit:', error.message);

        if (error.code === 'P2002') {
          return res.status(409).json(
            BaseResponseDTO.error('Référence produit déjà utilisée')
          );
        }

        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la mise à jour du produit: ' + error.message)
        );
      }
    }
  );

  /**
   * GET /products/:id/test-auth
   * Test d'authentification pour un produit spécifique
   */
  router.get('/:id/test-auth',
    authenticateToken(models.authService),
    validateId,
    async (req, res) => {
      try {
        const produitId = parseInt(req.params.id);
        console.log(`🧪 Test auth pour produit ID: ${produitId}`);
        console.log('👤 Utilisateur authentifié:', req.user);
        
        res.json(BaseResponseDTO.success({
          produitId,
          user: req.user,
          message: 'Authentification réussie'
        }, 'Test d\'authentification réussi'));
        
      } catch (error) {
        console.error('Erreur test auth:', error);
        res.status(500).json(BaseResponseDTO.error('Erreur test auth'));
      }
    }
  );

  /**
   * DELETE /products/:id
   * Supprime un produit (soft delete en désactivant)
   */
  router.delete('/:id',
    authenticateToken(models.authService),
    validateId,
    async (req, res) => {
      try {
        const produitId = parseInt(req.params.id);

        console.log(`=== SUPPRESSION PRODUIT ID: ${produitId} ===`);
        console.log('Paramètres reçus:', req.params);
        console.log('Headers:', req.headers.authorization ? 'Token présent' : 'Pas de token');
        
        // Vérifier que l'ID est valide
        if (isNaN(produitId) || produitId <= 0) {
          console.log('❌ ID invalide:', req.params.id);
          return res.status(400).json(
            BaseResponseDTO.error('ID de produit invalide')
          );
        }

        console.log('🔍 Recherche du produit...');
        
        // Vérifier que le produit existe
        const existingProduct = await models.prisma.produit.findUnique({
          where: { id: produitId }
        });
        
        if (!existingProduct) {
          console.log('❌ Produit non trouvé');
          return res.status(404).json(
            BaseResponseDTO.error('Produit non trouvé')
          );
        }

        console.log('✅ Produit trouvé:', existingProduct.reference);
        console.log('📋 Détails produit:', {
          id: existingProduct.id,
          reference: existingProduct.reference,
          nom: existingProduct.nom,
          estActif: existingProduct.estActif
        });

        console.log('🔍 Vérification des relations...');
        
        // Vérifier s'il y a des transactions liées
        let hasTransactions = 0;
        let hasOrders = 0;
        
        try {
          console.log('📊 Vérification table detailVente...');
          // Vérifier si la table existe d'abord
          const tableExists = await models.prisma.$queryRaw`
            SELECT name FROM sqlite_master WHERE type='table' AND name='detailVente';
          `;
          
          if (tableExists.length > 0) {
            hasTransactions = await models.prisma.detailVente.count({
              where: { produitId: produitId }
            });
            console.log(`✅ detailVente: ${hasTransactions} transactions`);
          } else {
            console.log('⚠️ Table detailVente n\'existe pas encore');
          }
        } catch (e) {
          console.log('⚠️ Erreur vérification detailVente:', e.message);
        }

        try {
          console.log('📊 Vérification table detailCommandeApprovisionnement...');
          // Vérifier si la table existe d'abord
          const tableExists = await models.prisma.$queryRaw`
            SELECT name FROM sqlite_master WHERE type='table' AND name='detailCommandeApprovisionnement';
          `;
          
          if (tableExists.length > 0) {
            hasOrders = await models.prisma.detailCommandeApprovisionnement.count({
              where: { produitId: produitId }
            });
            console.log(`✅ detailCommandeApprovisionnement: ${hasOrders} commandes`);
          } else {
            console.log('⚠️ Table detailCommandeApprovisionnement n\'existe pas encore');
          }
        } catch (e) {
          console.log('⚠️ Erreur vérification detailCommandeApprovisionnement:', e.message);
        }

        // Vérifier aussi les mouvements de stock
        let hasStockMovements = 0;
        try {
          console.log('📊 Vérification table mouvementStock...');
          const tableExists = await models.prisma.$queryRaw`
            SELECT name FROM sqlite_master WHERE type='table' AND name='mouvementStock';
          `;
          
          if (tableExists.length > 0) {
            hasStockMovements = await models.prisma.mouvementStock.count({
              where: { produitId: produitId }
            });
            console.log(`✅ mouvementStock: ${hasStockMovements} mouvements`);
          } else {
            console.log('⚠️ Table mouvementStock n\'existe pas encore');
          }
        } catch (e) {
          console.log('⚠️ Erreur vérification mouvementStock:', e.message);
        }

        console.log(`📊 Résumé - Transactions: ${hasTransactions}, Commandes: ${hasOrders}, Mouvements: ${hasStockMovements}`);

        if (hasTransactions > 0 || hasOrders > 0 || hasStockMovements > 0) {
          // Soft delete : désactiver le produit au lieu de le supprimer
          const produitDeactivated = await models.prisma.produit.update({
            where: { id: produitId },
            data: { estActif: false }
          });

          const produitDTO = ProduitDTO.fromEntity(produitDeactivated);
          console.log('✅ Produit désactivé (soft delete)');
          // Synchronisation cloud
          const syncService = getSyncService(req);
          if (syncService) {
            await syncService.logOperation('produits', 'UPDATE', produitDeactivated, req.user?.id);
          }
          return res.json(
            BaseResponseDTO.success(
              produitDTO,
              'Produit désactivé (des transactions existent)'
            )
          );
        }

        // Tentative de suppression complète
        try {
          await models.prisma.produit.delete({
            where: { id: produitId }
          });
          console.log('✅ Produit supprimé définitivement');
          // Synchronisation cloud
          const syncServiceDel = getSyncService(req);
          if (syncServiceDel) {
            await syncServiceDel.logOperation('produits', 'DELETE', { id: produitId }, req.user?.id);
          }
          res.json(BaseResponseDTO.success(null, 'Produit supprimé avec succès'));
        } catch (deleteError) {
          // Si la suppression échoue à cause d'une contrainte, faire un soft delete
          if (deleteError.code === 'P2003' || deleteError.message.includes('Foreign key constraint')) {
            console.log('⚠️ Contrainte de clé étrangère détectée, soft delete appliqué');
            const produitDeactivated = await models.prisma.produit.update({
              where: { id: produitId },
              data: { estActif: false }
            });

            const produitDTO = ProduitDTO.fromEntity(produitDeactivated);
            // Synchronisation cloud
            const syncServiceFallback = getSyncService(req);
            if (syncServiceFallback) {
              await syncServiceFallback.logOperation('produits', 'UPDATE', produitDeactivated, req.user?.id);
            }
            return res.json(
              BaseResponseDTO.success(
                produitDTO,
                'Produit désactivé (utilisé dans d\'autres enregistrements)'
              )
            );
          }
          // Si c'est une autre erreur, la relancer
          throw deleteError;
        }

      } catch (error) {
        console.error('=== ERREUR SUPPRESSION PRODUIT ===');
        console.error('Type:', error.constructor.name);
        console.error('Code:', error.code);
        console.error('Message:', error.message);
        console.error('Stack:', error.stack);
        console.error('================================');
        
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la suppression du produit: ' + error.message)
        );
      }
    }
  );

  /**
   * GET /products/search/suggestions
   * Suggestions de recherche pour l'autocomplétion
   */
  router.get('/search/suggestions',
    validate(produitSchemas.search, 'query'),
    async (req, res) => {
      try {
        const { q } = req.query;

        if (!q || q.length < 2) {
          return res.json(BaseResponseDTO.success([], 'Requête trop courte'));
        }

        const suggestions = await models.prisma.produit.findMany({
          where: {
            OR: [
              { nom: like(q) },
              { reference: like(q) }
            ],
            estActif: true
          },
          select: {
            id: true,
            reference: true,
            nom: true,
            prixUnitaire: true
          },
          take: 10,
          orderBy: { nom: 'asc' }
        });

        res.json(BaseResponseDTO.success(suggestions, 'Suggestions récupérées'));

      } catch (error) {
        console.error('Erreur suggestions:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la récupération des suggestions')
        );
      }
    }
  );

  /**
   * GET /products/check-reference
   * Vérifie l'unicité d'une référence produit
   */
  router.get('/check-reference',
    validate(produitSchemas.checkReference, 'query'),
    async (req, res) => {
      try {
        const { reference, exclude_id } = req.query;

        const whereCondition = {
          reference: reference,
        };

        // Exclure le produit en cours d'édition si spécifié
        if (exclude_id) {
          whereCondition.id = { not: parseInt(exclude_id) };
        }

        const existingProduct = await models.prisma.produit.findMany({
          where: whereCondition
        });

        const isUnique = existingProduct.length === 0;

        res.json(BaseResponseDTO.success({ is_unique: isUnique }, 'Vérification de référence effectuée'));

      } catch (error) {
        console.error('Erreur vérification référence:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la vérification de la référence')
        );
      }
    }
  );

  /**
   * GET /products/low-stock
   * Produits avec stock faible
   */
  router.get('/low-stock',
    authenticateToken(models.authService),
    validatePagination,
    async (req, res) => {
      try {
        const { page, limit } = req.query;
        const options = buildPrismaQuery({ page, limit });

        const produits = await models.produit.findLowStock();
        const total = produits.length;

        // Appliquer la pagination manuellement
        const startIndex = (parseInt(page) - 1) * parseInt(limit);
        const paginatedProducts = produits.slice(startIndex, startIndex + parseInt(limit));

        const produitsDTO = ProduitDTO.fromEntities(paginatedProducts);

        const response = new PaginatedResponseDTO(
          produitsDTO,
          {
            page: parseInt(page),
            limit: parseInt(limit),
            total
          },
          'Produits en stock faible récupérés'
        );

        res.json(response);

      } catch (error) {
        console.error('Erreur stock faible:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de la récupération des produits en stock faible')
        );
      }
    }
  );



  /**
   * POST /products/import
   * Importe des produits en lot
   */
  router.post('/import',
    authenticateToken(models.authService),
    async (req, res) => {
      try {
        console.log('📥 Import - Début de l\'import des produits');
        const { products } = req.body;

        if (!products || !Array.isArray(products)) {
          return res.status(400).json(
            BaseResponseDTO.error('Liste de produits invalide')
          );
        }

        console.log(`📦 ${products.length} produits à importer`);

        const importedProducts = [];
        const errors = [];

        // Traitement par lot pour éviter les problèmes de performance
        for (let i = 0; i < products.length; i++) {
          const productData = products[i];
          
          try {
            // Vérifier que la référence n'existe pas déjà
            const existingProduct = await models.produit.findFirst({
              where: {
                reference: productData.reference,
                companyId: req.user.companyId
              }
            });

            if (existingProduct) {
              errors.push({
                index: i,
                reference: productData.reference,
                error: 'Référence déjà existante'
              });
              continue;
            }

            if (await trouverProduitParNom(models.prisma, productData.nom)) {
              errors.push({ index: i, reference: productData.reference, error: 'Un article porte déjà ce nom' });
              continue;
            }

            // Traiter la catégorie si elle existe
            let categorieId = null;
            if (productData.categorie) {
              // Chercher ou créer la catégorie
              let category = await models.prisma.category.findFirst({
                where: { nom: productData.categorie }
              });
              
              if (!category) {
                // Créer la catégorie si elle n'existe pas
                category = await models.prisma.category.create({
                  data: {
                    nom: productData.categorie,
                    description: `Catégorie ${productData.categorie}`
                  }
                });
              }
              
              categorieId = category.id;
            }

            // Préparer les données du produit sans le champ categorie
            const { categorie, ...productDataWithoutCategorie } = productData;

            // Créer le produit
            const newProduct = await models.produit.create({
              ...productDataWithoutCategorie,
              categorieId,
              companyId: req.user.companyId,
              dateCreation: new Date(),
              dateModification: new Date()
            });

            importedProducts.push(newProduct);
            console.log(`✅ Produit importé: ${newProduct.reference}`);

          } catch (error) {
            console.error(`❌ Erreur import produit ${i}:`, error);
            errors.push({
              index: i,
              reference: productData.reference || 'N/A',
              error: error.message
            });
          }
        }

        console.log(`📊 Import terminé: ${importedProducts.length} succès, ${errors.length} erreurs`);

        const importedDTO = ProduitDTO.fromEntities(importedProducts);
        const response = BaseResponseDTO.success(
          {
            imported: importedDTO,
            errors: errors,
            summary: {
              total: products.length,
              imported: importedProducts.length,
              errors: errors.length
            }
          },
          `Import terminé: ${importedProducts.length} produits importés`
        );

        res.status(201).json(response);

      } catch (error) {
        console.error('Erreur import produits:', error);
        res.status(500).json(
          BaseResponseDTO.error('Erreur lors de l\'import des produits')
        );
      }
    }
  );

  /**
   * POST /products/:id/image
   * Upload ou remplace l'image d'un produit
   */
  router.post('/:id/image',
    authenticateToken(models.authService),
    validateId,
    (req, res, next) => {
      productImageUpload.single('image')(req, res, (err) => {
        if (err instanceof multer.MulterError) {
          return res.status(400).json(BaseResponseDTO.error(`Erreur upload: ${err.message}`));
        } else if (err) {
          return res.status(400).json(BaseResponseDTO.error(err.message));
        }
        next();
      });
    },
    async (req, res) => {
      try {
        if (!req.file) {
          console.log('❌ Upload image: aucun fichier reçu. req.files:', req.files, '| Content-Type:', req.headers['content-type']);
          return res.status(400).json(BaseResponseDTO.error('Aucun fichier fourni'));
        }

        const produit = await models.prisma.produit.findUnique({
          where: { id: parseInt(req.params.id) }
        });

        if (!produit) {
          fs.unlinkSync(req.file.path);
          return res.status(404).json(BaseResponseDTO.error('Produit non trouvé'));
        }

        // Supprimer l'ancienne image si elle existe
        if (produit.imageUrl) {
          const oldPath = path.join(
            process.env.LOGESCO_DATA_DIR || process.cwd(),
            'uploads', 'products', produit.imageUrl
          );
          if (fs.existsSync(oldPath)) fs.unlinkSync(oldPath);
        }

        const updated = await models.prisma.produit.update({
          where: { id: parseInt(req.params.id) },
          data: { imageUrl: req.file.filename }
        });

        // Notifier le service de sync si disponible
        const syncService = getSyncService(req);
        if (syncService) {
          await syncService.logOperation('UPDATE', 'produits', updated.id, updated);
        }

        res.json(BaseResponseDTO.success(
          { imageUrl: req.file.filename },
          'Image produit mise à jour avec succès'
        ));

      } catch (error) {
        if (req.file && fs.existsSync(req.file.path)) fs.unlinkSync(req.file.path);
        console.error('Erreur upload image produit:', error);
        res.status(500).json(BaseResponseDTO.error('Erreur lors de l\'upload de l\'image'));
      }
    }
  );

  /**
   * DELETE /products/:id/image
   * Supprime l'image d'un produit
   */
  router.delete('/:id/image',
    authenticateToken(models.authService),
    validateId,
    async (req, res) => {
      try {
        const produit = await models.prisma.produit.findUnique({
          where: { id: parseInt(req.params.id) }
        });

        if (!produit) {
          return res.status(404).json(BaseResponseDTO.error('Produit non trouvé'));
        }

        if (!produit.imageUrl) {
          return res.status(404).json(BaseResponseDTO.error('Ce produit n\'a pas d\'image'));
        }

        const imagePath = path.join(
          process.env.LOGESCO_DATA_DIR || process.cwd(),
          'uploads', 'products', produit.imageUrl
        );
        if (fs.existsSync(imagePath)) fs.unlinkSync(imagePath);

        await models.prisma.produit.update({
          where: { id: parseInt(req.params.id) },
          data: { imageUrl: null }
        });

        res.json(BaseResponseDTO.success(null, 'Image supprimée avec succès'));

      } catch (error) {
        console.error('Erreur suppression image produit:', error);
        res.status(500).json(BaseResponseDTO.error('Erreur lors de la suppression de l\'image'));
      }
    }
  );

  return router;
}

module.exports = { createProductRouter };