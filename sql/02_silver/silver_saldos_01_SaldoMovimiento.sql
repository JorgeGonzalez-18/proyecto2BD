/* =====================================================================
   Parte 5 - Silver: movimientos que afectan saldos
   silver.usp_Cargar_SaldoMovimiento

   Lee silver.Transaccion (Parte 4) y deja en silver.SaldoMovimiento solo
   los movimientos APROBADOS (Estado = 'A'), uno por cuenta afectada:
     - Tipo sin cuenta destino : 1 fila 'N' en la cuenta origen.
     - Transferencia           : 'E' (envia) en la cuenta origen con la
                                 NaturalezaOrigen y 'R' (recibe) en la
                                 cuenta destino con la NaturalezaDestino.

   Incremental: watermark ('silver', 'SaldoMovimiento').UltimaFecha =
   FechaActualizacion maxima de silver.Transaccion procesada. Cada lote
   reemplaza los movimientos de sus transacciones (MERGE con DELETE), asi
   que una transaccion que cambia de estado o de monto queda corregida.

   Rechazos (ctl.Errores, TablaOrigen = 'silver.Transaccion'): si un lado de
   una transferencia es invalido se descarta la transaccion completa, para
   no afectar una sola de las dos cuentas.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* Reglas propias de la Parte 5 (se agregan al catalogo de la Parte 1) */
INSERT INTO ctl.ReglaValidacion (CodigoRegla, Capa, Entidad, Descripcion)
SELECT v.CodigoRegla, v.Capa, v.Entidad, v.Descripcion
FROM (VALUES
    ('SAL_MOV_TIPO_NO_EXISTE',     'silver', 'SaldoMovimiento', N'Tipo de transaccion no existe en silver.TipoTransaccion'),
    ('SAL_MOV_TRANSF_INVALIDA',    'silver', 'SaldoMovimiento', N'Transferencia sin cuenta destino o con la misma cuenta en ambos lados'),
    ('SAL_MOV_CUENTA_NO_EXISTE',   'silver', 'SaldoMovimiento', N'Cuenta origen o destino no existe en silver.Cuenta'),
    ('SAL_MOV_MONEDA_DISTINTA',    'silver', 'SaldoMovimiento', N'La moneda de la transaccion es distinta a la de la cuenta afectada'),
    ('SAL_MOV_SIN_SALDO_INICIAL',  'silver', 'SaldoMovimiento', N'La cuenta afectada no tiene saldo inicial'),
    ('SAL_MOV_ANTERIOR_SALDO_INI', 'silver', 'SaldoMovimiento', N'Movimiento con fecha anterior al saldo inicial de la cuenta')
) AS v (CodigoRegla, Capa, Entidad, Descripcion)
WHERE NOT EXISTS (SELECT 1 FROM ctl.ReglaValidacion r WHERE r.CodigoRegla = v.CodigoRegla);
GO

CREATE OR ALTER PROCEDURE silver.usp_Cargar_SaldoMovimiento
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    DECLARE @Proceso varchar(128) = 'silver.usp_Cargar_SaldoMovimiento',
            @IdEjecucion int, @IdNoUsado bigint,
            @Desde datetime2(3), @Hasta datetime2(3),
            @Extraidos int = 0, @Insertados int = 0, @Actualizados int = 0, @Eliminados int = 0,
            @Mensaje nvarchar(2000);
    DECLARE @Acciones TABLE (Accion nvarchar(10) NOT NULL);

    EXEC ctl.usp_Auditoria_Inicio 'silver', @Proceso, 'silver.SaldoMovimiento',
         @IdEjecucionMaestra, @IdEjecucion OUTPUT;
    BEGIN TRY
        EXEC ctl.usp_Watermark_Obtener 'silver', 'SaldoMovimiento', @IdNoUsado OUTPUT, @Desde OUTPUT;
        SELECT @Hasta = MAX(FechaActualizacion) FROM silver.Transaccion;

        /* 1. Lote: transacciones nuevas o modificadas desde la ultima marca */
        CREATE TABLE #Lote (IdTransaccion bigint NOT NULL PRIMARY KEY);
        INSERT INTO #Lote (IdTransaccion)
        SELECT t.IdTransaccion
          FROM silver.Transaccion t
         WHERE (@Desde IS NULL OR t.FechaActualizacion > @Desde)
           AND t.FechaActualizacion <= @Hasta;
        SET @Extraidos = @@ROWCOUNT;

        /* Saldo inicial de referencia: el mas antiguo de cada cuenta */
        CREATE TABLE #SaldoIni (IdCuenta bigint NOT NULL PRIMARY KEY, FechaSaldoInicial date NOT NULL);
        INSERT INTO #SaldoIni (IdCuenta, FechaSaldoInicial)
        SELECT IdCuenta, MIN(FechaSaldoInicial) FROM silver.SaldoInicialCuenta GROUP BY IdCuenta;

        /* 2. Desdoble de las transacciones aprobadas del lote */
        CREATE TABLE #Mov (
            IdTransaccion    bigint        NOT NULL,
            TipoMovimiento   char(1)       NOT NULL,
            IdCuenta         bigint        NULL,
            FechaTransaccion date          NOT NULL,
            Naturaleza       char(1)       NULL,
            Monto            decimal(18,2) NOT NULL,
            IdMonedaTrx      int           NOT NULL,
            PRIMARY KEY (IdTransaccion, TipoMovimiento)
        );

        INSERT INTO #Mov (IdTransaccion, TipoMovimiento, IdCuenta, FechaTransaccion, Naturaleza, Monto, IdMonedaTrx)
        SELECT t.IdTransaccion, m.TipoMovimiento, m.IdCuenta, t.FechaTransaccion, m.Naturaleza, t.Monto, t.IdMoneda
          FROM silver.Transaccion t
          JOIN #Lote l ON l.IdTransaccion = t.IdTransaccion
          LEFT JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = t.IdTipoTransaccion
         CROSS APPLY (
                SELECT 'N', t.IdCuentaOrigen, tt.NaturalezaOrigen
                 WHERE ISNULL(tt.RequiereDestino, 0) = 0
                UNION ALL
                SELECT 'E', t.IdCuentaOrigen, tt.NaturalezaOrigen
                 WHERE tt.RequiereDestino = 1
                UNION ALL
                SELECT 'R', t.IdCuentaDestino,
                       ISNULL(tt.NaturalezaDestino, CASE tt.NaturalezaOrigen WHEN 'D' THEN 'C' ELSE 'D' END)
                 WHERE tt.RequiereDestino = 1
             ) AS m (TipoMovimiento, IdCuenta, Naturaleza)
         WHERE t.Estado = 'A';

        /* 3. Validaciones. Una regla incumplida en cualquier lado descarta la transaccion. */
        CREATE TABLE #Rechazo (
            IdTransaccion bigint        NOT NULL,
            CodigoRegla   varchar(50)   NOT NULL,
            Motivo        nvarchar(500) NOT NULL
        );

        INSERT INTO #Rechazo (IdTransaccion, CodigoRegla, Motivo)
        SELECT t.IdTransaccion, 'SAL_MOV_TIPO_NO_EXISTE',
               CONCAT(N'Tipo de transaccion ', t.IdTipoTransaccion, N' no existe')
          FROM silver.Transaccion t
          JOIN #Lote l ON l.IdTransaccion = t.IdTransaccion
         WHERE t.Estado = 'A'
           AND NOT EXISTS (SELECT 1 FROM silver.TipoTransaccion tt WHERE tt.IdTipoTransaccion = t.IdTipoTransaccion)
        UNION ALL
        SELECT t.IdTransaccion, 'SAL_MOV_TRANSF_INVALIDA',
               CASE WHEN t.IdCuentaDestino IS NULL THEN N'Transferencia sin cuenta destino'
                    ELSE N'Transferencia con la misma cuenta en origen y destino' END
          FROM silver.Transaccion t
          JOIN #Lote l ON l.IdTransaccion = t.IdTransaccion
          JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = t.IdTipoTransaccion
         WHERE t.Estado = 'A' AND tt.RequiereDestino = 1
           AND (t.IdCuentaDestino IS NULL OR t.IdCuentaDestino = t.IdCuentaOrigen)
        UNION ALL
        SELECT mv.IdTransaccion, 'SAL_MOV_CUENTA_NO_EXISTE',
               CONCAT(N'Cuenta ', ISNULL(CAST(mv.IdCuenta AS varchar(20)), 'NULL'), N' (', mv.TipoMovimiento, N') no existe')
          FROM #Mov mv
         WHERE mv.IdCuenta IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM silver.Cuenta c WHERE c.IdCuenta = mv.IdCuenta)
        UNION ALL
        SELECT mv.IdTransaccion, 'SAL_MOV_MONEDA_DISTINTA',
               CONCAT(N'Moneda de la transaccion ', mv.IdMonedaTrx, N' distinta a la de la cuenta ',
                      mv.IdCuenta, N' (', c.IdMoneda, N')')
          FROM #Mov mv
          JOIN silver.Cuenta c ON c.IdCuenta = mv.IdCuenta
         WHERE c.IdMoneda <> mv.IdMonedaTrx
        UNION ALL
        SELECT mv.IdTransaccion, 'SAL_MOV_SIN_SALDO_INICIAL',
               CONCAT(N'La cuenta ', mv.IdCuenta, N' no tiene saldo inicial')
          FROM #Mov mv
          JOIN silver.Cuenta c ON c.IdCuenta = mv.IdCuenta
         WHERE NOT EXISTS (SELECT 1 FROM #SaldoIni s WHERE s.IdCuenta = mv.IdCuenta)
        UNION ALL
        SELECT mv.IdTransaccion, 'SAL_MOV_ANTERIOR_SALDO_INI',
               CONCAT(N'Fecha ', CONVERT(char(10), mv.FechaTransaccion, 23), N' anterior al saldo inicial de la cuenta ',
                      mv.IdCuenta, N' (', CONVERT(char(10), s.FechaSaldoInicial, 23), N')')
          FROM #Mov mv
          JOIN #SaldoIni s ON s.IdCuenta = mv.IdCuenta
         WHERE mv.FechaTransaccion < s.FechaSaldoInicial;

        BEGIN TRAN;
            /* 3a. Registrar rechazos sin duplicar (una fila por transaccion y regla) */
            INSERT INTO ctl.Errores (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
            SELECT @IdEjecucion, 'silver', @Proceso, 'silver.Transaccion',
                   CAST(r.IdTransaccion AS varchar(100)), r.CodigoRegla, MIN(r.Motivo),
                   (SELECT t.IdTransaccion, t.IdCuentaOrigen, t.IdCuentaDestino, t.IdTipoTransaccion, t.IdMoneda,
                           t.FechaTransaccion, t.Monto, t.Estado
                      FROM silver.Transaccion t WHERE t.IdTransaccion = r.IdTransaccion
                       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
              FROM #Rechazo r
             WHERE NOT EXISTS (SELECT 1 FROM ctl.Errores e
                                WHERE e.Capa = 'silver' AND e.TablaOrigen = 'silver.Transaccion'
                                  AND e.LlaveRegistro = CAST(r.IdTransaccion AS varchar(100))
                                  AND e.CodigoRegla = r.CodigoRegla)
             GROUP BY r.IdTransaccion, r.CodigoRegla;

            /* 3b. Reemplazar los movimientos de las transacciones del lote */
            WITH Destino AS (
                SELECT sm.*
                  FROM silver.SaldoMovimiento sm
                 WHERE EXISTS (SELECT 1 FROM #Lote l WHERE l.IdTransaccion = sm.IdTransaccion)
            ),
            Origen AS (
                SELECT mv.IdTransaccion, mv.TipoMovimiento, mv.IdCuenta,
                       YEAR(mv.FechaTransaccion) * 100 + MONTH(mv.FechaTransaccion) AS Periodo,
                       mv.FechaTransaccion, mv.Naturaleza, mv.Monto
                  FROM #Mov mv
                 WHERE NOT EXISTS (SELECT 1 FROM #Rechazo r WHERE r.IdTransaccion = mv.IdTransaccion)
            )
            MERGE Destino AS d
            USING Origen AS o
               ON d.IdTransaccion = o.IdTransaccion AND d.TipoMovimiento = o.TipoMovimiento
            WHEN MATCHED AND (d.IdCuenta <> o.IdCuenta OR d.Periodo <> o.Periodo
                              OR d.FechaTransaccion <> o.FechaTransaccion
                              OR d.Naturaleza <> o.Naturaleza OR d.Monto <> o.Monto) THEN
                UPDATE SET IdCuenta = o.IdCuenta, Periodo = o.Periodo, FechaTransaccion = o.FechaTransaccion,
                           Naturaleza = o.Naturaleza, Monto = o.Monto, IdEjecucion = @IdEjecucion
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (IdTransaccion, TipoMovimiento, IdCuenta, Periodo, FechaTransaccion, Naturaleza, Monto, IdEjecucion)
                VALUES (o.IdTransaccion, o.TipoMovimiento, o.IdCuenta, o.Periodo, o.FechaTransaccion, o.Naturaleza, o.Monto, @IdEjecucion)
            WHEN NOT MATCHED BY SOURCE THEN
                DELETE
            OUTPUT $action INTO @Acciones (Accion);

            IF @Hasta IS NOT NULL
                EXEC ctl.usp_Watermark_Actualizar 'silver', 'SaldoMovimiento', NULL, @Hasta, @IdEjecucion;
        COMMIT;

        SELECT @Insertados   = SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END),
               @Actualizados = SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END),
               @Eliminados   = SUM(CASE WHEN Accion = 'DELETE' THEN 1 ELSE 0 END)
          FROM @Acciones;

        SET @Mensaje = CONCAT(N'Transacciones leidas: ', @Extraidos,
                              N'. Movimientos eliminados (transaccion ya no aprobada o rechazada): ', ISNULL(@Eliminados, 0),
                              N'. Transacciones rechazadas en el lote: ', (SELECT COUNT(DISTINCT IdTransaccion) FROM #Rechazo), N'.');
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
