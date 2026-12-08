const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { DatabaseSync } = require('node:sqlite');
const { BackupService, cheminBaseSqlite, CONSERVER_AUTO, CONSERVER_MANUELLES } = require('../src/services/backup-service');

const silence = { log() {}, warn() {}, error() {} };

/** Base SQLite réelle dans un dossier temporaire + faux Prisma qui exécute le SQL dessus */
function environnement({ sousDossier = 'Sauvegardes' } = {}) {
  const racine = fs.mkdtempSync(path.join(os.tmpdir(), 'logesco-backup-'));
  const cheminBase = path.join(racine, 'logesco.db');
  const db = new DatabaseSync(cheminBase);
  db.exec("CREATE TABLE produits (id INTEGER PRIMARY KEY, nom TEXT); INSERT INTO produits (nom) VALUES ('Riz'), ('Sucre')");
  const prisma = { $executeRawUnsafe: async (sql) => db.exec(sql) };
  const dossier = path.join(racine, sousDossier);
  return { racine, cheminBase, db, prisma, dossier, nettoyer: () => { try { db.close(); } catch (_) {} fs.rmSync(racine, { recursive: true, force: true }); } };
}

const contenu = (fichier) => {
  const d = new DatabaseSync(fichier);
  try { return d.prepare('SELECT nom FROM produits ORDER BY id').all().map((r) => r.nom); } finally { d.close(); }
};

test('une sauvegarde manuelle est une copie complète et lisible de la base', async () => {
  const e = environnement();
  try {
    const svc = new BackupService({ prisma: e.prisma, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence, maintenant: () => new Date(2026, 11, 7, 14, 30, 15) });
    const r = await svc.sauvegarder('manuelle');
    assert.strictEqual(r.nom, 'logesco_manuelle_2026-12-07_14-30-15.db');
    assert.ok(r.taille > 0);
    assert.deepStrictEqual(contenu(r.chemin), ['Riz', 'Sucre']);
    assert.ok(!fs.readdirSync(e.dossier).some((f) => f.endsWith('.tmp')), 'aucun fichier temporaire ne reste');
  } finally { e.nettoyer(); }
});

test('la sauvegarde automatique : une seule par jour, une nouvelle le lendemain', async () => {
  const e = environnement();
  try {
    let maintenant = new Date(2026, 11, 7, 8, 0, 0);
    const svc = new BackupService({ prisma: e.prisma, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence, maintenant: () => maintenant });
    assert.strictEqual(svc.sauvegardeDuJourExiste(), false);
    const premiere = await svc.controlerSauvegardeAuto();
    assert.strictEqual(premiere.nom, 'logesco_auto_2026-12-07.db');
    assert.strictEqual(await svc.controlerSauvegardeAuto(), null, 'déjà faite aujourd\'hui');
    maintenant = new Date(2026, 11, 8, 0, 5, 0);
    assert.strictEqual((await svc.controlerSauvegardeAuto()).nom, 'logesco_auto_2026-12-08.db');
    assert.strictEqual(svc.lister().filter((s) => s.type === 'auto').length, 2);
  } finally { e.nettoyer(); }
});

test('lister ignore les autres fichiers et classe du plus récent au plus ancien', async () => {
  const e = environnement();
  try {
    fs.mkdirSync(e.dossier, { recursive: true });
    const poser = (nom, ms) => { const f = path.join(e.dossier, nom); fs.writeFileSync(f, 'x'); fs.utimesSync(f, new Date(ms), new Date(ms)); };
    poser('logesco_auto_2026-12-01.db', Date.UTC(2026, 11, 1));
    poser('logesco_manuelle_2026-12-03_10-00-00.db', Date.UTC(2026, 11, 3));
    poser('logesco_auto_2026-12-02.db.tmp', Date.UTC(2026, 11, 4));
    poser('notes.txt', Date.UTC(2026, 11, 5));
    const svc = new BackupService({ prisma: e.prisma, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence });
    assert.deepStrictEqual(svc.lister().map((s) => [s.nom, s.type]), [
      ['logesco_manuelle_2026-12-03_10-00-00.db', 'manuelle'],
      ['logesco_auto_2026-12-01.db', 'auto'],
    ]);
  } finally { e.nettoyer(); }
});

test('la purge garde les plus récentes de chaque type et ne touche pas aux autres fichiers', async () => {
  const e = environnement();
  try {
    fs.mkdirSync(e.dossier, { recursive: true });
    const poser = (nom, jours) => { const f = path.join(e.dossier, nom); fs.writeFileSync(f, 'x'); const t = new Date(Date.UTC(2026, 0, 1) + jours * 86400000); fs.utimesSync(f, t, t); };
    for (let i = 0; i < CONSERVER_AUTO + 5; i++) poser(`logesco_auto_2026-${String(1 + Math.floor(i / 28)).padStart(2, '0')}-${String(1 + (i % 28)).padStart(2, '0')}.db`, i);
    for (let i = 0; i < CONSERVER_MANUELLES + 3; i++) poser(`logesco_manuelle_2026-06-01_00-00-${String(i).padStart(2, '0')}.db`, i);
    fs.writeFileSync(path.join(e.dossier, 'a-garder.txt'), 'x');
    const svc = new BackupService({ prisma: e.prisma, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence });
    const supprimees = svc.purger();
    assert.strictEqual(supprimees.length, 8);
    const restantes = svc.lister();
    assert.strictEqual(restantes.filter((s) => s.type === 'auto').length, CONSERVER_AUTO);
    assert.strictEqual(restantes.filter((s) => s.type === 'manuelle').length, CONSERVER_MANUELLES);
    assert.ok(fs.existsSync(path.join(e.dossier, 'a-garder.txt')));
  } finally { e.nettoyer(); }
});

test('un chemin avec apostrophe et accents fonctionne', async () => {
  const e = environnement({ sousDossier: "Mes sauvegardes d'été" });
  try {
    const svc = new BackupService({ prisma: e.prisma, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence });
    const r = await svc.sauvegarder('manuelle');
    assert.deepStrictEqual(contenu(r.chemin), ['Riz', 'Sucre']);
  } finally { e.nettoyer(); }
});

test('si VACUUM INTO échoue, le fichier est copié à la place', async () => {
  const e = environnement();
  try {
    e.db.close();
    const prismaEnPanne = { $executeRawUnsafe: async () => { throw new Error('VACUUM impossible'); } };
    const svc = new BackupService({ prisma: prismaEnPanne, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence });
    const r = await svc.sauvegarder('manuelle');
    assert.deepStrictEqual(contenu(r.chemin), ['Riz', 'Sucre']);
  } finally { e.nettoyer(); }
});

test('échec complet : erreur claire, aucun fichier laissé, état conservé', async () => {
  const e = environnement();
  try {
    const prismaEnPanne = { $executeRawUnsafe: async () => { throw new Error('boom'); } };
    const svc = new BackupService({ prisma: prismaEnPanne, dossier: e.dossier, cheminBase: path.join(e.racine, 'absente.db'), journal: silence });
    await assert.rejects(() => svc.sauvegarder('manuelle'), /introuvable/);
    assert.deepStrictEqual(svc.lister(), []);
    assert.match(svc.etat().derniereErreur, /introuvable/);
    assert.strictEqual(await svc.controlerSauvegardeAuto(), null, 'le contrôle automatique ne lève jamais d\'erreur');
  } finally { e.nettoyer(); }
});

test('base cloud : sauvegardes indisponibles', async () => {
  const svc = new BackupService({ prisma: {}, dossier: path.join(os.tmpdir(), 'inutile'), cheminBase: null, journal: silence });
  assert.strictEqual(svc.disponible, false);
  await assert.rejects(() => svc.sauvegarder('manuelle'), /indisponible/);
  assert.strictEqual(await svc.controlerSauvegardeAuto(), null);
  assert.strictEqual(svc.etat().disponible, false);
});

test('deux sauvegardes simultanées : la seconde est refusée', async () => {
  const e = environnement();
  try {
    const lent = { $executeRawUnsafe: async (sql) => { await new Promise((r) => setTimeout(r, 50)); e.db.exec(sql); } };
    const svc = new BackupService({ prisma: lent, dossier: e.dossier, cheminBase: e.cheminBase, journal: silence });
    const [a, b] = await Promise.allSettled([svc.sauvegarder('manuelle'), svc.sauvegarder('manuelle')]);
    assert.strictEqual(a.status, 'fulfilled');
    assert.strictEqual(b.status, 'rejected');
    assert.match(b.reason.message, /déjà en cours/);
  } finally { e.nettoyer(); }
});

test('cheminBaseSqlite : absolu Windows, file:/C:/, relatif, et URL non SQLite', () => {
  assert.strictEqual(cheminBaseSqlite('file:C:\\Users\\Jean\\AppData\\Local\\LOGESCO\\backend\\database\\logesco.db'), 'C:\\Users\\Jean\\AppData\\Local\\LOGESCO\\backend\\database\\logesco.db');
  assert.strictEqual(cheminBaseSqlite('file:/C:/data/logesco.db'), 'C:/data/logesco.db');
  assert.ok(path.isAbsolute(cheminBaseSqlite('file:../database/logesco.db')));
  assert.strictEqual(cheminBaseSqlite('postgresql://u:p@h/db'), null);
  assert.strictEqual(cheminBaseSqlite(undefined), null);
});
