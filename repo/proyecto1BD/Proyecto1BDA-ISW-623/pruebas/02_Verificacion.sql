/* Verificaciones de la carga. Todas las columnas "Errores" deben ser 0. */
SET NOCOUNT ON;
USE BFN_DW;

PRINT '1. Conteo de tablas';
SELECT 'DimFecha' AS Tabla, COUNT(*) AS Filas FROM dbo.DimFecha
UNION ALL SELECT 'DimMoneda', COUNT(*) FROM dbo.DimMoneda
UNION ALL SELECT 'DimSucursal', COUNT(*) FROM dbo.DimSucursal
UNION ALL SELECT 'DimTipoTransaccion', COUNT(*) FROM dbo.DimTipoTransaccion
UNION ALL SELECT 'DimCliente', COUNT(*) FROM dbo.DimCliente
UNION ALL SELECT 'DimCuenta', COUNT(*) FROM dbo.DimCuenta
UNION ALL SELECT 'DimSaldoCuenta', COUNT(*) FROM dbo.DimSaldoCuenta
UNION ALL SELECT 'FactTransacciones', COUNT(*) FROM dbo.FactTransacciones
UNION ALL SELECT 'FactSaldosConsolidados', COUNT(*) FROM dbo.FactSaldosConsolidados;

PRINT '2. Reglas de saldos';
WITH s AS (
    SELECT *, LAG(SaldoFinal) OVER (PARTITION BY CuentaKey ORDER BY FechaKey) AS FinalAnterior,
           ROW_NUMBER() OVER (PARTITION BY CuentaKey ORDER BY FechaKey) AS Orden
      FROM dbo.FactSaldosConsolidados
)
SELECT 'Primer periodo = saldo inicial de la cuenta' AS Regla, COUNT(*) AS Errores
  FROM s JOIN dbo.DimSaldoCuenta d ON d.SaldoCuentaKey = s.SaldoCuentaKey
 WHERE s.Orden = 1 AND s.SaldoInicial <> d.SaldoInicial
UNION ALL SELECT 'Saldo inicial = saldo final del mes anterior', COUNT(*) FROM s WHERE Orden > 1 AND SaldoInicial <> FinalAnterior
UNION ALL SELECT 'Final = inicial + creditos - debitos', COUNT(*) FROM s WHERE SaldoFinal <> SaldoInicial + TotalCreditos - TotalDebitos
UNION ALL SELECT 'SaldoFinalCRC = SaldoFinal x tipo de cambio', COUNT(*) FROM s WHERE SaldoFinalCRC <> ROUND(SaldoFinal * TipoCambioCierre, 2)
UNION ALL SELECT 'Cuentas en CRC con tipo de cambio 1', COUNT(*) FROM s JOIN dbo.DimMoneda m ON m.MonedaKey = s.MonedaKey WHERE m.EsBase = 1 AND s.TipoCambioCierre <> 1
UNION ALL SELECT 'Duplicados cuenta-periodo', COUNT(*) FROM (SELECT CuentaKey, FechaKey FROM dbo.FactSaldosConsolidados GROUP BY CuentaKey, FechaKey HAVING COUNT(*) > 1) x
UNION ALL SELECT 'Cuentas sin todos los meses', COUNT(*) FROM (SELECT CuentaKey FROM dbo.FactSaldosConsolidados GROUP BY CuentaKey
          HAVING COUNT(*) <> DATEDIFF(MONTH, CONVERT(date, CAST(MIN(FechaKey) AS char(8))), CONVERT(date, CAST(MAX(FechaKey) AS char(8)))) + 1) x
UNION ALL SELECT 'Tipo de cambio distinto al ultimo del mes', COUNT(*)
  FROM s JOIN dbo.DimMoneda m ON m.MonedaKey = s.MonedaKey AND m.EsBase = 0
  OUTER APPLY (SELECT TOP 1 CAST(t.TipoCambioCRC AS decimal(18,4)) AS Tasa FROM BFN_Stage.dbo.Stg_TipoCambio t
                WHERE t.CodigoMoneda = m.CodigoISO AND LEFT(t.FechaTipoCambio, 7) = CONCAT(s.Anio, '-', RIGHT(CONCAT('0', s.Mes), 2))
                ORDER BY t.FechaTipoCambio DESC) tc
 WHERE tc.Tasa IS NULL OR tc.Tasa <> s.TipoCambioCierre;

PRINT '3. Solo movimientos aprobados: recalculo independiente desde FactTransacciones';
WITH r AS (
    SELECT f.CuentaKey, f.FechaKey / 100 AS Periodo,
           SUM(CASE WHEN f.Naturaleza = 'C' THEN f.MontoOriginal ELSE 0 END) AS C,
           SUM(CASE WHEN f.Naturaleza = 'D' THEN f.MontoOriginal ELSE 0 END) AS D
      FROM dbo.FactTransacciones f
     WHERE f.Estado = 'A'
       AND NOT EXISTS (SELECT 1 FROM BFN_Stage.dbo.Ctl_Errores e
                        WHERE e.NombrePaquete = 'ETL02_FactSaldosConsolidados'
                          AND e.TablaOrigen = 'FactTransacciones'
                          AND e.LlaveRegistro = CONCAT(f.IdTransaccion, '-', f.TipoMovimiento))
     GROUP BY f.CuentaKey, f.FechaKey / 100
)
SELECT 'Totales del periodo distintos al recalculo' AS Regla, COUNT(*) AS Errores
  FROM dbo.FactSaldosConsolidados s
  FULL JOIN r ON r.CuentaKey = s.CuentaKey AND r.Periodo = s.FechaKey / 100
 WHERE s.CuentaKey IS NULL OR s.TotalCreditos <> ISNULL(r.C, 0) OR s.TotalDebitos <> ISNULL(r.D, 0);

PRINT '4. Auditoria';
SELECT IdEjecucion, NombrePaquete, RegistrosExtraidos AS Extraidos, RegistrosCargados AS Cargados,
       RegistrosRechazados AS Rechazados, Estado, Mensaje
  FROM BFN_Stage.dbo.Ctl_AuditoriaETL ORDER BY IdEjecucion;

PRINT '5. Rechazos';
SELECT NombrePaquete, LlaveRegistro, Motivo FROM BFN_Stage.dbo.Ctl_Errores ORDER BY IdError;
