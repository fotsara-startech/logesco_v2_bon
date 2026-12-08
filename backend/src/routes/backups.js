/**
 * Sauvegardes de la base de données locale.
 *
 *   GET  /backups   état : dossier, dernière sauvegarde, liste des copies présentes
 *   POST /backups   sauvegarde manuelle immédiate
 *
 * Une sauvegarde contient TOUTES les données de l'entreprise : réservé aux administrateurs et aux rôles qui ont accès
 * aux paramètres.
 */
const express = require('express');
const { authenticateToken } = require('../middleware/auth');
const { peutVoir } = require('../services/recent-activities');

function createBackupRouter({ authService, prisma, backupService }) {
  const router = express.Router();

  async function autorise(userId) {
    const user = await prisma.utilisateur.findUnique({ where: { id: Number(userId) }, include: { role: true } });
    return !!user && peutVoir(user.role, ['settings', 'company_settings', 'companySettings']);
  }

  const refuser = (res) => res.status(403).json({
    success: false,
    error: { message: 'Accès réservé aux administrateurs', code: 'FORBIDDEN' },
  });

  router.get('/', authenticateToken(authService), async (req, res) => {
    try {
      if (!(await autorise(req.user?.id))) return refuser(res);
      res.json({ success: true, data: backupService.etat() });
    } catch (error) {
      console.error('❌ [Backups] Erreur lecture:', error.message);
      res.status(500).json({ success: false, error: { message: 'Erreur lors de la lecture des sauvegardes', code: 'BACKUP_LIST_ERROR' } });
    }
  });

  router.post('/', authenticateToken(authService), async (req, res) => {
    try {
      if (!(await autorise(req.user?.id))) return refuser(res);
      if (!backupService.disponible) {
        return res.status(409).json({
          success: false,
          error: { message: 'Sauvegarde indisponible : la base de données n\'est pas locale', code: 'BACKUP_UNAVAILABLE' },
        });
      }
      const sauvegarde = await backupService.sauvegarder('manuelle');
      res.status(201).json({ success: true, message: 'Sauvegarde créée', data: { sauvegarde, etat: backupService.etat() } });
    } catch (error) {
      console.error('❌ [Backups] Erreur sauvegarde manuelle:', error.message);
      const occupe = /déjà en cours/.test(error.message);
      res.status(occupe ? 409 : 500).json({
        success: false,
        error: { message: error.message || 'Erreur lors de la sauvegarde', code: occupe ? 'BACKUP_IN_PROGRESS' : 'BACKUP_ERROR' },
      });
    }
  });

  return router;
}

module.exports = { createBackupRouter };
