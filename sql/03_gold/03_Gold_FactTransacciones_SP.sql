/* =====================================================================
   Parte 4 - Capa Gold: gold.usp_Cargar_FactTransacciones
   Lee incrementalmente desde silver.Transaccion, desdobla transferencias
   en movimientos E/R (y N para normales), resuelve llaves sustitutas en
   gold.Dim* y hace MERGE idempotente hacia gold.FactTransacciones.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE gold.usp_Cargar_FactTransacciones
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion  int,
            @DesdeId      bigint       = 0,
            @DesdeFecha   datetime2(3) = NULL,
            @HastaId      bigint       = 0,
            @HastaFecha   datetime2(3) = NULL,
            @Extraidos    int          = 0,
            @Insertados   int          = 0,
            @Actualizados int          = 0;

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'gold',
        @Proceso            = 'gold.usp_Cargar_FactTransacciones',
        @Entidad            = 'gold.FactTransacciones',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        -- 1. Obtener watermark de Gold
        EXEC ctl.usp_Watermark_Obtener
            @Capa        = 'gold',
            @Entidad     = 'FactTransacciones',
            @UltimoId    = @DesdeId    OUTPUT,
            @UltimaFecha = @DesdeFecha OUTPUT;

        -- 2. Leer lote incremental desde silver.Transaccion
        SELECT
            t.IdTransaccion,
            t.IdRegistroOrigen,
            t.IdCuentaOrigen,
            t.IdCuentaDestino,
            t.CodigoSucursal,
            t.IdTipoTransaccion,
            t.IdMoneda,
            t.FechaTransaccion,
            t.Monto,
            t.Descripcion,
            t.NumeroReferencia,
            t.Estado,
            t.TipoCambioCRC,
            t.MontoCRC,
            t.FechaActualizacion,
            tt.RequiereDestino,
            tt.NaturalezaOrigen,
            tt.NaturalezaDestino
        INTO #LoteSilver
        FROM silver.Transaccion t
        INNER JOIN silver.TipoTransaccion tt
                ON tt.IdTipoTransaccion = t.IdTipoTransaccion
        WHERE t.FechaActualizacion > ISNULL(@DesdeFecha, '1900-01-01');

        SET @Extraidos = @@ROWCOUNT;

        SELECT
            @HastaId    = ISNULL(MAX(IdRegistroOrigen), @DesdeId),
            @HastaFecha = ISNULL(MAX(FechaActualizacion), @DesdeFecha)
        FROM #LoteSilver;

        -- 3. Desdoblar movimientos: N (normal), E (envia), R (recibe)
        SELECT
            l.IdTransaccion,
            l.IdRegistroOrigen,
            mov.TipoMovimiento,
            mov.Naturaleza,
            mov.IdCuentaMovimiento,
            mov.IdCuentaContraparte,
            l.CodigoSucursal,
            l.IdTipoTransaccion,
            l.IdMoneda,
            l.FechaTransaccion,
            l.Monto               AS MontoOriginal,
            l.TipoCambioCRC       AS TipoCambioAplicado,
            l.MontoCRC,
            l.Descripcion,
            l.NumeroReferencia,
            l.Estado
        INTO #Movimientos
        FROM #LoteSilver l
        CROSS APPLY (
            SELECT 'N' AS TipoMovimiento,
                   l.NaturalezaOrigen AS Naturaleza,
                   l.IdCuentaOrigen   AS IdCuentaMovimiento,
                   CAST(NULL AS bigint) AS IdCuentaContraparte
            WHERE l.RequiereDestino = 0

            UNION ALL

            SELECT 'E', l.NaturalezaOrigen, l.IdCuentaOrigen, l.IdCuentaDestino
            WHERE l.RequiereDestino = 1

            UNION ALL

            SELECT 'R', ISNULL(l.NaturalezaDestino, 'C'), l.IdCuentaDestino, l.IdCuentaOrigen
            WHERE l.RequiereDestino = 1
        ) mov;

        -- 4. Resolver Surrogate Keys contra las dimensiones Gold
        SELECT
            df.FechaKey,
            ISNULL(dc.CuentaKey, -1)           AS CuentaKey,
            ISNULL(dc.ClienteKey, -1)          AS ClienteKey,
            COALESCE(ds.SucursalKey, dc.SucursalKey, -1) AS SucursalKey,
            ISNULL(dtt.TipoTransaccionKey, -1) AS TipoTransaccionKey,
            ISNULL(dm.MonedaKey, -1)           AS MonedaKey,
            dcp.CuentaKey                      AS CuentaContraparteKey,
            m.IdTransaccion,
            m.IdRegistroOrigen,
            m.TipoMovimiento,
            m.Naturaleza,
            m.NumeroReferencia,
            m.Descripcion,
            m.Estado,
            m.MontoOriginal,
            m.TipoCambioAplicado,
            m.MontoCRC
        INTO #ListosGold
        FROM #Movimientos m
        LEFT JOIN gold.DimFecha           df  ON df.Fecha             = m.FechaTransaccion
        LEFT JOIN gold.DimCuenta          dc  ON dc.IdCuenta          = m.IdCuentaMovimiento
        LEFT JOIN gold.DimCuenta          dcp ON dcp.IdCuenta         = m.IdCuentaContraparte
        LEFT JOIN gold.DimSucursal        ds  ON ds.CodigoSucursal    = m.CodigoSucursal
        LEFT JOIN gold.DimTipoTransaccion dtt ON dtt.IdTipoTransaccion = m.IdTipoTransaccion
        LEFT JOIN gold.DimMoneda          dm  ON dm.IdMoneda          = m.IdMoneda;

        -- 4.1 Registrar en ctl.Errores si alguna llave sustituta no se resolvio
        INSERT INTO ctl.Errores
            (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
        SELECT
            @IdEjecucion,
            'gold',
            'gold.usp_Cargar_FactTransacciones',
            'silver.Transaccion',
            CONCAT(g.IdTransaccion, '-', g.TipoMovimiento),
            'GLD_LLAVE_NO_RESUELTA',
            CASE
                WHEN g.FechaKey IS NULL
                    THEN N'FechaKey no encontrado en gold.DimFecha (movimiento omitido del hecho)'
                ELSE N'Una o mas dimensiones cayeron en miembro -1 (No definido)'
            END,
            (SELECT g.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM #ListosGold g
        WHERE (
                g.FechaKey IS NULL
             OR g.CuentaKey = -1
             OR g.ClienteKey = -1
             OR g.SucursalKey = -1
             OR g.TipoTransaccionKey = -1
             OR g.MonedaKey = -1
        )
          AND NOT EXISTS (
              SELECT 1
              FROM ctl.Errores err
              WHERE err.Capa          = 'gold'
                AND err.TablaOrigen   = 'silver.Transaccion'
                AND err.LlaveRegistro = CONCAT(g.IdTransaccion, '-', g.TipoMovimiento)
                AND err.CodigoRegla   = 'GLD_LLAVE_NO_RESUELTA'
          );

        -- 5. MERGE idempotente hacia gold.FactTransacciones
        DECLARE @Acciones TABLE (Accion varchar(10));

        BEGIN TRAN;

            MERGE gold.FactTransacciones AS tgt
            USING (SELECT * FROM #ListosGold WHERE FechaKey IS NOT NULL) AS src
               ON tgt.IdTransaccion  = src.IdTransaccion
              AND tgt.TipoMovimiento = src.TipoMovimiento
            WHEN MATCHED THEN
                UPDATE SET
                    tgt.FechaKey             = src.FechaKey,
                    tgt.CuentaKey            = src.CuentaKey,
                    tgt.ClienteKey           = src.ClienteKey,
                    tgt.SucursalKey          = src.SucursalKey,
                    tgt.TipoTransaccionKey   = src.TipoTransaccionKey,
                    tgt.MonedaKey            = src.MonedaKey,
                    tgt.CuentaContraparteKey = src.CuentaContraparteKey,
                    tgt.IdRegistroOrigen     = src.IdRegistroOrigen,
                    tgt.Naturaleza           = src.Naturaleza,
                    tgt.NumeroReferencia     = src.NumeroReferencia,
                    tgt.Descripcion          = src.Descripcion,
                    tgt.Estado               = src.Estado,
                    tgt.MontoOriginal        = src.MontoOriginal,
                    tgt.TipoCambioAplicado   = src.TipoCambioAplicado,
                    tgt.MontoCRC             = src.MontoCRC,
                    tgt.FechaActualizacion   = SYSDATETIME(),
                    tgt.IdEjecucion          = @IdEjecucion
            WHEN NOT MATCHED THEN
                INSERT (
                    FechaKey, CuentaKey, ClienteKey, SucursalKey,
                    TipoTransaccionKey, MonedaKey, CuentaContraparteKey,
                    IdTransaccion, IdRegistroOrigen, TipoMovimiento, Naturaleza,
                    NumeroReferencia, Descripcion, Estado,
                    MontoOriginal, TipoCambioAplicado, MontoCRC, IdEjecucion
                )
                VALUES (
                    src.FechaKey, src.CuentaKey, src.ClienteKey, src.SucursalKey,
                    src.TipoTransaccionKey, src.MonedaKey, src.CuentaContraparteKey,
                    src.IdTransaccion, src.IdRegistroOrigen, src.TipoMovimiento, src.Naturaleza,
                    src.NumeroReferencia, src.Descripcion, src.Estado,
                    src.MontoOriginal, src.TipoCambioAplicado, src.MontoCRC, @IdEjecucion
                )
            OUTPUT $action INTO @Acciones(Accion);

            SELECT
                @Insertados   = ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0),
                @Actualizados = ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0)
            FROM @Acciones;

            IF @HastaFecha IS NOT NULL AND (@DesdeFecha IS NULL OR @HastaFecha > @DesdeFecha)
                EXEC ctl.usp_Watermark_Actualizar
                    @Capa        = 'gold',
                    @Entidad     = 'FactTransacciones',
                    @UltimoId    = @HastaId,
                    @UltimaFecha = @HastaFecha,
                    @IdEjecucion = @IdEjecucion;

        COMMIT;

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion  = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = NULL,
            @Estado       = 'Exitoso',
            @Mensaje      = N'Carga incremental de gold.FactTransacciones completada';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO