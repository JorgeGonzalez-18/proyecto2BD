/* =====================================================================
   Parte 5 - Prueba 1: carga inicial
   Vacia las tablas de la Parte 5 (silver.SaldoMovimiento,
   silver.SaldoCuentaMensual, gold.FactSaldosConsolidados), reinicia sus
   watermarks y ejecuta el orquestador con @TipoCarga = 'Inicial'.

   Para una carga inicial de TODO el pipeline (Partes 2 a 5) ejecutar antes
   pruebas/90_Reiniciar_Medallion.sql.
   @OmitirFaltantes = 1 permite correr la prueba aunque falten SPs de otras partes.
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
GO

DELETE FROM gold.FactSaldosConsolidados;
DELETE FROM silver.SaldoCuentaMensual;
DELETE FROM silver.SaldoMovimiento;
EXEC ctl.usp_Watermark_Reiniciar 'silver', 'SaldoMovimiento';
EXEC ctl.usp_Watermark_Reiniciar 'gold',   'FactSaldosConsolidados';
GO

PRINT '=== Carga inicial ===';
EXEC ctl.usp_Master_Medallion @TipoCarga = 'Inicial', @OmitirFaltantes = 1;
GO

PRINT '=== Resultado ===';
SELECT 'silver.SaldoMovimiento' AS Tabla, COUNT(*) AS Filas, NULL AS TotalCRC FROM silver.SaldoMovimiento
UNION ALL SELECT 'silver.SaldoCuentaMensual', COUNT(*), SUM(SaldoFinalCRC) FROM silver.SaldoCuentaMensual
UNION ALL SELECT 'gold.FactSaldosConsolidados', COUNT(*), SUM(SaldoFinalCRC) FROM gold.FactSaldosConsolidados;

SELECT CodigoRegla, COUNT(*) AS Rechazos
  FROM ctl.Errores
 WHERE Proceso IN ('silver.usp_Cargar_SaldoMovimiento', 'silver.usp_Cargar_SaldoCuentaMensual',
                   'gold.usp_Cargar_FactSaldosConsolidados')
 GROUP BY CodigoRegla;
GO
