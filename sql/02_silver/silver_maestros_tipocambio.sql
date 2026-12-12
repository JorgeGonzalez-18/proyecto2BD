/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/02_silver/silver_maestros_tipocambio.sql

   Proposito:
     Limpieza, conversion segura (TRY_CONVERT), homologacion de codigo ISO,
     deduplicacion por (FechaTipoCambio, CodigoMoneda), validacion con envio
     de rechazos a ctl.Errores y carga idempotente (MERGE) hacia:
       - silver.TipoCambio (catalogo de tasas diarias requerido por Parte 4 y 5)
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

CREATE OR ALTER PROCEDURE silver.usp_Cargar_TipoCambio
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'silver.usp_Cargar_TipoCambio';
    DECLARE @IdEjecucion   INT          = NULL;
    DECLARE @Extraidos     INT          = 0;
    DECLARE @Cargados      INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Rechazados    INT          = 0;
    DECLARE @MaxIdIngesta  BIGINT       = 0;
    DECLARE @UltimoIdIngesta  BIGINT       = 0;
    DECLARE @MaxBronzeIngesta BIGINT       = 0;
    DECLARE @Mensaje       VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC silver.usp_Registrar_Reglas_Maestros;

        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'silver',
            @Proceso            = @NombreProceso,
            @Entidad            = 'TipoCambio',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        -- Incremental por IdIngesta: Bronze guarda un snapshot completo por corrida
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'silver',
            @Entidad  = 'TipoCambio',
            @UltimoId = @UltimoIdIngesta OUTPUT;

        SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.TipoCambio;
        -- Si Bronze fue truncado y recargado desde 1, procesar desde 0
        IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
            SET @UltimoIdIngesta = 0;

        CREATE TABLE #StgTipoCambio (
            IdIngesta        BIGINT         NOT NULL,
            FechaRaw         VARCHAR(40)    NULL,
            FechaTipoCambio  DATE           NULL,
            MonedaRaw        VARCHAR(20)    NULL,
            CodigoMoneda     VARCHAR(10)    NULL,
            TasaRaw          VARCHAR(40)    NULL,
            TipoCambioCRC    DECIMAL(18,4)  NULL,
            Fuente           VARCHAR(100)   NULL,
            Referencia       VARCHAR(100)   NULL,
            OrdenDup         INT            NOT NULL,
            CodigoRegla      VARCHAR(30)    NULL,
            MotivoRechazo    VARCHAR(500)   NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.FechaTipoCambio AS VARCHAR(40)) AS FechaRaw,
                TRY_CONVERT(DATE, TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.FechaTipoCambio AS VARCHAR(40)), ''))) AS FechaTipoCambio,
                CAST(b.CodigoMoneda AS VARCHAR(20)) AS MonedaRaw,
                UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.CodigoMoneda AS VARCHAR(20)), ''))) AS CodigoMoneda,
                CAST(b.TipoCambioCRC AS VARCHAR(40)) AS TasaRaw,
                TRY_CONVERT(
                    DECIMAL(18,4),
                    REPLACE(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.TipoCambioCRC AS VARCHAR(40)), '')), ',', '.')
                ) AS TipoCambioCRC,
                NULLIF(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Fuente AS VARCHAR(120)), '')), 100), '') AS Fuente,
                NULLIF(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Referencia AS VARCHAR(120)), '')), 100), '') AS Referencia
            FROM bronze.TipoCambio AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.FechaTipoCambio IS NULL OR LEN(l.CodigoMoneda) <> 3 THEN 1
                    ELSE ROW_NUMBER() OVER (
                        PARTITION BY l.FechaTipoCambio, l.CodigoMoneda
                        ORDER BY l.IdIngesta DESC
                    )
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgTipoCambio (
            IdIngesta, FechaRaw, FechaTipoCambio, MonedaRaw, CodigoMoneda,
            TasaRaw, TipoCambioCRC, Fuente, Referencia,
            OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.FechaRaw,
            n.FechaTipoCambio,
            n.MonedaRaw,
            n.CodigoMoneda,
            n.TasaRaw,
            n.TipoCambioCRC,
            n.Fuente,
            n.Referencia,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.FechaTipoCambio IS NULL
                        THEN 'TC_FECHA_INVALIDA'
                    WHEN LEN(n.CodigoMoneda) <> 3 OR n.CodigoMoneda LIKE '%[^A-Z]%'
                        THEN 'TC_MONEDA_INVALIDA'
                    WHEN n.TipoCambioCRC IS NULL OR n.TipoCambioCRC <= 0
                      OR (n.CodigoMoneda = 'CRC' AND n.TipoCambioCRC <> 1)
                        THEN 'TC_TASA_INVALIDA'
                    WHEN n.OrdenDup > 1
                        THEN 'TC_DUP_FECHA_MONEDA'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.FechaTipoCambio IS NULL
                        THEN 'FechaTipoCambio nula o con formato de fecha invalido'
                    WHEN LEN(n.CodigoMoneda) <> 3 OR n.CodigoMoneda LIKE '%[^A-Z]%'
                        THEN 'CodigoMoneda nulo o no cumple formato ISO de 3 letras'
                    WHEN n.TipoCambioCRC IS NULL OR n.TipoCambioCRC <= 0
                      OR (n.CodigoMoneda = 'CRC' AND n.TipoCambioCRC <> 1)
                        THEN 'TipoCambioCRC no numerico, menor o igual a cero, o inconsistente para CRC'
                    WHEN n.OrdenDup > 1
                        THEN 'Tipo de cambio duplicado para misma Fecha y Moneda (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos    = COUNT(*),
            @Rechazados   = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxIdIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgTipoCambio;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    LEFT(CONCAT(ISNULL(NULLIF(FechaRaw, ''), 'NULL'), '|', ISNULL(NULLIF(MonedaRaw, ''), 'NULL')), 100),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'Fecha=', ISNULL(FechaRaw, N'NULL'),
                           N' | Moneda=', ISNULL(MonedaRaw, N'NULL'),
                           N' | Tasa=', ISNULL(TasaRaw, N'NULL'),
                           N' | Ref=', ISNULL(Referencia, N'NULL'))
                FROM #StgTipoCambio
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.TipoCambio',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        MERGE silver.TipoCambio AS t
        USING (
            SELECT
                FechaTipoCambio,
                CAST(CodigoMoneda AS CHAR(3)) AS CodigoMoneda,
                TipoCambioCRC,
                Fuente,
                Referencia
            FROM #StgTipoCambio
            WHERE CodigoRegla IS NULL
        ) AS s
        ON  t.Fecha           = s.FechaTipoCambio
        AND t.CodigoMoneda    = s.CodigoMoneda
        WHEN MATCHED AND EXISTS (
            SELECT t.TipoCambioCRC, t.Fuente, t.Referencia
            EXCEPT
            SELECT s.TipoCambioCRC, s.Fuente, s.Referencia
        ) THEN
            UPDATE SET
                t.TipoCambioCRC = s.TipoCambioCRC,
                t.Fuente        = s.Fuente,
                t.Referencia    = s.Referencia,
                t.FechaActualizacion    = SYSDATETIME(),
                t.IdEjecucion   = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (Fecha, CodigoMoneda, TipoCambioCRC, Fuente, Referencia, FechaActualizacion, IdEjecucion)
            VALUES (s.FechaTipoCambio, s.CodigoMoneda, s.TipoCambioCRC, s.Fuente, s.Referencia, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        IF @MaxIdIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'TipoCambio',
                @UltimoId          = @MaxIdIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver TipoCambio OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion         = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = @Rechazados,
            @Estado       = 'Exitoso',
            @Mensaje      = @Mensaje;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        IF @IdEjecucion IS NOT NULL
        BEGIN
            EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        END;
        THROW;
    END CATCH;
END;
GO
