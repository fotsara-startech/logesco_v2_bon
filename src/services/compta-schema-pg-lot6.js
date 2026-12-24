/** Schéma Neon : règles modifiables et erreurs de génération (miroir de prisma/migrations/add_compta_lot6). Idempotent. */
module.exports = `
ALTER TABLE "compta_parametres" ADD COLUMN IF NOT EXISTS "regles_imputation" TEXT;

CREATE TABLE IF NOT EXISTS "compta_erreurs" (
    "id" SERIAL NOT NULL,
    "source_type" TEXT NOT NULL,
    "source_id" INTEGER NOT NULL,
    "message" TEXT NOT NULL,
    "code" TEXT,
    "occurrences" INTEGER NOT NULL DEFAULT 1,
    "statut" TEXT NOT NULL DEFAULT 'ouverte',
    "date_premiere" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "date_derniere" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "compta_erreurs_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "uq_compta_erreur_source" ON "compta_erreurs"("source_type", "source_id");
CREATE INDEX IF NOT EXISTS "idx_compta_erreurs_statut" ON "compta_erreurs"("statut");
`;
