-- Rattrapage du schema initial PostgreSQL.
-- Une base creee de zero par `prisma migrate deploy` n'avait pas :
--   * clients.nui et clients.rccm  -> la liste des clients repondait en erreur 500
--   * les commerciaux terrain (villes, zones, commerciaux, ventes.commercial_id/zone_id/ville_id)
--   * parametres_entreprise.separer_commande_encaissement / vendeurs_voient_toutes_ventes
--   * financial_movements.statut
-- Les bases deja rattrapees a la main (rattrapage_commerciaux_separation_statut.sql) ne sont pas touchees :
-- tout est idempotent.

ALTER TABLE "clients" ADD COLUMN IF NOT EXISTS "nui" TEXT;
ALTER TABLE "clients" ADD COLUMN IF NOT EXISTS "rccm" TEXT;

-- 1) Commerciaux terrain -----------------------------------------------

CREATE TABLE IF NOT EXISTS "villes" (
    "id" SERIAL NOT NULL,
    "nom" TEXT NOT NULL,
    "date_creation" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "date_modification" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "villes_pkey" PRIMARY KEY ("id")
);

CREATE TABLE IF NOT EXISTS "zones" (
    "id" SERIAL NOT NULL,
    "nom" TEXT NOT NULL,
    "ville_id" INTEGER NOT NULL,
    "date_creation" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "date_modification" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "zones_pkey" PRIMARY KEY ("id")
);

CREATE TABLE IF NOT EXISTS "commerciaux" (
    "id" SERIAL NOT NULL,
    "nom" TEXT NOT NULL,
    "prenom" TEXT,
    "telephone" TEXT,
    "zone_id" INTEGER NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "date_creation" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "date_modification" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "commerciaux_pkey" PRIMARY KEY ("id")
);

ALTER TABLE "ventes" ADD COLUMN IF NOT EXISTS "commercial_id" INTEGER;
ALTER TABLE "ventes" ADD COLUMN IF NOT EXISTS "zone_id" INTEGER;
ALTER TABLE "ventes" ADD COLUMN IF NOT EXISTS "ville_id" INTEGER;

DO $$ BEGIN
    ALTER TABLE "villes" ADD CONSTRAINT "villes_nom_key" UNIQUE ("nom");
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "zones" ADD CONSTRAINT "zones_ville_id_fkey" FOREIGN KEY ("ville_id") REFERENCES "villes"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "zones" ADD CONSTRAINT "zones_ville_id_nom_key" UNIQUE ("ville_id", "nom");
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "commerciaux" ADD CONSTRAINT "commerciaux_zone_id_fkey" FOREIGN KEY ("zone_id") REFERENCES "zones"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "ventes" ADD CONSTRAINT "ventes_commercial_id_fkey" FOREIGN KEY ("commercial_id") REFERENCES "commerciaux"("id") ON DELETE SET NULL ON UPDATE CASCADE;
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "ventes" ADD CONSTRAINT "ventes_zone_id_fkey" FOREIGN KEY ("zone_id") REFERENCES "zones"("id") ON DELETE SET NULL ON UPDATE CASCADE;
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "ventes" ADD CONSTRAINT "ventes_ville_id_fkey" FOREIGN KEY ("ville_id") REFERENCES "villes"("id") ON DELETE SET NULL ON UPDATE CASCADE;
EXCEPTION WHEN duplicate_object OR duplicate_table THEN NULL; END $$;

CREATE INDEX IF NOT EXISTS "idx_villes_nom" ON "villes"("nom");
CREATE INDEX IF NOT EXISTS "idx_zones_ville" ON "zones"("ville_id");
CREATE INDEX IF NOT EXISTS "idx_commerciaux_zone" ON "commerciaux"("zone_id");
CREATE INDEX IF NOT EXISTS "idx_commerciaux_actif" ON "commerciaux"("is_active");
CREATE INDEX IF NOT EXISTS "idx_ventes_commercial" ON "ventes"("commercial_id");
CREATE INDEX IF NOT EXISTS "idx_ventes_zone" ON "ventes"("zone_id");
CREATE INDEX IF NOT EXISTS "idx_ventes_ville" ON "ventes"("ville_id");

-- 2) Séparation commande / encaissement ---------------------------------

ALTER TABLE "parametres_entreprise" ADD COLUMN IF NOT EXISTS "separer_commande_encaissement" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "parametres_entreprise" ADD COLUMN IF NOT EXISTS "vendeurs_voient_toutes_ventes" BOOLEAN NOT NULL DEFAULT false;

-- 3) financial_movements.statut ------------------------------------------

ALTER TABLE "financial_movements" ADD COLUMN IF NOT EXISTS "statut" TEXT NOT NULL DEFAULT 'actif';
