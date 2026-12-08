const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const express = require('express');
const { DatabaseSync } = require('node:sqlite');
const { createBackupRouter } = require('../src/routes/backups');
const { BackupService } = require('../src/services/backup-service');

const silence = { log() {}, warn() {}, error() {} };

async function demarrer({ role, sqlite = true }) {
  const racine = fs.mkdtempSync(path.join(os.tmpdir(), 'logesco-routes-'));
  const cheminBase = path.join(racine, 'logesco.db');
  const db = new DatabaseSync(cheminBase);
  db.exec("CREATE TABLE t (id INTEGER); INSERT INTO t VALUES (1)");
  const prisma = {
    $executeRawUnsafe: async (sql) => db.exec(sql),
    utilisateur: { findUnique: async () => ({ id: 1, role }) },
  };
  const backupService = new BackupService({ prisma, dossier: path.join(racine, 'Sauvegardes'), cheminBase: sqlite ? cheminBase : null, journal: silence });
  const authService = { verifyAccessToken: () => ({ userId: 1, nomUtilisateur: 'u', email: 'u@x' }) };
  const app = express();
  app.use('/api/v1/backups', createBackupRouter({ authService, prisma, backupService }));
  const serveur = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  const base = `http://127.0.0.1:${serveur.address().port}/api/v1/backups`;
  const appel = (methode) => fetch(base, { method: methode, headers: { Authorization: 'Bearer jeton' } });
  const sansJeton = (methode) => fetch(base, { method: methode });
  return { appel, sansJeton, backupService, fermer: () => { serveur.close(); try { db.close(); } catch (_) {} fs.rmSync(racine, { recursive: true, force: true }); } };
}

test('un administrateur voit l\'état et crée une sauvegarde manuelle', async () => {
  const t = await demarrer({ role: { isAdmin: true, privileges: '{}' } });
  try {
    let r = await t.appel('GET');
    assert.strictEqual(r.status, 200);
    let corps = await r.json();
    assert.strictEqual(corps.data.disponible, true);
    assert.deepStrictEqual(corps.data.sauvegardes, []);
    assert.strictEqual(corps.data.sauvegardeDuJour, false);

    r = await t.appel('POST');
    assert.strictEqual(r.status, 201);
    corps = await r.json();
    assert.match(corps.data.sauvegarde.nom, /^logesco_manuelle_/);
    assert.strictEqual(corps.data.etat.sauvegardes.length, 1);
    assert.strictEqual(corps.data.etat.derniere.type, 'manuelle');
  } finally { t.fermer(); }
});

test('un utilisateur sans accès aux paramètres est refusé (lecture comme création)', async () => {
  const t = await demarrer({ role: { isAdmin: false, privileges: JSON.stringify({ sales: { view: true } }) } });
  try {
    assert.strictEqual((await t.appel('GET')).status, 403);
    assert.strictEqual((await t.appel('POST')).status, 403);
    assert.deepStrictEqual(t.backupService.lister(), [], 'rien n\'a été créé');
  } finally { t.fermer(); }
});

test('sans jeton : refus (401)', async () => {
  const t = await demarrer({ role: { isAdmin: true } });
  try {
    assert.strictEqual((await t.sansJeton('GET')).status, 401);
    assert.strictEqual((await t.sansJeton('POST')).status, 401);
    assert.deepStrictEqual(t.backupService.lister(), []);
  } finally { t.fermer(); }
});

test('base cloud : création refusée avec un 409 explicite, état « indisponible »', async () => {
  const t = await demarrer({ role: { isAdmin: true }, sqlite: false });
  try {
    const r = await t.appel('POST');
    assert.strictEqual(r.status, 409);
    assert.strictEqual((await r.json()).error.code, 'BACKUP_UNAVAILABLE');
    const etat = await (await t.appel('GET')).json();
    assert.strictEqual(etat.data.disponible, false);
  } finally { t.fermer(); }
});
