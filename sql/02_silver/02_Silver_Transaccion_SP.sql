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

        -- (En los siguientes commits aqui iran: Validaciones, Moneda y MERGE)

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