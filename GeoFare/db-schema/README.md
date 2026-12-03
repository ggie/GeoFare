# GeoFare Database Schema

This directory contains the initial Supabase PostgreSQL migration.

## Migration file
- `001_initial_schema.sql` — creates the GeoFare enums, tables, indexes, admin helper, and RLS policies.

## Apply
1. Back up the existing Supabase project.
2. Compare the migration with the live database first. This migration is designed for a fresh schema; it is not a complete upgrade/diff migration for an already populated database.
3. Open Supabase Dashboard → SQL Editor.
4. Paste and run `001_initial_schema.sql` in the intended project.
5. Verify tables, foreign keys, indexes, and RLS policies in the Table Editor.

## Important
- No table is truncated or dropped, and no existing rider records are deleted.
- `CREATE TABLE IF NOT EXISTS` does not reconcile columns or constraints on tables that already exist.
- Review the post-migration checklist at the bottom of the SQL file, especially public rider QR exposure, rider account linkage, and the rating edit window.
- The supplied schema inventory did not list every original default, foreign key, or delete action. Those inferred details are documented in SQL comments and should be checked against the live Supabase schema before production use.
