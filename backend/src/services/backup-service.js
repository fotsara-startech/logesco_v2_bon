/**
 * Sauvegardes de la base de données locale (SQLite).
 *
 *  - AUTOMATIQUE : une copie par jour (`logesco_auto_AAAA-MM-JJ.db`), faite au démarrage du serveur si la copie du
 *    jour manque, puis contrôlée chaque heure (une application laissée ouverte à cheval sur minuit sauvegarde aussi).
 *  - MANUELLE : à la demande de l'utilisateur (`logesco_manuelle_AAAA-MM-JJ_HH-MM-SS.db`).
 *
 * Destination : le dossier Documents de l'utilisateur, `LOGESCO\Sauvegardes` (fourni par l'application via
 * LOGESCO_BACKUP_DIR) : hors du dossier d'installation, donc épargné par une mise à jour ou une réinstallation, et
 * facile à retrouver et à copier sur une clé USB.
 *
 * La copie est faite par SQLite lui-même (`VACUUM INTO`) : cohérente même pendant que l'application écrit, sans copier un
 * fichier à moitié écrit ; à défaut, copie du fichier. Le fichier est d'abord écrit sous un nom temporaire puis renommé :
 * une sauvegarde interrompue n'apparaît jamais dans la liste. Les plus anciennes sont supprimées (30 automatiques et
 * 30 manuelles conservées).
 *
 * Uniquement pour une base SQLite locale : une base cloud (Postgres/Neon) est sauvegardée par son hébergeur.
 */
const fs = require('fs');
const path = require('path');
const os = require('os');

const CONSERVER_AUTO = 30;
const CONSERVER_MANUELLES = 30;
const CONTROLE_TOUTES_LES_MS = 60 * 60 * 1000; // une fois par heure
const DELAI_AU_DEMARRAGE_MS = 45 * 1000; // laisse le démarrage se terminer avant la première copie

const NOM_AUTO = /^logesco_auto_(\d{4})-(\d{2})-(\d{2})\.db$/;
const NOM_MANUELLE = /^logesco_manuelle_(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})\.db$/;

const deux = (n) => String(n).padStart(2, '0');
const jour = (d) => `${d.getFullYear()}-${deux(d.getMonth() + 1)}-${deux(d.getDate())}`;
const heure = (d) => `${deux(d.getHours())}-${deux(d.getMinutes())}-${deux(d.getSeconds())}`;

/** Dossier de sauvegarde par défaut : Documents\LOGESCO\Sauvegardes */
function dossierParDefaut() {
  return path.join(os.homedir(), 'Documents', 'LOGESCO', 'Sauvegardes');
}

/** Chemin du fichier SQLite d'après DATABASE_URL (file:...) ; un chemin relatif se lit depuis le dossier prisma/ */
function cheminBaseSqlite(databaseUrl = process.env.DATABASE_URL) {
  if (!databaseUrl || !/^file:/i.test(databaseUrl)) return null;
  let p = databaseUrl.replace(/^file:/i, '').split('?')[0];
  try { p = decodeURIComponent(p); } catch (_) { /* tel quel */ }
  if (/^\/[A-Za-z]:/.test(p)) p = p.slice(1); // file:/C:/...
  return path.isAbsolute(p) ? p : path.resolve(__dirname, '../../prisma', p);
}

class BackupService {
  /**
   * @param {object} options
   * @param {object} options.prisma client Prisma (sert à `VACUUM INTO`)
   * @param {string} [options.dossier] dossier des sauvegardes (défaut : LOGESCO_BACKUP_DIR puis Documents\LOGESCO\Sauvegardes)
   * @param {string|null} [options.cheminBase] fichier SQLite (défaut : lu dans DATABASE_URL)
   * @param {boolean} [options.sqliteLocal] false : base cloud, aucune sauvegarde locale
   * @param {Function} [options.maintenant] horloge (tests)
   * @param {object} [options.journal] console
   */
  constructor({ prisma, dossier, cheminBase, sqliteLocal, maintenant, journal } = {}) {
    this.prisma = prisma;
    this.dossier = dossier || process.env.LOGESCO_BACKUP_DIR || dossierParDefaut();
    this.cheminBase = cheminBase === undefined ? cheminBaseSqlite() : cheminBase;
    this.sqliteLocal = sqliteLocal === undefined ? !!this.cheminBase : sqliteLocal;
    this.maintenant = maintenant || (() => new Date());
    this.journal = journal || console;
    this.enCours = false;
    this.minuteur = null;
    this.premierControle = null;
    this.derniereErreur = null;
  }

  /** Les sauvegardes sont possibles (base SQLite locale) */
  get disponible() {
    return this.sqliteLocal;
  }

  _assurerDossier() {
    fs.mkdirSync(this.dossier, { recursive: true });
  }

  _cible(type) {
    const d = this.maintenant();
    return type === 'auto' ? `logesco_auto_${jour(d)}.db` : `logesco_manuelle_${jour(d)}_${heure(d)}.db`;
  }

  /** Une sauvegarde automatique existe déjà pour aujourd'hui */
  sauvegardeDuJourExiste() {
    return fs.existsSync(path.join(this.dossier, this._cible('auto')));
  }

  /**
   * Crée une sauvegarde.
   * @param {'auto'|'manuelle'} type
   * @returns {Promise<{nom:string, chemin:string, taille:number, type:string, date:string}>}
   */
  async sauvegarder(type = 'manuelle') {
    if (!this.disponible) throw new Error('Sauvegarde indisponible : la base de données n\'est pas locale (SQLite)');
    if (this.enCours) throw new Error('Une sauvegarde est déjà en cours');
    this.enCours = true;
    const nom = this._cible(type);
    const destination = path.join(this.dossier, nom);
    const temporaire = `${destination}.tmp`;
    try {
      this._assurerDossier();
      for (const f of [temporaire]) { try { fs.unlinkSync(f); } catch (_) { /* absent */ } }

      let copiee = false;
      if (this.prisma && typeof this.prisma.$executeRawUnsafe === 'function') {
        try {
          // VACUUM INTO : copie cohérente faite par SQLite (le chemin est un littéral SQL : apostrophes doublées)
          await this.prisma.$executeRawUnsafe(`VACUUM INTO '${temporaire.replace(/'/g, "''")}'`);
          copiee = fs.existsSync(temporaire);
        } catch (e) {
          this.journal.warn?.(`⚠️  [Sauvegarde] VACUUM INTO impossible (${e.message}) : copie du fichier à la place`);
        }
      }
      if (!copiee) {
        if (!this.cheminBase || !fs.existsSync(this.cheminBase)) throw new Error('Fichier de base de données introuvable');
        fs.copyFileSync(this.cheminBase, temporaire);
      }

      const taille = fs.statSync(temporaire).size;
      if (taille <= 0) throw new Error('La sauvegarde créée est vide');
      fs.renameSync(temporaire, destination);

      this.derniereErreur = null;
      this.journal.log?.(`💾 [Sauvegarde ${type}] ${destination} (${Math.round(taille / 1024)} Ko)`);
      this.purger();
      return { nom, chemin: destination, taille, type, date: this.maintenant().toISOString() };
    } catch (e) {
      try { fs.unlinkSync(temporaire); } catch (_) { /* rien à nettoyer */ }
      this.derniereErreur = e.message;
      this.journal.error?.(`❌ [Sauvegarde ${type}] ${e.message}`);
      throw e;
    } finally {
      this.enCours = false;
    }
  }

  /** Sauvegardes présentes, de la plus récente à la plus ancienne */
  lister() {
    let noms = [];
    try { noms = fs.readdirSync(this.dossier); } catch (_) { return []; }
    const liste = [];
    for (const nom of noms) {
      const auto = NOM_AUTO.exec(nom);
      const manuelle = NOM_MANUELLE.exec(nom);
      if (!auto && !manuelle) continue;
      let stat;
      try { stat = fs.statSync(path.join(this.dossier, nom)); } catch (_) { continue; }
      liste.push({ nom, type: auto ? 'auto' : 'manuelle', taille: stat.size, date: stat.mtime.toISOString() });
    }
    return liste.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : b.nom.localeCompare(a.nom)));
  }

  /** Supprime les plus anciennes au-delà de la limite de chaque type */
  purger() {
    const liste = this.lister();
    const supprimees = [];
    for (const [type, garder] of [['auto', CONSERVER_AUTO], ['manuelle', CONSERVER_MANUELLES]]) {
      for (const s of liste.filter((x) => x.type === type).slice(garder)) {
        try { fs.unlinkSync(path.join(this.dossier, s.nom)); supprimees.push(s.nom); } catch (_) { /* en cours d'utilisation : sera purgée plus tard */ }
      }
    }
    return supprimees;
  }

  /** État résumé, pour l'écran Sauvegardes */
  etat() {
    const sauvegardes = this.lister();
    return {
      disponible: this.disponible,
      dossier: this.dossier,
      derniere: sauvegardes[0] || null,
      derniereAuto: sauvegardes.find((s) => s.type === 'auto') || null,
      sauvegardeDuJour: this.disponible ? this.sauvegardeDuJourExiste() : false,
      enCours: this.enCours,
      derniereErreur: this.derniereErreur,
      conservation: { auto: CONSERVER_AUTO, manuelles: CONSERVER_MANUELLES },
      sauvegardes,
    };
  }

  /** Fait la sauvegarde automatique du jour si elle manque ; ne lève jamais d'erreur (le contrôle suivant réessaie) */
  async controlerSauvegardeAuto() {
    if (!this.disponible || this.enCours) return null;
    try {
      if (this.sauvegardeDuJourExiste()) return null;
      return await this.sauvegarder('auto');
    } catch (_) {
      return null; // déjà journalisé ; nouvel essai au prochain contrôle
    }
  }

  /** Lance la planification : un contrôle peu après le démarrage, puis toutes les heures */
  demarrerPlanification() {
    if (!this.disponible || this.minuteur) return;
    this.premierControle = setTimeout(() => this.controlerSauvegardeAuto(), DELAI_AU_DEMARRAGE_MS);
    this.minuteur = setInterval(() => this.controlerSauvegardeAuto(), CONTROLE_TOUTES_LES_MS);
    // Ne retient pas l'arrêt du processus
    this.premierControle.unref?.();
    this.minuteur.unref?.();
    this.journal.log?.(`🗓️  [Sauvegarde] planification quotidienne active → ${this.dossier}`);
  }

  arreter() {
    if (this.premierControle) clearTimeout(this.premierControle);
    if (this.minuteur) clearInterval(this.minuteur);
    this.premierControle = null;
    this.minuteur = null;
  }
}

module.exports = { BackupService, cheminBaseSqlite, dossierParDefaut, CONSERVER_AUTO, CONSERVER_MANUELLES, NOM_AUTO, NOM_MANUELLE };
