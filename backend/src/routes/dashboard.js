const express = require('express');
const { PrismaClient } = require('../config/prisma-client.js');
const { statistiquesVentes, ventesParJour } = require('../services/dashboard-ventes');
const { recupererActivitesRecentes } = require('../services/recent-activities');

const prisma = new PrismaClient();

/**
 * Crée le routeur pour les statistiques du dashboard
 * @param {Object} dependencies - Les dépendances injectées
 * @returns {Router}
 */
function createDashboardRouter(dependencies) {
  const router = express.Router();

  // GET /dashboard/stats - Statistiques générales
  router.get('/stats', async (req, res) => {
    try {
      console.log('📊 [DashboardRouter] Récupération des statistiques générales...');
      const boutiqueId = req.query.boutiqueId ? parseInt(req.query.boutiqueId) : null;
      const venteWhere = { statut: { not: 'annulee' }, ...(boutiqueId ? { boutiqueId } : {}) };

      const totalProducts = await prisma.produit.count({
        where: {
          estActif: true,
          ...(boutiqueId ? { stocksBoutiques: { some: { boutiqueId } } } : {})
        }
      });
      const totalUsers = await prisma.utilisateur.count();
      const activeUsers = await prisma.utilisateur.count({ where: { isActive: true } });

      // Calculer les ventes totales (tous les temps, pas seulement ce mois)
      let totalSales = 0, totalRevenue = 0.0;
      try {
        totalSales = await prisma.vente.count({ where: venteWhere });
        const salesSum = await prisma.vente.aggregate({ where: venteWhere, _sum: { montantTotal: true } });
        totalRevenue = salesSum._sum.montantTotal || 0.0;
      } catch (e) {
        console.log('⚠️ [DashboardRouter] Erreur calcul ventes:', e.message);
      }

      let pendingOrders = 0;
      try { 
        pendingOrders = await prisma.commandeApprovisionnement.count({ 
          where: { 
            statut: 'EN_ATTENTE',
            ...(boutiqueId ? { boutiqueId } : {})
          } 
        }); 
      } catch (e) {
        console.log('⚠️ [DashboardRouter] Erreur calcul commandes:', e.message);
      }

      // Calculer les produits en stock faible (quantité < seuilAlerte)
      let lowStockProducts = 0;
      try {
        const stocks = await prisma.stockBoutique.findMany({
          where: boutiqueId ? { boutiqueId } : {},
          select: { quantiteDisponible: true, produit: { select: { seuilStockMinimum: true } } }
        });
        lowStockProducts = stocks.filter(s => s.quantiteDisponible < (s.produit?.seuilStockMinimum ?? 0)).length;
      } catch (e) {
        console.log('⚠️ [DashboardRouter] Erreur calcul stock faible:', e.message);
      }

      const stats = { 
        totalProducts, 
        totalUsers, 
        activeUsers, 
        totalSales, 
        totalRevenue, 
        pendingOrders, 
        lowStockProducts, 
        monthlyGrowth: 0.0 
      };
      console.log('✅ [DashboardRouter] Statistiques calculées:', stats);
      res.json({ success: true, data: stats });
    } catch (error) {
      console.error('❌ [DashboardRouter] Erreur statistiques générales:', error);
      res.status(500).json({ success: false, error: { message: 'Erreur lors de la récupération des statistiques', code: 'STATS_FETCH_ERROR' } });
    }
  });

  // GET /dashboard/sales-stats - Statistiques de ventes
  router.get('/sales-stats', async (req, res) => {
    try {
      console.log('💰 [DashboardRouter] Récupération des statistiques de ventes...');
      const boutiqueId = req.query.boutiqueId ? parseInt(req.query.boutiqueId) : null;
      const baseWhere = { statut: { not: 'annulee' }, ...(boutiqueId ? { boutiqueId } : {}) };

      let salesStats = {
        todaySales: 0, todayRevenue: 0.0,
        weekSales: 0, weekRevenue: 0.0,
        monthSales: 0, monthRevenue: 0.0,
        topProducts: []
      };

      try {
        // Comparaison de dates faite en JS : voir services/dashboard-ventes.js (dates stockées en texte dans SQLite)
        salesStats = { ...(await statistiquesVentes(prisma, baseWhere)), topProducts: [] };
        console.log('✅ [DashboardRouter] Stats calculées:', salesStats);
      } catch (e) {
        console.log('⚠️ [DashboardRouter] Erreur calcul stats ventes:', e.message);
      }

      console.log('✅ [DashboardRouter] Statistiques de ventes calculées:', salesStats);
      res.json({ success: true, data: salesStats });
    } catch (error) {
      console.error('❌ [DashboardRouter] Erreur statistiques de ventes:', error);
      res.status(500).json({ success: false, error: { message: 'Erreur lors de la récupération des statistiques de ventes', code: 'SALES_STATS_FETCH_ERROR' } });
    }
  });

  // GET /dashboard/recent-activities - Activités récentes (toutes les opérations importantes, voir services/recent-activities.js)
  router.get('/recent-activities', async (req, res) => {
    try {
      const boutiqueId = req.query.boutiqueId ? parseInt(req.query.boutiqueId) : null;

      // Rôle de l'utilisateur : les dépenses, les caisses et les utilisateurs ne sont montrés qu'à qui y a accès
      let role = null;
      if (req.user?.id) {
        const utilisateur = await prisma.utilisateur.findUnique({ where: { id: req.user.id }, include: { role: true } });
        role = utilisateur?.role || null;
      }

      const activities = await recupererActivitesRecentes(prisma, { boutiqueId, limit: req.query.limit, role });
      res.json({ success: true, data: activities });
    } catch (error) {
      console.error('❌ [DashboardRouter] Erreur activités récentes:', error);
      res.status(500).json({
        success: false,
        error: {
          message: 'Erreur lors de la récupération des activités récentes',
          code: 'ACTIVITIES_FETCH_ERROR'
        }
      });
    }
  });

  // GET /dashboard/sales-chart - Données du graphique des ventes
  router.get('/sales-chart', async (req, res) => {
    try {
      console.log('📈 [DashboardRouter] Récupération des données du graphique...');
      const boutiqueId = req.query.boutiqueId ? parseInt(req.query.boutiqueId) : null;
      const baseWhere = { statut: { not: 'annulee' }, ...(boutiqueId ? { boutiqueId } : {}) };

      let chartData = [];
      try {
        chartData = await ventesParJour(prisma, baseWhere, new Date(), 7);
      } catch (e) {
        console.log('⚠️ [DashboardRouter] Erreur calcul graphique:', e.message);
      }

      console.log(`✅ [DashboardRouter] Données graphique générées pour ${chartData.length} jours`);
      res.json({ success: true, data: chartData });
    } catch (error) {
      console.error('❌ [DashboardRouter] Erreur données graphique:', error);
      res.status(500).json({ success: false, error: { message: 'Erreur lors de la récupération des données du graphique', code: 'CHART_DATA_FETCH_ERROR' } });
    }
  });

  // GET /dashboard/category-sales - Répartition des ventes par catégories
  router.get('/category-sales', async (req, res) => {
    try {
      console.log('📊 [DashboardRouter] Récupération répartition par catégories...');
      const boutiqueId = req.query.boutiqueId ? parseInt(req.query.boutiqueId) : null;

      // Récupérer toutes les ventes non annulées avec leurs détails
      const ventes = await prisma.vente.findMany({
        where: {
          statut: { not: 'annulee' },
          ...(boutiqueId ? { boutiqueId } : {})
        },
        include: {
          details: {
            include: {
              produit: {
                include: {
                  categorie: true
                }
              }
            }
          }
        }
      });

      console.log(`📋 [DashboardRouter] ${ventes.length} ventes trouvées`);

      // Agréger les données par catégorie
      const categoryMap = new Map();

      for (const vente of ventes) {
        for (const detail of vente.details) {
          const produit = detail.produit;
          if (!produit) continue;

          const categorie = produit.categorie;
          const categoryId = categorie?.id || 0;
          const categoryName = categorie?.nom || 'Sans catégorie';

          if (!categoryMap.has(categoryId)) {
            categoryMap.set(categoryId, {
              categoryId,
              categoryName,
              revenue: 0.0,
              quantity: 0
            });
          }

          const entry = categoryMap.get(categoryId);
          entry.revenue += detail.prixUnitaire * detail.quantite;
          entry.quantity += detail.quantite;
        }
      }

      // Convertir en tableau et trier par chiffre d'affaires décroissant
      const categoryData = Array.from(categoryMap.values())
        .sort((a, b) => b.revenue - a.revenue);

      console.log(`✅ [DashboardRouter] ${categoryData.length} catégories trouvées`);
      res.json({ success: true, data: categoryData });
    } catch (error) {
      console.error('❌ [DashboardRouter] Erreur répartition catégories:', error);
      res.status(500).json({ 
        success: false, 
        error: { 
          message: 'Erreur lors de la récupération de la répartition par catégories', 
          code: 'CATEGORY_SALES_FETCH_ERROR' 
        } 
      });
    }
  });

  return router;
}

module.exports = { createDashboardRouter };