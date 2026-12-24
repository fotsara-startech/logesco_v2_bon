-- ============================================================
-- LOGESCO - Quantites decimales (ventes au poids / a la demi-unite : 0,5 ; 2,5)
-- Les quantites de stock, de vente, de commande, de transfert et de peremption
-- passent de INTEGER a DOUBLE PRECISION.
--
-- Idempotent : rejouer un ALTER ... TYPE vers le meme type est sans effet.
-- ============================================================

ALTER TABLE IF EXISTS "stock_boutiques" ALTER COLUMN "quantite_disponible" TYPE DOUBLE PRECISION, ALTER COLUMN "quantite_reservee" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "stock" ALTER COLUMN "quantite_disponible" TYPE DOUBLE PRECISION, ALTER COLUMN "quantite_reservee" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "transferts_stock" ALTER COLUMN "quantite" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "details_commandes_approvisionnement" ALTER COLUMN "quantite_commandee" TYPE DOUBLE PRECISION, ALTER COLUMN "quantite_recue" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "details_ventes" ALTER COLUMN "quantite" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "details_ventes_proforma" ALTER COLUMN "quantite" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "mouvements_stock" ALTER COLUMN "changement_quantite" TYPE DOUBLE PRECISION, ALTER COLUMN "stock_initial" TYPE DOUBLE PRECISION, ALTER COLUMN "stock_final" TYPE DOUBLE PRECISION;
ALTER TABLE IF EXISTS "dates_peremption" ALTER COLUMN "quantite" TYPE DOUBLE PRECISION;
