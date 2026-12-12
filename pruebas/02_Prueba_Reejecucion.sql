/* =====================================================================
   Parte 5 - Prueba 2: reejecucion sin cambios (idempotencia)
   Ejecuta el orquestador en modo incremental sin datos nuevos.
   Esperado: 0 insertados y 0 actualizados en los SPs de saldos, mismas
   filas y mismo total en CRC que despues de la carga inicial.
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
GO

SELECT 'Antes' AS Momento, COUNT(*) AS Filas, SUM(SaldoFinalCRC) AS TotalCRC
  FROM gold.FactSaldosConsolidados;

EXEC ctl.usp_Master_Medallion @TipoCarga = 'Incremental', @OmitirFaltantes = 1;

SELECT 'Despues' AS Momento, COUNT(*) AS Filas, SUM(SaldoFinalCRC) AS TotalCRC
  FROM gold.FactSaldosConsolidados;
GO
