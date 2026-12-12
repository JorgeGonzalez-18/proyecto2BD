/* =====================================================================
   Parte 5 - Gold: hecho de saldos consolidados
   gold.usp_Cargar_FactSaldosConsolidados

   Fuente: silver.SaldoCuentaMensual. Grano: una fila por cuenta y mes.
     - CuentaKey, ClienteKey, SucursalKey : gold.DimCuenta (por IdCuenta)
     - MonedaKey                          : gold.DimMoneda (moneda de la cuenta)
     - FechaKey                           : gold.DimFecha del ultimo dia del mes
     - SaldoCuentaKey                     : gold.DimSaldoCuenta (por IdSaldoInicial; -1 si no esta)
     - CantidadMovimientos                : movimientos aprobados del mes
     - SaldoInicialCRC / SaldoFinalCRC    : con el TC de cierre del periodo

   Incremental: watermark ('gold', 'FactSaldosConsolidados').UltimaFecha =
   FechaActualizacion maxima de silver.SaldoCuentaMensual cargada. Ademas se
   reintentan las filas de silver que aun no estan en el hecho (por ejemplo,
   rechazadas antes porque faltaba una dimension).

   Rechazos (ctl.Errores, Capa = 'gold'):
     GLD_LLAVE_NO_RESUELTA : la cuenta no esta en DimCuenta o la fecha de cierre
                             no esta en DimFecha.
     SAL_SIN_TC_CIERRE     : el periodo no tiene tipo de cambio de cierre.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

UPDATE ctl.Watermark
   SET Descripcion = 'UltimaFecha = FechaActualizacion max de silver.SaldoCuentaMensual cargada'
 WHERE Capa = 'gold' AND Entidad = 'FactSaldosConsolidados';
GO

CREATE OR ALTER PROCEDURE gold.usp_Cargar_FactSaldosConsolidados
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    DECLARE @Proceso varchar(128) = 'gold.usp_Cargar_FactSaldosConsolidados',
            @IdEjecucion int, @IdNoUsado bigint, @Ahora datetime2(3) = SYSDATETIME(),
            @Desde datetime2(3), @Hasta datetime2(3),
            @Extraidos int = 0, @Insertados int = 0, @Actualizados int = 0, @Eliminados int = 0,
            @Mensaje nvarchar(2000);
    DECLARE @Acciones TABLE (Accion nvarchar(10) NOT NULL);

    EXEC ctl.usp_Auditoria_Inicio 'gold', @Proceso, 'gold.FactSaldosConsolidados',
         @IdEjecucionMaestra, @IdEjecucion OUTPUT;
    BEGIN TRY
        EXEC ctl.usp_Watermark_Obtener 'gold', 'FactSaldosConsolidados', @IdNoUsado OUTPUT, @Desde OUTPUT;
        SELECT @Hasta = MAX(FechaActualizacion) FROM silver.SaldoCuentaMensual;

        /* 1. Filas de silver nuevas o modificadas, mas las que aun no llegaron al hecho */
        CREATE TABLE #Fuente (
            IdCuenta         bigint        NOT NULL,
            Periodo          int           NOT NULL,
            Anio             smallint      NOT NULL,
            Mes              tinyint       NOT NULL,
            FechaCierre      date          NOT NULL,
            IdSaldoInicial   bigint        NULL,
            SaldoInicial     decimal(18,2) NOT NULL,
            TotalCreditos    decimal(18,2) NOT NULL,
            TotalDebitos     decimal(18,2) NOT NULL,
            SaldoFinal       decimal(18,2) NOT NULL,
            TipoCambioCierre decimal(18,4) NULL,
            SaldoFinalCRC    decimal(18,2) NULL,
            CuentaKey        int           NULL,
            ClienteKey       int           NULL,
            SucursalKey      int           NULL,
            MonedaKey        int           NULL,
            FechaKey         int           NULL,
            SaldoCuentaKey   int           NULL,
            PRIMARY KEY (IdCuenta, Periodo)
        );

        INSERT INTO #Fuente
        SELECT s.IdCuenta, s.Periodo, s.Anio, s.Mes, s.FechaCierre, s.IdSaldoInicial,
               s.SaldoInicial, s.TotalCreditos, s.TotalDebitos, s.SaldoFinal,
               s.TipoCambioCierre, s.SaldoFinalCRC,
               dc.CuentaKey, dc.ClienteKey, dc.SucursalKey,
               ISNULL(dm.MonedaKey, dc.MonedaKey),
               df.FechaKey,
               ISNULL(ds.SaldoCuentaKey, -1)
          FROM silver.SaldoCuentaMensual s
          LEFT JOIN gold.DimCuenta      dc ON dc.IdCuenta = s.IdCuenta
          LEFT JOIN gold.DimMoneda      dm ON dm.IdMoneda = s.IdMoneda
          LEFT JOIN gold.DimFecha       df ON df.Fecha = s.FechaCierre
          LEFT JOIN gold.DimSaldoCuenta ds ON ds.IdSaldoInicial = s.IdSaldoInicial
         WHERE s.FechaActualizacion <= @Hasta
           AND (   @Desde IS NULL
                OR s.FechaActualizacion > @Desde
                OR NOT EXISTS (SELECT 1
                                 FROM gold.FactSaldosConsolidados f
                                 JOIN gold.DimCuenta d2 ON d2.CuentaKey = f.CuentaKey
                                WHERE d2.IdCuenta = s.IdCuenta AND f.Periodo = s.Periodo));
        SET @Extraidos = @@ROWCOUNT;

        /* Cantidad de movimientos aprobados del mes */
        CREATE TABLE #Cantidad (IdCuenta bigint NOT NULL, Periodo int NOT NULL, Cantidad int NOT NULL,
                                PRIMARY KEY (IdCuenta, Periodo));
        INSERT INTO #Cantidad (IdCuenta, Periodo, Cantidad)
        SELECT m.IdCuenta, m.Periodo, COUNT(*)
          FROM silver.SaldoMovimiento m
         WHERE EXISTS (SELECT 1 FROM #Fuente f WHERE f.IdCuenta = m.IdCuenta AND f.Periodo = m.Periodo)
         GROUP BY m.IdCuenta, m.Periodo;

        BEGIN TRAN;
            /* 2. Rechazos */
            INSERT INTO ctl.Errores (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
            SELECT @IdEjecucion, 'gold', @Proceso, 'silver.SaldoCuentaMensual',
                   CONCAT(f.IdCuenta, '-', f.Periodo), r.CodigoRegla, r.Motivo,
                   (SELECT f.IdCuenta, f.Periodo, f.FechaCierre, f.IdSaldoInicial, f.SaldoFinal, f.TipoCambioCierre
                       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
              FROM #Fuente f
             CROSS APPLY (
                    SELECT 'GLD_LLAVE_NO_RESUELTA',
                           CONCAT(N'Sin llave en ',
                                  CASE WHEN f.CuentaKey IS NULL THEN N'gold.DimCuenta (IdCuenta ' + CAST(f.IdCuenta AS nvarchar(20)) + N') ' ELSE N'' END,
                                  CASE WHEN f.FechaKey  IS NULL THEN N'gold.DimFecha (' + CONVERT(nvarchar(10), f.FechaCierre, 23) + N')' ELSE N'' END)
                     WHERE f.CuentaKey IS NULL OR f.FechaKey IS NULL
                    UNION ALL
                    SELECT 'SAL_SIN_TC_CIERRE',
                           CONCAT(N'Sin tipo de cambio de cierre para el periodo ', f.Periodo)
                     WHERE f.TipoCambioCierre IS NULL
                 ) AS r (CodigoRegla, Motivo)
             WHERE NOT EXISTS (SELECT 1 FROM ctl.Errores e
                                WHERE e.Capa = 'gold' AND e.TablaOrigen = 'silver.SaldoCuentaMensual'
                                  AND e.LlaveRegistro = CONCAT(f.IdCuenta, '-', f.Periodo)
                                  AND e.CodigoRegla = r.CodigoRegla);

            /* 3. MERGE de las filas validas */
            WITH Origen AS (
                SELECT f.CuentaKey, f.FechaKey, f.ClienteKey, f.SucursalKey, f.MonedaKey, f.SaldoCuentaKey,
                       f.Anio, f.Mes, f.Periodo, f.SaldoInicial, f.TotalCreditos, f.TotalDebitos, f.SaldoFinal,
                       ISNULL(c.Cantidad, 0) AS CantidadMovimientos,
                       f.TipoCambioCierre,
                       ROUND(f.SaldoInicial * f.TipoCambioCierre, 2) AS SaldoInicialCRC,
                       f.SaldoFinalCRC
                  FROM #Fuente f
                  LEFT JOIN #Cantidad c ON c.IdCuenta = f.IdCuenta AND c.Periodo = f.Periodo
                 WHERE f.CuentaKey IS NOT NULL AND f.FechaKey IS NOT NULL AND f.TipoCambioCierre IS NOT NULL
            )
            MERGE gold.FactSaldosConsolidados AS d
            USING Origen AS o
               ON d.CuentaKey = o.CuentaKey AND d.Periodo = o.Periodo
            WHEN MATCHED AND EXISTS (
                    SELECT o.FechaKey, o.ClienteKey, o.SucursalKey, o.MonedaKey, o.SaldoCuentaKey, o.Anio, o.Mes,
                           o.SaldoInicial, o.TotalCreditos, o.TotalDebitos, o.SaldoFinal, o.CantidadMovimientos,
                           o.TipoCambioCierre, o.SaldoInicialCRC, o.SaldoFinalCRC
                    EXCEPT
                    SELECT d.FechaKey, d.ClienteKey, d.SucursalKey, d.MonedaKey, d.SaldoCuentaKey, d.Anio, d.Mes,
                           d.SaldoInicial, d.TotalCreditos, d.TotalDebitos, d.SaldoFinal, d.CantidadMovimientos,
                           d.TipoCambioCierre, d.SaldoInicialCRC, d.SaldoFinalCRC) THEN
                UPDATE SET FechaKey = o.FechaKey, ClienteKey = o.ClienteKey, SucursalKey = o.SucursalKey,
                           MonedaKey = o.MonedaKey, SaldoCuentaKey = o.SaldoCuentaKey, Anio = o.Anio, Mes = o.Mes,
                           SaldoInicial = o.SaldoInicial, TotalCreditos = o.TotalCreditos,
                           TotalDebitos = o.TotalDebitos, SaldoFinal = o.SaldoFinal,
                           CantidadMovimientos = o.CantidadMovimientos, TipoCambioCierre = o.TipoCambioCierre,
                           SaldoInicialCRC = o.SaldoInicialCRC, SaldoFinalCRC = o.SaldoFinalCRC,
                           FechaActualizacion = @Ahora, IdEjecucion = @IdEjecucion
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (CuentaKey, FechaKey, ClienteKey, SucursalKey, MonedaKey, SaldoCuentaKey, Anio, Mes, Periodo,
                        SaldoInicial, TotalCreditos, TotalDebitos, SaldoFinal, CantidadMovimientos,
                        TipoCambioCierre, SaldoInicialCRC, SaldoFinalCRC, IdEjecucion)
                VALUES (o.CuentaKey, o.FechaKey, o.ClienteKey, o.SucursalKey, o.MonedaKey, o.SaldoCuentaKey, o.Anio, o.Mes, o.Periodo,
                        o.SaldoInicial, o.TotalCreditos, o.TotalDebitos, o.SaldoFinal, o.CantidadMovimientos,
                        o.TipoCambioCierre, o.SaldoInicialCRC, o.SaldoFinalCRC, @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

            /* 4. Filas que ya no existen en silver (por ejemplo, la cuenta perdio su saldo inicial) */
            DELETE f
              FROM gold.FactSaldosConsolidados f
              JOIN gold.DimCuenta dc ON dc.CuentaKey = f.CuentaKey
             WHERE NOT EXISTS (SELECT 1 FROM silver.SaldoCuentaMensual s
                                WHERE s.IdCuenta = dc.IdCuenta AND s.Periodo = f.Periodo);
            SET @Eliminados = @@ROWCOUNT;

            IF @Hasta IS NOT NULL
                EXEC ctl.usp_Watermark_Actualizar 'gold', 'FactSaldosConsolidados', NULL, @Hasta, @IdEjecucion;
        COMMIT;

        SELECT @Insertados   = SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END),
               @Actualizados = SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END)
          FROM @Acciones;

        SET @Mensaje = CONCAT(N'Filas de silver leidas: ', @Extraidos,
                              N'. No cargadas (sin llave o sin TC): ',
                              (SELECT COUNT(*) FROM #Fuente WHERE CuentaKey IS NULL OR FechaKey IS NULL OR TipoCambioCierre IS NULL),
                              N'. Eliminadas del hecho: ', @Eliminados, N'.');
        EXEC ctl.usp_Auditoria_Fin @IdEjecucion, @Extraidos, @Insertados, @Actualizados,
             @Rechazados = NULL, @Estado = 'Exitoso', @Mensaje = @Mensaje;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC ctl.usp_Auditoria_Error @IdEjecucion;
        THROW;
    END CATCH
END;
GO
