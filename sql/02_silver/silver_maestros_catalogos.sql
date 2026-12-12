/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/02_silver/silver_maestros_catalogos.sql

   Proposito:
     Limpieza, homologacion de textos/codigos, deduplicacion, validacion
     de reglas de negocio (envio de rechazos a ctl.Errores sin duplicados)
     y carga idempotente (MERGE) hacia Silver para catalogos:
       1. silver.usp_Cargar_Moneda          (bronze.Moneda -> silver.Moneda)
       2. silver.usp_Cargar_Sucursal        (bronze.Sucursal -> silver.Sucursal)
       3. silver.usp_Cargar_TipoTransaccion (bronze.TipoTransaccion -> silver.TipoTransaccion)
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

/* =========================================================================
   1. silver.usp_Cargar_Moneda
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_Moneda
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'silver.usp_Cargar_Moneda';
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
            @Entidad            = 'Moneda',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        -- Incremental por IdIngesta: Bronze guarda un snapshot completo por corrida
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'silver',
            @Entidad  = 'Moneda',
            @UltimoId = @UltimoIdIngesta OUTPUT;

        SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.Moneda;
        -- Si Bronze fue truncado y recargado desde 1, procesar desde 0
        IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
            SET @UltimoIdIngesta = 0;

        CREATE TABLE #StgMoneda (
            IdIngesta     BIGINT       NOT NULL,
            IdMonedaRaw   VARCHAR(30)  NULL,
            IdMoneda      INT          NULL,
            CodigoISORaw  VARCHAR(20)  NULL,
            CodigoISO     VARCHAR(10)  NULL,
            NombreRaw     VARCHAR(100) NULL,
            Nombre        VARCHAR(40)  NULL,
            EsBase        BIT          NOT NULL,
            OrdenDup      INT          NOT NULL,
            CodigoRegla   VARCHAR(30)  NULL,
            MotivoRechazo VARCHAR(500) NULL
        );

        -- Limpieza y homologacion inicial desde Bronze
        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdMoneda AS VARCHAR(30)) AS IdMonedaRaw,
                TRY_CONVERT(INT, b.IdMoneda) AS IdMoneda,
                CAST(b.CodigoISO AS VARCHAR(20)) AS CodigoISORaw,
                UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.CodigoISO AS VARCHAR(20)), ''))) AS CodigoISO,
                CAST(b.Nombre AS VARCHAR(100)) AS NombreRaw,
                LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Nombre AS VARCHAR(100)), '')), 40) AS Nombre,
                ISNULL(
                    TRY_CONVERT(BIT, b.EsBase),
                    CASE WHEN UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.CodigoISO AS VARCHAR(20)), ''))) = 'CRC'
                         THEN 1 ELSE 0 END
                ) AS EsBase
            FROM bronze.Moneda AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.IdMoneda IS NULL OR l.IdMoneda <= 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.IdMoneda ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgMoneda (
            IdIngesta, IdMonedaRaw, IdMoneda, CodigoISORaw, CodigoISO,
            NombreRaw, Nombre, EsBase, OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdMonedaRaw,
            n.IdMoneda,
            n.CodigoISORaw,
            n.CodigoISO,
            n.NombreRaw,
            n.Nombre,
            n.EsBase,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'MON_ID_INVALIDO'
                    WHEN LEN(n.CodigoISO) <> 3 OR n.CodigoISO LIKE '%[^A-Z]%'
                        THEN 'MON_ISO_INVALIDO'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'MON_NOMBRE_VACIO'
                    WHEN (n.CodigoISO = 'CRC' AND n.EsBase <> 1)
                      OR (n.CodigoISO <> 'CRC' AND n.EsBase = 1)
                        THEN 'MON_BASE_INCONSISTENTE'
                    WHEN n.OrdenDup > 1
                        THEN 'MON_DUP_ID'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'IdMoneda nulo o invalido'
                    WHEN LEN(n.CodigoISO) <> 3 OR n.CodigoISO LIKE '%[^A-Z]%'
                        THEN 'CodigoISO debe tener 3 caracteres alfabeticos'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'Nombre de moneda vacio'
                    WHEN (n.CodigoISO = 'CRC' AND n.EsBase <> 1)
                      OR (n.CodigoISO <> 'CRC' AND n.EsBase = 1)
                        THEN 'Inconsistencia en moneda base (solo CRC debe tener EsBase = 1)'
                    WHEN n.OrdenDup > 1
                        THEN 'Registro duplicado por IdMoneda en Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos    = COUNT(*),
            @Rechazados   = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxIdIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgMoneda;

        BEGIN TRAN;

        -- Registrar rechazos en ctl.Errores mediante el SP oficial sin duplicados
        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    ISNULL(NULLIF(IdMonedaRaw, ''), CONCAT('IdIngesta:', IdIngesta)),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'IdMoneda=', ISNULL(IdMonedaRaw, N'NULL'),
                           N' | CodigoISO=', ISNULL(CodigoISORaw, N'NULL'),
                           N' | Nombre=', ISNULL(NombreRaw, N'NULL'),
                           N' | EsBase=', CAST(EsBase AS NVARCHAR(5)))
                FROM #StgMoneda
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.Moneda',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        -- Carga idempotente (MERGE solo inserta nuevos o actualiza si hubo cambio real)
        MERGE silver.Moneda AS t
        USING (
            SELECT
                IdMoneda,
                CAST(CodigoISO AS CHAR(3)) AS CodigoISO,
                Nombre,
                EsBase
            FROM #StgMoneda
            WHERE CodigoRegla IS NULL
        ) AS s
        ON t.IdMoneda = s.IdMoneda
        WHEN MATCHED AND EXISTS (
            SELECT t.CodigoISO, t.Nombre, t.EsBase
            EXCEPT
            SELECT s.CodigoISO, s.Nombre, s.EsBase
        ) THEN
            UPDATE SET
                t.CodigoISO   = s.CodigoISO,
                t.Nombre      = s.Nombre,
                t.EsBase      = s.EsBase,
                t.FechaActualizacion  = SYSDATETIME(),
                t.IdEjecucion = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (IdMoneda, CodigoISO, Nombre, EsBase, FechaActualizacion, IdEjecucion)
            VALUES (s.IdMoneda, s.CodigoISO, s.Nombre, s.EsBase, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        IF @MaxIdIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'Moneda',
                @UltimoId          = @MaxIdIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver Moneda OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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

/* =========================================================================
   2. silver.usp_Cargar_Sucursal
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_Sucursal
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'silver.usp_Cargar_Sucursal';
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
            @Entidad            = 'Sucursal',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        -- Incremental por IdIngesta: Bronze guarda un snapshot completo por corrida
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'silver',
            @Entidad  = 'Sucursal',
            @UltimoId = @UltimoIdIngesta OUTPUT;

        SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.Sucursal;
        -- Si Bronze fue truncado y recargado desde 1, procesar desde 0
        IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
            SET @UltimoIdIngesta = 0;

        CREATE TABLE #StgSucursal (
            IdIngesta       BIGINT       NOT NULL,
            IdSucursalRaw   VARCHAR(30)  NULL,
            IdSucursal      INT          NULL,
            CodigoRaw       VARCHAR(30)  NULL,
            CodigoSucursal  VARCHAR(10)  NULL,
            NombreRaw       VARCHAR(200) NULL,
            Nombre          VARCHAR(150) NULL,
            Provincia       VARCHAR(100) NOT NULL,
            Canton          VARCHAR(100) NOT NULL,
            EstadoRaw       VARCHAR(20)  NULL,
            Estado          VARCHAR(2)   NULL,
            OrdenDup        INT          NOT NULL,
            CodigoRegla     VARCHAR(30)  NULL,
            MotivoRechazo   VARCHAR(500) NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdSucursal AS VARCHAR(30)) AS IdSucursalRaw,
                -- Soporta enteros y cadenas decimales provenientes de Excel (ej. "1.0")
                TRY_CONVERT(INT, TRY_CONVERT(DECIMAL(10,2), TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.IdSucursal AS VARCHAR(30)), '')))) AS IdSucursal,
                CAST(b.CodigoSucursal AS VARCHAR(30)) AS CodigoRaw,
                LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.CodigoSucursal AS VARCHAR(30)), ''))), 10) AS CodigoSucursal,
                CAST(b.Nombre AS VARCHAR(200)) AS NombreRaw,
                LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Nombre AS VARCHAR(200)), '')), 150) AS Nombre,
                CASE
                    WHEN LEN(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Provincia AS VARCHAR(120)), ''))) = 0
                        THEN 'No especificada'
                    ELSE LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM CAST(b.Provincia AS VARCHAR(120))), 100)
                END AS Provincia,
                CASE
                    WHEN LEN(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Canton AS VARCHAR(120)), ''))) = 0
                        THEN 'No especificado'
                    ELSE LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM CAST(b.Canton AS VARCHAR(120))), 100)
                END AS Canton,
                CAST(b.Estado AS VARCHAR(20)) AS EstadoRaw,
                CASE
                    WHEN UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(20)), ''))) IN ('A', 'ACTIVO', 'ACTIVA', '1')
                        THEN 'A'
                    WHEN UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(20)), ''))) IN ('I', 'INACTIVO', 'INACTIVA', '0')
                        THEN 'I'
                    ELSE ''
                END AS Estado
            FROM bronze.Sucursal AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN LEN(l.CodigoSucursal) = 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.CodigoSucursal ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgSucursal (
            IdIngesta, IdSucursalRaw, IdSucursal, CodigoRaw, CodigoSucursal,
            NombreRaw, Nombre, Provincia, Canton, EstadoRaw, Estado,
            OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdSucursalRaw,
            n.IdSucursal,
            n.CodigoRaw,
            n.CodigoSucursal,
            n.NombreRaw,
            n.Nombre,
            n.Provincia,
            n.Canton,
            n.EstadoRaw,
            n.Estado,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdSucursal IS NULL OR n.IdSucursal <= 0
                        THEN 'SUC_ID_INVALIDO'
                    WHEN LEN(n.CodigoSucursal) = 0
                        THEN 'SUC_CODIGO_VACIO'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'SUC_NOMBRE_VACIO'
                    WHEN n.Estado NOT IN ('A', 'I')
                        THEN 'SUC_ESTADO_INVALIDO'
                    WHEN n.OrdenDup > 1
                        THEN 'SUC_DUP_CODIGO'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdSucursal IS NULL OR n.IdSucursal <= 0
                        THEN 'IdSucursal no numerico o invalido'
                    WHEN LEN(n.CodigoSucursal) = 0
                        THEN 'CodigoSucursal vacio'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'Nombre de sucursal vacio'
                    WHEN n.Estado NOT IN ('A', 'I')
                        THEN 'Estado de sucursal no homologable a A/I'
                    WHEN n.OrdenDup > 1
                        THEN 'CodigoSucursal duplicado en Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos    = COUNT(*),
            @Rechazados   = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxIdIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgSucursal;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    CASE
                        WHEN LEN(CodigoSucursal) > 0 THEN CodigoSucursal
                        WHEN IdSucursal IS NOT NULL THEN CAST(IdSucursal AS VARCHAR(20))
                        ELSE CONCAT('IdIngesta:', IdIngesta)
                    END,
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'IdSucursal=', ISNULL(IdSucursalRaw, N'NULL'),
                           N' | Codigo=', ISNULL(CodigoRaw, N'NULL'),
                           N' | Nombre=', ISNULL(NombreRaw, N'NULL'),
                           N' | Estado=', ISNULL(EstadoRaw, N'NULL'))
                FROM #StgSucursal
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.Sucursal',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        MERGE silver.Sucursal AS t
        USING (
            SELECT
                CodigoSucursal,
                IdSucursal,
                Nombre,
                Provincia,
                Canton,
                CAST(Estado AS CHAR(1)) AS Estado
            FROM #StgSucursal
            WHERE CodigoRegla IS NULL
        ) AS s
        ON t.CodigoSucursal = s.CodigoSucursal
        WHEN MATCHED AND EXISTS (
            SELECT t.IdSucursal, t.Nombre, t.Provincia, t.Canton, t.Estado
            EXCEPT
            SELECT s.IdSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado
        ) THEN
            UPDATE SET
                t.IdSucursal  = s.IdSucursal,
                t.Nombre      = s.Nombre,
                t.Provincia   = s.Provincia,
                t.Canton      = s.Canton,
                t.Estado      = s.Estado,
                t.FechaActualizacion  = SYSDATETIME(),
                t.IdEjecucion = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado, FechaActualizacion, IdEjecucion)
            VALUES (s.CodigoSucursal, s.IdSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        IF @MaxIdIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'Sucursal',
                @UltimoId          = @MaxIdIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver Sucursal OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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

/* =========================================================================
   3. silver.usp_Cargar_TipoTransaccion
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_TipoTransaccion
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'silver.usp_Cargar_TipoTransaccion';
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
            @Entidad            = 'TipoTransaccion',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        -- Incremental por IdIngesta: Bronze guarda un snapshot completo por corrida
        EXEC ctl.usp_Watermark_Obtener
            @Capa     = 'silver',
            @Entidad  = 'TipoTransaccion',
            @UltimoId = @UltimoIdIngesta OUTPUT;

        SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.TipoTransaccion;
        -- Si Bronze fue truncado y recargado desde 1, procesar desde 0
        IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
            SET @UltimoIdIngesta = 0;

        CREATE TABLE #StgTipoTransaccion (
            IdIngesta          BIGINT       NOT NULL,
            IdTipoRaw          VARCHAR(30)  NULL,
            IdTipoTransaccion  INT          NULL,
            CodigoRaw          VARCHAR(40)  NULL,
            Codigo             VARCHAR(20)  NULL,
            NombreRaw          VARCHAR(100) NULL,
            Nombre             VARCHAR(50)  NULL,
            RequiereDestino    BIT          NOT NULL,
            NatOrigenRaw       VARCHAR(10)  NULL,
            NaturalezaOrigen   CHAR(1)      NULL,
            NatDestinoRaw      VARCHAR(10)  NULL,
            NaturalezaDestino  CHAR(1)      NULL,
            OrdenDup           INT          NOT NULL,
            CodigoRegla        VARCHAR(30)  NULL,
            MotivoRechazo      VARCHAR(500) NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdTipoTransaccion AS VARCHAR(30)) AS IdTipoRaw,
                TRY_CONVERT(INT, b.IdTipoTransaccion) AS IdTipoTransaccion,
                CAST(b.Codigo AS VARCHAR(40)) AS CodigoRaw,
                LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Codigo AS VARCHAR(40)), ''))), 20) AS Codigo,
                CAST(b.Nombre AS VARCHAR(100)) AS NombreRaw,
                LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Nombre AS VARCHAR(100)), '')), 50) AS Nombre,
                ISNULL(TRY_CONVERT(BIT, b.RequiereDestino), 0) AS RequiereDestino,
                CAST(b.NaturalezaOrigen AS VARCHAR(10)) AS NatOrigenRaw,
                CAST(NULLIF(LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.NaturalezaOrigen AS VARCHAR(10)), ''))), 1), '') AS CHAR(1)) AS NaturalezaOrigen,
                CAST(b.NaturalezaDestino AS VARCHAR(10)) AS NatDestinoRaw,
                CASE
                    WHEN ISNULL(TRY_CONVERT(BIT, b.RequiereDestino), 0) = 0 THEN NULL
                    ELSE CAST(NULLIF(LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.NaturalezaDestino AS VARCHAR(10)), ''))), 1), '') AS CHAR(1))
                END AS NaturalezaDestino
            FROM bronze.TipoTransaccion AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.IdTipoTransaccion IS NULL OR l.IdTipoTransaccion <= 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.IdTipoTransaccion ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgTipoTransaccion (
            IdIngesta, IdTipoRaw, IdTipoTransaccion, CodigoRaw, Codigo,
            NombreRaw, Nombre, RequiereDestino, NatOrigenRaw, NaturalezaOrigen,
            NatDestinoRaw, NaturalezaDestino, OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdTipoRaw,
            n.IdTipoTransaccion,
            n.CodigoRaw,
            n.Codigo,
            n.NombreRaw,
            n.Nombre,
            n.RequiereDestino,
            n.NatOrigenRaw,
            n.NaturalezaOrigen,
            n.NatDestinoRaw,
            n.NaturalezaDestino,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdTipoTransaccion IS NULL OR n.IdTipoTransaccion <= 0
                        THEN 'TTR_ID_INVALIDO'
                    WHEN LEN(n.Codigo) = 0
                        THEN 'TTR_CODIGO_VACIO'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'TTR_NOMBRE_VACIO'
                    WHEN n.NaturalezaOrigen IS NULL OR n.NaturalezaOrigen NOT IN ('D', 'C')
                        THEN 'TTR_NAT_ORIGEN_INV'
                    WHEN n.RequiereDestino = 1 AND (n.NaturalezaDestino IS NULL OR n.NaturalezaDestino NOT IN ('D', 'C'))
                        THEN 'TTR_NAT_DESTINO_INV'
                    WHEN n.OrdenDup > 1
                        THEN 'TTR_DUP_ID'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdTipoTransaccion IS NULL OR n.IdTipoTransaccion <= 0
                        THEN 'IdTipoTransaccion nulo o menor o igual a cero'
                    WHEN LEN(n.Codigo) = 0
                        THEN 'Codigo de TipoTransaccion vacio'
                    WHEN LEN(n.Nombre) = 0
                        THEN 'Nombre de TipoTransaccion vacio'
                    WHEN n.NaturalezaOrigen IS NULL OR n.NaturalezaOrigen NOT IN ('D', 'C')
                        THEN 'NaturalezaOrigen invalida (debe ser D o C)'
                    WHEN n.RequiereDestino = 1 AND (n.NaturalezaDestino IS NULL OR n.NaturalezaDestino NOT IN ('D', 'C'))
                        THEN 'TipoTransaccion con RequiereDestino=1 exige NaturalezaDestino valida (D o C)'
                    WHEN n.OrdenDup > 1
                        THEN 'IdTipoTransaccion duplicado en Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos    = COUNT(*),
            @Rechazados   = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxIdIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgTipoTransaccion;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    ISNULL(NULLIF(IdTipoRaw, ''), CONCAT('IdIngesta:', IdIngesta)),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'Codigo=', ISNULL(CodigoRaw, N'NULL'),
                           N' | Nombre=', ISNULL(NombreRaw, N'NULL'),
                           N' | NatOrigen=', ISNULL(NatOrigenRaw, N'NULL'),
                           N' | NatDestino=', ISNULL(NatDestinoRaw, N'NULL'))
                FROM #StgTipoTransaccion
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.TipoTransaccion',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        MERGE silver.TipoTransaccion AS t
        USING (
            SELECT
                IdTipoTransaccion,
                Codigo,
                Nombre,
                RequiereDestino,
                NaturalezaOrigen,
                NaturalezaDestino
            FROM #StgTipoTransaccion
            WHERE CodigoRegla IS NULL
        ) AS s
        ON t.IdTipoTransaccion = s.IdTipoTransaccion
        WHEN MATCHED AND EXISTS (
            SELECT t.Codigo, t.Nombre, t.RequiereDestino, t.NaturalezaOrigen, t.NaturalezaDestino
            EXCEPT
            SELECT s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino
        ) THEN
            UPDATE SET
                t.Codigo            = s.Codigo,
                t.Nombre            = s.Nombre,
                t.RequiereDestino   = s.RequiereDestino,
                t.NaturalezaOrigen  = s.NaturalezaOrigen,
                t.NaturalezaDestino = s.NaturalezaDestino,
                t.FechaActualizacion        = SYSDATETIME(),
                t.IdEjecucion       = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino, FechaActualizacion, IdEjecucion)
            VALUES (s.IdTipoTransaccion, s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        IF @MaxIdIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'TipoTransaccion',
                @UltimoId          = @MaxIdIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver TipoTransaccion OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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
