-- LOGESCO - Image des produits (Neon) : colonne attendue par le schéma Prisma PostgreSQL. Idempotent.
ALTER TABLE "produits" ADD COLUMN IF NOT EXISTS "image_url" TEXT;
