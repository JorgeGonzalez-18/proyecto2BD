/* =====================================================================
   Parte 4 - Capa Silver: silver.usp_Cargar_Transaccion
   Lee incrementalmente desde bronze.Transaccion, normaliza fechas,
   valida reglas de negocio, calcula CRC y hace MERGE a silver.Transaccion.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE silver.usp_Cargar_Transaccion
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion  int,
            @Desde        bigint = 0,
            @Hasta        bigint = 0,
            @Extraidos    int    = 0,
            @Insertados   int    = 0,
            @Actualizados int    = 0;

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'silver',
        @Proceso            = 'silver.usp_Cargar_Transaccion',
        @Entidad            = 'silver.Transaccion',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        -- 1. Obtener rango incremental (watermark por IdIngesta de bronze.Transaccion)
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'silver',
            @Entidad  = 'Transaccion',
            @UltimoId = @Desde OUTPUT;

        SELECT @Hasta = ISNULL(MAX(IdIngesta), @Desde)
        FROM bronze.Transaccion;

        -- 2. Extraer lote incremental y normalizar fecha (soporta ISO 120 y DD/MM/YYYY 103)
        SELECT
            b.IdIngesta,
            b.IdRegistroOrigen,
            b.IdTransaccion,
            b.IdCuentaOrigen,
            b.IdCuentaDestino,
            NULLIF(LTRIM(RTRIM(b.CodigoSucursal)), '') AS CodigoSucursal,
            b.IdTipoTransaccion,
            b.IdMoneda,
            COALESCE(
                TRY_CONVERT(datetime2(0), LTRIM(RTRIM(b.FechaTransaccion)), 120),
                TRY_CONVERT(datetime2(0), LTRIM(RTRIM(b.FechaTransaccion)), 103)
            ) AS FechaHoraTransaccion,
            b.FechaRegistro,
            b.Monto,
            NULLIF(LTRIM(RTRIM(b.Descripcion)), '')      AS Descripcion,
            NULLIF(LTRIM(RTRIM(b.NumeroReferencia)), '') AS NumeroReferencia,
            UPPER(LTRIM(RTRIM(b.Estado)))                AS Estado,
            (SELECT b.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS DatoOriginalJson
        INTO #Lote
        FROM bronze.Transaccion b
        WHERE b.IdIngesta > @Desde
          AND b.IdIngesta <= @Hasta;

        SET @Extraidos = @@ROWCOUNT;

        -- 3. Evaluar duplicados y reglas de negocio en un solo paso (#Evaluadas)
        ;WITH Dedup AS (
            SELECT
                l.*,
                ROW_NUMBER() OVER (
                    PARTITION BY l.IdTransaccion
                    ORDER BY l.IdIngesta ASC
                ) AS NumFila
            FROM #Lote l
        )
        SELECT
            d.*,
            CASE
                WHEN d.IdTransaccion IS NULL OR d.IdTransaccion <= 0
                    THEN 'GEN_LLAVE_NULA'
                WHEN d.NumFila > 1
                    THEN 'GEN_DUPLICADO'
                WHEN d.FechaHoraTransaccion IS NULL
                    THEN 'TRX_FECHA_INVALIDA'
                WHEN CAST(d.FechaHoraTransaccion AS date) > CAST(SYSDATETIME() AS date)
                    THEN 'TRX_FECHA_FUTURA'
                WHEN d.Monto IS NULL OR d.Monto <= 0
                    THEN 'TRX_MONTO_INVALIDO'
                WHEN co.IdCuenta IS NULL
                  OR (d.IdCuentaDestino IS NOT NULL AND cd.IdCuenta IS NULL)
                    THEN 'TRX_CUENTA_NO_EXISTE'
                WHEN tt.IdTipoTransaccion IS NULL
                    THEN 'TRX_TIPO_NO_EXISTE'
                WHEN m.IdMoneda IS NULL
                    THEN 'TRX_MONEDA_NO_EXISTE'
                WHEN tt.RequiereDestino = 1
                 AND (d.IdCuentaDestino IS NULL OR d.IdCuentaDestino = d.IdCuentaOrigen)
                    THEN 'TRX_TRANSF_INCOMPLETA'
                ELSE NULL
            END AS CodigoRegla,
            CASE
                WHEN d.IdTransaccion IS NULL OR d.IdTransaccion <= 0
                    THEN N'IdTransaccion nulo o menor/igual a cero'
                WHEN d.NumFila > 1
                    THEN N'IdTransaccion duplicado dentro del lote'
                WHEN d.FechaHoraTransaccion IS NULL
                    THEN N'FechaTransaccion no convertible a fecha valida'
                WHEN CAST(d.FechaHoraTransaccion AS date) > CAST(SYSDATETIME() AS date)
                    THEN N'FechaTransaccion posterior a la fecha actual'
                WHEN d.Monto IS NULL OR d.Monto <= 0
                    THEN N'Monto nulo, cero o negativo'
                WHEN co.IdCuenta IS NULL
                  OR (d.IdCuentaDestino IS NOT NULL AND cd.IdCuenta IS NULL)
                    THEN N'Cuenta origen o destino no existe en silver.Cuenta'
                WHEN tt.IdTipoTransaccion IS NULL
                    THEN N'IdTipoTransaccion no existe en silver.TipoTransaccion'
                WHEN m.IdMoneda IS NULL
                    THEN N'IdMoneda no existe en silver.Moneda'
                WHEN tt.RequiereDestino = 1
                 AND (d.IdCuentaDestino IS NULL OR d.IdCuentaDestino = d.IdCuentaOrigen)
                    THEN N'Transferencia sin cuenta destino o con misma cuenta origen y destino'
                ELSE NULL
            END AS MotivoError,
            m.CodigoISO,
            m.EsBase
        INTO #Evaluadas
        FROM Dedup d
        LEFT JOIN silver.Cuenta          co ON co.IdCuenta          = d.IdCuentaOrigen
        LEFT JOIN silver.Cuenta          cd ON cd.IdCuenta          = d.IdCuentaDestino
        LEFT JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = d.IdTipoTransaccion
        LEFT JOIN silver.Moneda          m  ON m.IdMoneda           = d.IdMoneda;

        -- 4. Enviar rechazos a ctl.Errores sin duplicar
        INSERT INTO ctl.Errores
            (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
        SELECT
            @IdEjecucion,
            'silver',
            'silver.usp_Cargar_Transaccion',
            'bronze.Transaccion',
            COALESCE(CAST(e.IdTransaccion AS varchar(100)), CONCAT('ING-', e.IdIngesta)),
            e.CodigoRegla,
            e.MotivoError,
            e.DatoOriginalJson
        FROM #Evaluadas e
        WHERE e.CodigoRegla IS NOT NULL
          AND NOT EXISTS (
              SELECT 1
              FROM ctl.Errores err
              WHERE err.Capa          = 'silver'
                AND err.TablaOrigen   = 'bronze.Transaccion'
                AND ISNULL(err.LlaveRegistro, '') = COALESCE(CAST(e.IdTransaccion AS varchar(100)), CONCAT('ING-', e.IdIngesta))
                AND err.CodigoRegla   = e.CodigoRegla
          );

        -- 5. Conservar solo las filas validas para conversion de moneda y carga
        SELECT
            e.IdIngesta,
            e.IdRegistroOrigen,
            e.IdTransaccion,
            e.IdCuentaOrigen,
            e.IdCuentaDestino,
            e.CodigoSucursal,
            e.IdTipoTransaccion,
            e.IdMoneda,
            e.CodigoISO,
            e.EsBase,
            CAST(e.FechaHoraTransaccion AS date) AS FechaTransaccion,
            e.FechaHoraTransaccion,
            e.FechaRegistro,
            e.Monto,
            e.Descripcion,
            e.NumeroReferencia,
            e.Estado
        INTO #Validas
        FROM #Evaluadas e
        WHERE e.CodigoRegla IS NULL;
        -- 6. Calcular TipoCambioCRC y MontoCRC usando silver.TipoCambio
        SELECT
            v.*,
            CASE
                WHEN v.EsBase = 1 THEN CAST(1.0000 AS decimal(18,4))
                ELSE tc.TipoCambioCRC
            END AS TipoCambioCRC,
            CASE
                WHEN v.EsBase = 1 THEN v.Monto
                WHEN tc.TipoCambioCRC IS NOT NULL
                    THEN CAST(ROUND(v.Monto * tc.TipoCambioCRC, 2) AS decimal(18,2))
                ELSE NULL
            END AS MontoCRC
        INTO #ConMonedaEval
        FROM #Validas v
        LEFT JOIN silver.TipoCambio tc
               ON tc.CodigoMoneda = v.CodigoISO
              AND tc.Fecha        = v.FechaTransaccion;

        -- 7. Registrar en ctl.Errores las transacciones extranjeras sin tipo de cambio
        INSERT INTO ctl.Errores
            (IdEjecucion, Capa, Proceso, TablaOrigen, LlaveRegistro, CodigoRegla, Motivo, DatoOriginal)
        SELECT
            @IdEjecucion,
            'silver',
            'silver.usp_Cargar_Transaccion',
            'bronze.Transaccion',
            CAST(c.IdTransaccion AS varchar(100)),
            'TRX_SIN_TIPO_CAMBIO',
            CONCAT(N'No existe tipo de cambio para ', c.CodigoISO, N' en fecha ', CONVERT(varchar(10), c.FechaTransaccion, 120)),
            (SELECT c.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM #ConMonedaEval c
        WHERE c.TipoCambioCRC IS NULL
          AND NOT EXISTS (
              SELECT 1
              FROM ctl.Errores err
              WHERE err.Capa          = 'silver'
                AND err.TablaOrigen   = 'bronze.Transaccion'
                AND err.LlaveRegistro = CAST(c.IdTransaccion AS varchar(100))
                AND err.CodigoRegla   = 'TRX_SIN_TIPO_CAMBIO'
          );

        SELECT *
        INTO #ConMoneda
        FROM #ConMonedaEval
        WHERE TipoCambioCRC IS NOT NULL
          AND MontoCRC      IS NOT NULL;
        -- 8. MERGE idempotente hacia silver.Transaccion y actualizacion de watermark
        DECLARE @Acciones TABLE (Accion varchar(10));

        BEGIN TRAN;

            MERGE silver.Transaccion AS tgt
            USING #ConMoneda AS src
               ON tgt.IdTransaccion = src.IdTransaccion
            WHEN MATCHED THEN
                UPDATE SET
                    tgt.IdRegistroOrigen     = src.IdRegistroOrigen,
                    tgt.IdCuentaOrigen       = src.IdCuentaOrigen,
                    tgt.IdCuentaDestino      = src.IdCuentaDestino,
                    tgt.CodigoSucursal       = src.CodigoSucursal,
                    tgt.IdTipoTransaccion    = src.IdTipoTransaccion,
                    tgt.IdMoneda             = src.IdMoneda,
                    tgt.FechaTransaccion     = src.FechaTransaccion,
                    tgt.FechaHoraTransaccion = src.FechaHoraTransaccion,
                    tgt.FechaRegistro        = src.FechaRegistro,
                    tgt.Monto                = src.Monto,
                    tgt.Descripcion          = src.Descripcion,
                    tgt.NumeroReferencia     = src.NumeroReferencia,
                    tgt.Estado               = src.Estado,
                    tgt.TipoCambioCRC        = src.TipoCambioCRC,
                    tgt.MontoCRC             = src.MontoCRC,
                    tgt.IdIngestaOrigen      = src.IdIngesta,
                    tgt.IdEjecucion          = @IdEjecucion,
                    tgt.FechaActualizacion   = SYSDATETIME()
            WHEN NOT MATCHED THEN
                INSERT (
                    IdTransaccion, IdRegistroOrigen, IdCuentaOrigen, IdCuentaDestino,
                    CodigoSucursal, IdTipoTransaccion, IdMoneda, FechaTransaccion,
                    FechaHoraTransaccion, FechaRegistro, Monto, Descripcion,
                    NumeroReferencia, Estado, TipoCambioCRC, MontoCRC,
                    IdIngestaOrigen, IdEjecucion
                )
                VALUES (
                    src.IdTransaccion, src.IdRegistroOrigen, src.IdCuentaOrigen, src.IdCuentaDestino,
                    src.CodigoSucursal, src.IdTipoTransaccion, src.IdMoneda, src.FechaTransaccion,
                    src.FechaHoraTransaccion, src.FechaRegistro, src.Monto, src.Descripcion,
                    src.NumeroReferencia, src.Estado, src.TipoCambioCRC, src.MontoCRC,
                    src.IdIngesta, @IdEjecucion
                )
            OUTPUT $action INTO @Acciones(Accion);

            SELECT
                @Insertados   = ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0),
                @Actualizados = ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0)
            FROM @Acciones;

            IF @Hasta > @Desde
                EXEC ctl.usp_Watermark_Actualizar
                    @Capa        = 'silver',
                    @Entidad     = 'Transaccion',
                    @UltimoId    = @Hasta,
                    @UltimaFecha = NULL,
                    @IdEjecucion = @IdEjecucion;

        COMMIT;

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion  = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = NULL,
            @Estado       = 'Exitoso',
            @Mensaje      = N'Carga incremental de silver.Transaccion completada';

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion  = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = NULL,
            @Estado       = 'Exitoso',
            @Mensaje      = N'Extraccion incremental completada (fase base)';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO