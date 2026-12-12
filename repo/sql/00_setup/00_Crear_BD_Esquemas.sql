/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 1 - 00_Crear_BD_Esquemas.sql
   Crea la base BFN_Medallion y los esquemas de cada capa.

   bronze : copia cruda de las fuentes (append, sin reglas de negocio)
   silver : datos limpios, tipados, deduplicados y validados
   gold   : modelo dimensional (7 dimensiones + 2 hechos)
   ctl    : auditoria, watermarks (incremental) y errores

   Script idempotente: puede ejecutarse varias veces.
   ===================================================================== */
IF DB_ID('BFN_Medallion') IS NULL
    CREATE DATABASE BFN_Medallion;
GO
USE BFN_Medallion;
GO

IF SCHEMA_ID('bronze') IS NULL EXEC ('CREATE SCHEMA bronze AUTHORIZATION dbo;');
IF SCHEMA_ID('silver') IS NULL EXEC ('CREATE SCHEMA silver AUTHORIZATION dbo;');
IF SCHEMA_ID('gold')   IS NULL EXEC ('CREATE SCHEMA gold   AUTHORIZATION dbo;');
IF SCHEMA_ID('ctl')    IS NULL EXEC ('CREATE SCHEMA ctl    AUTHORIZATION dbo;');
GO
