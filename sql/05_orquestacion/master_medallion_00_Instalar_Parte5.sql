/* =====================================================================
   Parte 5 - Instalacion de los objetos de saldos y del orquestador.
   Requiere la Parte 1 instalada (sql/00_setup/99_Ejecutar_Todo.sql).
   Modo SQLCMD, desde la carpeta raiz del repositorio:

     sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -i sql\05_orquestacion\master_medallion_00_Instalar_Parte5.sql

   Idempotente: se puede volver a ejecutar.
   ===================================================================== */
:on error exit
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

:r sql/02_silver/silver_saldos_01_SaldoMovimiento.sql
:r sql/02_silver/silver_saldos_02_SaldoCuentaMensual.sql
:r sql/03_gold/gold_fact_saldos_01_FactSaldosConsolidados.sql
:r sql/05_orquestacion/master_medallion_01_Pasos.sql
:r sql/05_orquestacion/master_medallion_02_Orquestador.sql
