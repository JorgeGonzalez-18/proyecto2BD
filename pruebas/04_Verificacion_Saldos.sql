/* =====================================================================
   Parte 5 - Prueba 4: verificacion de saldos
   Todas las filas de la seccion 2 deben dar Errores = 0.
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
GO

PRINT '1. Conteos';
SELECT 'silver.Transaccion (aprobadas)' AS Objeto, COUNT(*) AS Filas FROM silver.Transaccion WHERE Estado = 'A'
UNION ALL SELECT 'silver.SaldoMovimiento', COUNT(*) FROM silver.SaldoMovimiento
UNION ALL SELECT 'silver.SaldoCuentaMensual', COUNT(*) FROM silver.SaldoCuentaMensual
UNION ALL SELECT 'gold.FactSaldosConsolidados', COUNT(*) FROM gold.FactSaldosConsolidados
UNION ALL SELECT 'Cuentas en el hecho', COUNT(DISTINCT CuentaKey) FROM gold.FactSaldosConsolidados;

PRINT '2. Reglas';
WITH f AS (
    SELECT f.*, dc.IdCuenta,
           LAG(f.SaldoFinal) OVER (PARTITION BY f.CuentaKey ORDER BY f.Periodo) AS FinalAnterior,
           LAG(f.Periodo)    OVER (PARTITION BY f.CuentaKey ORDER BY f.Periodo) AS PeriodoAnterior,
           ROW_NUMBER()      OVER (PARTITION BY f.CuentaKey ORDER BY f.Periodo) AS Orden
      FROM gold.FactSaldosConsolidados f
      JOIN gold.DimCuenta dc ON dc.CuentaKey = f.CuentaKey
),
SaldoIni AS (
    SELECT x.IdCuenta, x.SaldoInicial, x.FechaSaldoInicial
      FROM (SELECT s.*, ROW_NUMBER() OVER (PARTITION BY s.IdCuenta ORDER BY s.FechaSaldoInicial, s.IdSaldoInicial) AS o
              FROM silver.SaldoInicialCuenta s) x
     WHERE x.o = 1
),
Recalculo AS (
    /* Recalculo independiente desde silver.Transaccion: solo aprobadas y no rechazadas por la Parte 5 */
    SELECT m.IdCuenta, YEAR(t.FechaTransaccion) * 100 + MONTH(t.FechaTransaccion) AS Periodo,
           SUM(CASE WHEN m.Naturaleza = 'C' THEN t.Monto ELSE 0 END) AS C,
           SUM(CASE WHEN m.Naturaleza = 'D' THEN t.Monto ELSE 0 END) AS D
      FROM silver.Transaccion t
      JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = t.IdTipoTransaccion
     CROSS APPLY (SELECT t.IdCuentaOrigen, tt.NaturalezaOrigen
                  UNION ALL
                  SELECT t.IdCuentaDestino, tt.NaturalezaDestino WHERE tt.RequiereDestino = 1) m (IdCuenta, Naturaleza)
     WHERE t.Estado = 'A'
       AND NOT EXISTS (SELECT 1 FROM ctl.Errores e
                        WHERE e.Proceso = 'silver.usp_Cargar_SaldoMovimiento'
                          AND e.LlaveRegistro = CAST(t.IdTransaccion AS varchar(100)))
     GROUP BY m.IdCuenta, YEAR(t.FechaTransaccion) * 100 + MONTH(t.FechaTransaccion)
)
SELECT 'Primer periodo = saldo inicial de la cuenta' AS Regla, COUNT(*) AS Errores
  FROM f JOIN SaldoIni s ON s.IdCuenta = f.IdCuenta
 WHERE f.Orden = 1 AND (f.SaldoInicial <> s.SaldoInicial
                        OR f.Periodo <> YEAR(s.FechaSaldoInicial) * 100 + MONTH(s.FechaSaldoInicial))
UNION ALL
SELECT 'Primer periodo enlazado a DimSaldoCuenta', COUNT(*)
  FROM f JOIN gold.DimSaldoCuenta d ON d.SaldoCuentaKey = f.SaldoCuentaKey
 WHERE f.Orden = 1 AND d.SaldoInicial <> f.SaldoInicial
UNION ALL
SELECT 'Saldo inicial = saldo final del mes anterior', COUNT(*)
  FROM f WHERE f.Orden > 1 AND f.SaldoInicial <> f.FinalAnterior
UNION ALL
SELECT 'Meses consecutivos sin huecos', COUNT(*)
  FROM f WHERE f.Orden > 1
           AND DATEDIFF(MONTH, DATEFROMPARTS(f.PeriodoAnterior / 100, f.PeriodoAnterior % 100, 1),
                               DATEFROMPARTS(f.Periodo / 100, f.Periodo % 100, 1)) <> 1
UNION ALL
SELECT 'Final = inicial + creditos - debitos', COUNT(*)
  FROM f WHERE f.SaldoFinal <> f.SaldoInicial + f.TotalCreditos - f.TotalDebitos
UNION ALL
SELECT 'SaldoFinalCRC = ROUND(SaldoFinal x TC cierre, 2)', COUNT(*)
  FROM f WHERE f.SaldoFinalCRC <> ROUND(f.SaldoFinal * f.TipoCambioCierre, 2)
UNION ALL
SELECT 'Cuentas en CRC con TC de cierre 1', COUNT(*)
  FROM f JOIN gold.DimMoneda m ON m.MonedaKey = f.MonedaKey
 WHERE m.CodigoISO = 'CRC' AND f.TipoCambioCierre <> 1
UNION ALL
SELECT 'TC de cierre = ultimo TC del mes', COUNT(*)
  FROM f JOIN gold.DimMoneda m ON m.MonedaKey = f.MonedaKey AND m.CodigoISO <> 'CRC'
 OUTER APPLY (SELECT TOP (1) t.TipoCambioCRC AS Tasa
                FROM silver.TipoCambio t
               WHERE t.CodigoMoneda = m.CodigoISO AND YEAR(t.Fecha) = f.Anio AND MONTH(t.Fecha) = f.Mes
               ORDER BY t.Fecha DESC) tc
 WHERE tc.Tasa IS NULL OR tc.Tasa <> f.TipoCambioCierre
UNION ALL
SELECT 'FechaKey = ultimo dia del periodo', COUNT(*)
  FROM f JOIN gold.DimFecha d ON d.FechaKey = f.FechaKey
 WHERE d.Fecha <> EOMONTH(DATEFROMPARTS(f.Anio, f.Mes, 1)) OR d.Periodo <> f.Periodo
UNION ALL
SELECT 'Duplicados cuenta-periodo', COUNT(*)
  FROM (SELECT CuentaKey, Periodo FROM gold.FactSaldosConsolidados GROUP BY CuentaKey, Periodo HAVING COUNT(*) > 1) x
UNION ALL
SELECT 'Movimientos de transacciones no aprobadas', COUNT(*)
  FROM silver.SaldoMovimiento sm JOIN silver.Transaccion t ON t.IdTransaccion = sm.IdTransaccion
 WHERE t.Estado <> 'A'
UNION ALL
SELECT 'Transferencias aprobadas sin sus 2 movimientos', COUNT(*)
  FROM (SELECT sm.IdTransaccion FROM silver.SaldoMovimiento sm
         WHERE sm.TipoMovimiento IN ('E', 'R') GROUP BY sm.IdTransaccion HAVING COUNT(*) <> 2) x
UNION ALL
SELECT 'Totales distintos al recalculo desde silver.Transaccion', COUNT(*)
  FROM f
  FULL JOIN Recalculo r ON r.IdCuenta = f.IdCuenta AND r.Periodo = f.Periodo
 WHERE (f.CuentaKey IS NULL AND EXISTS (SELECT 1 FROM SaldoIni s WHERE s.IdCuenta = r.IdCuenta))
    OR (f.CuentaKey IS NOT NULL AND (f.TotalCreditos <> ISNULL(r.C, 0) OR f.TotalDebitos <> ISNULL(r.D, 0)))
UNION ALL
SELECT 'Silver y gold distintos', COUNT(*)
  FROM silver.SaldoCuentaMensual s
  JOIN gold.DimCuenta dc ON dc.IdCuenta = s.IdCuenta
  LEFT JOIN gold.FactSaldosConsolidados g ON g.CuentaKey = dc.CuentaKey AND g.Periodo = s.Periodo
 WHERE s.TipoCambioCierre IS NOT NULL
   AND (g.CuentaKey IS NULL OR g.SaldoInicial <> s.SaldoInicial OR g.SaldoFinal <> s.SaldoFinal
        OR g.SaldoFinalCRC <> s.SaldoFinalCRC OR g.TipoCambioCierre <> s.TipoCambioCierre);

PRINT '3. Auditoria de los procesos de saldos (ultima corrida maestra)';
SELECT IdEjecucionMaestra, TipoCarga, IdEjecucion, Proceso, RegistrosExtraidos AS Extraidos,
       RegistrosInsertados AS Insertados, RegistrosActualizados AS Actualizados,
       RegistrosRechazados AS Rechazados, Estado, Mensaje
  FROM ctl.vw_ResumenEjecuciones
 WHERE IdEjecucionMaestra = (SELECT MAX(IdEjecucionMaestra) FROM ctl.EjecucionMaestra)
 ORDER BY IdEjecucion;

PRINT '4. Rechazos de la Parte 5';
SELECT e.Capa, e.Proceso, e.LlaveRegistro, e.CodigoRegla, e.Motivo
  FROM ctl.Errores e
 WHERE e.Proceso IN ('silver.usp_Cargar_SaldoMovimiento', 'silver.usp_Cargar_SaldoCuentaMensual',
                     'gold.usp_Cargar_FactSaldosConsolidados')
 ORDER BY e.IdError;

PRINT '5. Corridas maestras';
SELECT IdEjecucionMaestra, TipoCarga, FechaInicio, FechaFin, Estado, Mensaje
  FROM ctl.EjecucionMaestra ORDER BY IdEjecucionMaestra;
GO
