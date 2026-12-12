/* =====================================================================
   Parte 5 - Prueba 3: carga incremental
   Casos (todas en cuentas en CRC con saldo inicial):
     9101 deposito aprobado 2025-12-31 en la cuenta A
     9102 transferencia aprobada 2025-12-31 de la cuenta B a la C
     9103 deposito PENDIENTE 2025-12-31 en la cuenta A   (no debe afectar saldos)
     9104 deposito aprobado ATRASADO 2025-06-15 en la cuenta D
          (corrige junio y el arrastre de todos los meses siguientes)
   En modo sintetico ademas se aprueba una transaccion que estaba pendiente.

   Modo integrado: si existen BFN_Operacional y bronze.usp_Cargar_Transaccion,
   las transacciones se insertan en el origen y recorren Bronze -> Silver -> Gold.
   Modo sintetico: se insertan directo en silver.Transaccion (simula la Parte 4).
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
GO

/* Foto del hecho antes de la carga */
IF OBJECT_ID('tempdb..#Antes') IS NOT NULL DROP TABLE #Antes;
SELECT f.CuentaKey, f.Periodo, f.SaldoInicial, f.TotalCreditos, f.TotalDebitos, f.SaldoFinal, f.SaldoFinalCRC
  INTO #Antes
  FROM gold.FactSaldosConsolidados f;
GO

DECLARE @Integrado bit = CASE WHEN DB_ID('BFN_Operacional') IS NOT NULL
                               AND OBJECT_ID('bronze.usp_Cargar_Transaccion', 'P') IS NOT NULL THEN 1 ELSE 0 END;

IF @Integrado = 1
BEGIN
    PRINT 'Modo integrado: insertando en BFN_Operacional.dbo.Transaccion';
    EXEC (N'
    DECLARE @a bigint, @b bigint, @c bigint, @d bigint;
    SELECT @a = MIN(IdCuenta) FROM BFN_Operacional.dbo.Cuenta WHERE IdMoneda = 1 AND Estado = ''A'';
    SELECT @b = MIN(IdCuenta) FROM BFN_Operacional.dbo.Cuenta WHERE IdMoneda = 1 AND Estado = ''A'' AND IdCuenta > @a;
    SELECT @c = MIN(IdCuenta) FROM BFN_Operacional.dbo.Cuenta WHERE IdMoneda = 1 AND Estado = ''A'' AND IdCuenta > @b;
    SELECT @d = MIN(IdCuenta) FROM BFN_Operacional.dbo.Cuenta WHERE IdMoneda = 1 AND Estado = ''A'' AND IdCuenta > @c;
    INSERT INTO BFN_Operacional.dbo.Transaccion (IdTransaccion, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal,
           IdTipoTransaccion, IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado)
    SELECT v.Id, v.Origen, v.Destino, ''SJ-001'', v.Tipo, 1, v.Fecha, SYSDATETIME(), v.Monto,
           ''Prueba incremental Parte 5'', CONCAT(''INC5-'', v.Id), v.Estado
      FROM (VALUES (9101, @a, CAST(NULL AS bigint), 1, ''2025-12-31 10:00:00'', 10000.00, ''A''),
                   (9102, @b, @c,                   3, ''2025-12-31 10:00:00'',  2500.00, ''A''),
                   (9103, @a, CAST(NULL AS bigint), 1, ''2025-12-31 10:00:00'',  7777.00, ''P''),
                   (9104, @d, CAST(NULL AS bigint), 1, ''2025-06-15 09:00:00'', 33333.00, ''A'')
           ) v (Id, Origen, Destino, Tipo, Fecha, Monto, Estado)
     WHERE NOT EXISTS (SELECT 1 FROM BFN_Operacional.dbo.Transaccion t WHERE t.IdTransaccion = v.Id);');
END
ELSE
BEGIN
    PRINT 'Modo sintetico: insertando en silver.Transaccion';
    DECLARE @Cuentas TABLE (Orden int IDENTITY(1,1), IdCuenta bigint);
    INSERT INTO @Cuentas (IdCuenta)
    SELECT TOP (4) c.IdCuenta
      FROM silver.Cuenta c
      JOIN silver.Moneda m ON m.IdMoneda = c.IdMoneda AND m.CodigoISO = 'CRC'
     WHERE EXISTS (SELECT 1 FROM silver.SaldoInicialCuenta s WHERE s.IdCuenta = c.IdCuenta)
     ORDER BY c.IdCuenta;

    DECLARE @a bigint = (SELECT IdCuenta FROM @Cuentas WHERE Orden = 1),
            @b bigint = (SELECT IdCuenta FROM @Cuentas WHERE Orden = 2),
            @c bigint = (SELECT IdCuenta FROM @Cuentas WHERE Orden = 3),
            @d bigint = (SELECT IdCuenta FROM @Cuentas WHERE Orden = 4),
            @IdCrc int = (SELECT IdMoneda FROM silver.Moneda WHERE CodigoISO = 'CRC'),
            @IdDep int = (SELECT MIN(IdTipoTransaccion) FROM silver.TipoTransaccion WHERE RequiereDestino = 0 AND NaturalezaOrigen = 'C'),
            @IdTrf int = (SELECT MIN(IdTipoTransaccion) FROM silver.TipoTransaccion WHERE RequiereDestino = 1);

    INSERT INTO silver.Transaccion (IdTransaccion, IdRegistroOrigen, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal,
           IdTipoTransaccion, IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado,
           TipoCambioCRC, MontoCRC)
    SELECT v.Id, v.Id, v.Origen, v.Destino, NULL, v.Tipo, @IdCrc, v.Fecha, SYSDATETIME(), v.Monto,
           'Prueba incremental Parte 5', CONCAT('INC5-', v.Id), v.Estado, 1, v.Monto
      FROM (VALUES (9101, @a, CAST(NULL AS bigint), @IdDep, CAST('2025-12-31' AS date), 10000.00, 'A'),
                   (9102, @b, @c,                   @IdTrf, CAST('2025-12-31' AS date),  2500.00, 'A'),
                   (9103, @a, CAST(NULL AS bigint), @IdDep, CAST('2025-12-31' AS date),  7777.00, 'P'),
                   (9104, @d, CAST(NULL AS bigint), @IdDep, CAST('2025-06-15' AS date), 33333.00, 'A')
           ) v (Id, Origen, Destino, Tipo, Fecha, Monto, Estado)
     WHERE NOT EXISTS (SELECT 1 FROM silver.Transaccion t WHERE t.IdTransaccion = v.Id);

    /* Una transaccion pendiente pasa a aprobada (simula la actualizacion de la Parte 4) */
    UPDATE TOP (1) silver.Transaccion
       SET Estado = 'A', FechaActualizacion = SYSDATETIME()
     WHERE Estado = 'P' AND IdTransaccion < 9000
       AND IdCuentaDestino IS NULL;
END;
GO

PRINT '=== Carga incremental ===';
EXEC ctl.usp_Master_Medallion @TipoCarga = 'Incremental', @OmitirFaltantes = 1;
GO

PRINT '=== Movimientos de las transacciones de prueba (9103 pendiente no debe aparecer) ===';
SELECT IdTransaccion, TipoMovimiento, IdCuenta, Periodo, Naturaleza, Monto
  FROM silver.SaldoMovimiento
 WHERE IdTransaccion BETWEEN 9101 AND 9104
 ORDER BY IdTransaccion, TipoMovimiento;

PRINT '=== Saldos que cambiaron ===';
SELECT dc.IdCuenta, d.Periodo,
       a.SaldoInicial AS SaldoInicialAntes, d.SaldoInicial AS SaldoInicialDespues,
       a.TotalCreditos AS CreditosAntes, d.TotalCreditos AS CreditosDespues,
       a.TotalDebitos AS DebitosAntes, d.TotalDebitos AS DebitosDespues,
       a.SaldoFinal AS SaldoFinalAntes, d.SaldoFinal AS SaldoFinalDespues
  FROM gold.FactSaldosConsolidados d
  JOIN gold.DimCuenta dc ON dc.CuentaKey = d.CuentaKey
  LEFT JOIN #Antes a ON a.CuentaKey = d.CuentaKey AND a.Periodo = d.Periodo
 WHERE a.CuentaKey IS NULL
    OR a.SaldoInicial <> d.SaldoInicial OR a.TotalCreditos <> d.TotalCreditos
    OR a.TotalDebitos <> d.TotalDebitos OR a.SaldoFinal <> d.SaldoFinal
 ORDER BY dc.IdCuenta, d.Periodo;
GO
