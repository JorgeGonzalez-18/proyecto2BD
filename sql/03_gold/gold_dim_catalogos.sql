/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/03_gold/gold_dim_catalogos.sql

   Proposito:
     Garantizar miembro -1 ("No definido") y realizar carga idempotente
     mediante MERGE (con deteccion de cambios reales via EXCEPT) para las
     4 dimensiones de calendario y catalogos en Gold:
       1. gold.usp_Cargar_DimFecha
       2. gold.usp_Cargar_DimMoneda
       3. gold.usp_Cargar_DimSucursal
       4. gold.usp_Cargar_DimTipoTransaccion
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

/* =========================================================================
   1. gold.usp_Cargar_DimFecha
      Genera el calendario 2020-01-01 a 2027-12-31 (2,922 dias) + miembro -1
      de forma determinista e independiente de @@DATEFIRST / LANGUAGE.
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimFecha
    @IdEjecucionMaestra INT  = NULL,
    @FechaInicio        DATE = '2020-01-01',
    @FechaFin           DATE = '2027-12-31'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimFecha';
    DECLARE @IdEjecucion   INT          = NULL;
    DECLARE @Extraidos     INT          = 0;
    DECLARE @Cargados      INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Mensaje       VARCHAR(500) = NULL;

    BEGIN TRY
        IF @FechaInicio IS NULL OR @FechaFin IS NULL OR @FechaFin < @FechaInicio
            THROW 50301, 'Rango de fechas invalido para gold.usp_Cargar_DimFecha.', 1;

        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'gold',
            @Proceso            = @NombreProceso,
            @Entidad            = 'DimFecha',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SET @Extraidos = DATEDIFF(DAY, @FechaInicio, @FechaFin) + 1;

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimFecha WHERE FechaKey = -1)
        BEGIN
            INSERT INTO gold.DimFecha (
                FechaKey, Fecha, Anio, Trimestre, Mes,
                NombreMes, Periodo, Dia, DiaSemana, NombreDia, EsFinDeSemana, EsFinDeMes
            )
            VALUES (
                -1, '1900-01-01', 1900, 1, 1,
                'No definido', 190001, 1, 1, 'No definido', 0, 0
            );
        END;

        ;WITH N0 AS (SELECT 1 AS c UNION ALL SELECT 1),
        N1 AS (SELECT 1 AS c FROM N0 AS a CROSS JOIN N0 AS b),
        N2 AS (SELECT 1 AS c FROM N1 AS a CROSS JOIN N1 AS b),
        N3 AS (SELECT 1 AS c FROM N2 AS a CROSS JOIN N2 AS b),
        N4 AS (SELECT 1 AS c FROM N3 AS a CROSS JOIN N3 AS b),
        Nums AS (
            SELECT TOP (@Extraidos)
                ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n
            FROM N4
        ),
        Fechas AS (
            SELECT DATEADD(DAY, n, @FechaInicio) AS Fecha
            FROM Nums
        ),
        Calendario AS (
            SELECT
                CAST(CONVERT(CHAR(8), Fecha, 112) AS INT) AS FechaKey,
                Fecha,
                CAST(YEAR(Fecha) AS SMALLINT) AS Anio,
                CAST(DATEPART(QUARTER, Fecha) AS TINYINT) AS Trimestre,
                CAST(MONTH(Fecha) AS TINYINT) AS Mes,
                CAST(
                    CASE MONTH(Fecha)
                        WHEN 1  THEN 'Enero'
                        WHEN 2  THEN 'Febrero'
                        WHEN 3  THEN 'Marzo'
                        WHEN 4  THEN 'Abril'
                        WHEN 5  THEN 'Mayo'
                        WHEN 6  THEN 'Junio'
                        WHEN 7  THEN 'Julio'
                        WHEN 8  THEN 'Agosto'
                        WHEN 9  THEN 'Septiembre'
                        WHEN 10 THEN 'Octubre'
                        WHEN 11 THEN 'Noviembre'
                        WHEN 12 THEN 'Diciembre'
                    END AS VARCHAR(15)
                ) AS NombreMes,
                CAST(YEAR(Fecha) * 100 + MONTH(Fecha) AS INT) AS Periodo,
                CAST(DAY(Fecha) AS TINYINT) AS Dia,
                CAST(((DATEPART(WEEKDAY, Fecha) + @@DATEFIRST - 2) % 7) + 1 AS TINYINT) AS DiaSemana,
                CAST(
                    CASE ((DATEPART(WEEKDAY, Fecha) + @@DATEFIRST - 2) % 7) + 1
                        WHEN 1 THEN 'Lunes'
                        WHEN 2 THEN 'Martes'
                        WHEN 3 THEN 'Miercoles'
                        WHEN 4 THEN 'Jueves'
                        WHEN 5 THEN 'Viernes'
                        WHEN 6 THEN 'Sabado'
                        WHEN 7 THEN 'Domingo'
                    END AS VARCHAR(15)
                ) AS NombreDia,
                CAST(CASE WHEN ((DATEPART(WEEKDAY, Fecha) + @@DATEFIRST - 2) % 7) + 1 IN (6, 7) THEN 1 ELSE 0 END AS BIT) AS EsFinDeSemana,
                CAST(CASE WHEN Fecha = EOMONTH(Fecha) THEN 1 ELSE 0 END AS BIT) AS EsFinDeMes
            FROM Fechas
        )
        MERGE gold.DimFecha AS t
        USING Calendario AS s
        ON t.FechaKey = s.FechaKey
        WHEN MATCHED AND t.FechaKey <> -1 AND EXISTS (
            SELECT t.Fecha, t.Anio, t.Trimestre, t.Mes, t.NombreMes, t.Periodo, t.Dia, t.DiaSemana, t.NombreDia, t.EsFinDeSemana, t.EsFinDeMes
            EXCEPT
            SELECT s.Fecha, s.Anio, s.Trimestre, s.Mes, s.NombreMes, s.Periodo, s.Dia, s.DiaSemana, s.NombreDia, s.EsFinDeSemana, s.EsFinDeMes
        ) THEN
            UPDATE SET
                t.Fecha      = s.Fecha,
                t.Anio       = s.Anio,
                t.Trimestre  = s.Trimestre,
                t.Mes        = s.Mes,
                t.NombreMes  = s.NombreMes,
                t.Periodo    = s.Periodo,
                t.Dia        = s.Dia,
                t.DiaSemana  = s.DiaSemana,
                t.NombreDia  = s.NombreDia,
                t.EsFinDeSemana = s.EsFinDeSemana,
                t.EsFinDeMes = s.EsFinDeMes
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (
                FechaKey, Fecha, Anio, Trimestre, Mes,
                NombreMes, Periodo, Dia, DiaSemana, NombreDia, EsFinDeSemana, EsFinDeMes
            )
            VALUES (
                s.FechaKey, s.Fecha, s.Anio, s.Trimestre, s.Mes,
                s.NombreMes, s.Periodo, s.Dia, s.DiaSemana, s.NombreDia, s.EsFinDeSemana, s.EsFinDeMes
            )
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimFecha OK: ', @Extraidos, ' fechas evaluadas, ', @Cargados, ' aplicadas.');
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion         = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = 0,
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
   2. gold.usp_Cargar_DimMoneda
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimMoneda
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimMoneda';
    DECLARE @IdEjecucion   INT          = NULL;
    DECLARE @Extraidos     INT          = 0;
    DECLARE @Cargados      INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Mensaje       VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'gold',
            @Proceso            = @NombreProceso,
            @Entidad            = 'DimMoneda',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.Moneda
        WHERE IdMoneda > 0;

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimMoneda WHERE MonedaKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimMoneda ON;
            INSERT INTO gold.DimMoneda (MonedaKey, IdMoneda, CodigoISO, Nombre, EsBase, FechaCarga, IdEjecucion)
            VALUES (-1, -1, 'N/D', 'No definido', 0, SYSDATETIME(), @IdEjecucion);
            SET IDENTITY_INSERT gold.DimMoneda OFF;
        END;

        MERGE gold.DimMoneda AS t
        USING (
            SELECT IdMoneda, CodigoISO, Nombre, EsBase
            FROM silver.Moneda
            WHERE IdMoneda > 0
        ) AS s
        ON t.IdMoneda = s.IdMoneda
        WHEN MATCHED AND t.MonedaKey <> -1 AND EXISTS (
            SELECT t.CodigoISO, t.Nombre, t.EsBase
            EXCEPT
            SELECT s.CodigoISO, s.Nombre, s.EsBase
        ) THEN
            UPDATE SET
                t.CodigoISO  = s.CodigoISO,
                t.Nombre     = s.Nombre,
                t.EsBase     = s.EsBase,
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (IdMoneda, CodigoISO, Nombre, EsBase, FechaCarga, IdEjecucion)
            VALUES (s.IdMoneda, s.CodigoISO, s.Nombre, s.EsBase, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimMoneda OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion         = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = 0,
            @Estado       = 'Exitoso',
            @Mensaje      = @Mensaje;
    END TRY
    BEGIN CATCH
        IF OBJECTPROPERTY(OBJECT_ID(N'gold.DimMoneda'), 'TableHasIdentity') = 1
        BEGIN
            BEGIN TRY SET IDENTITY_INSERT gold.DimMoneda OFF; END TRY BEGIN CATCH END CATCH;
        END;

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
   3. gold.usp_Cargar_DimSucursal
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimSucursal
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimSucursal';
    DECLARE @IdEjecucion   INT          = NULL;
    DECLARE @Extraidos     INT          = 0;
    DECLARE @Cargados      INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Mensaje       VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'gold',
            @Proceso            = @NombreProceso,
            @Entidad            = 'DimSucursal',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.Sucursal
        WHERE CodigoSucursal <> 'N/D';

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimSucursal WHERE SucursalKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimSucursal ON;
            INSERT INTO gold.DimSucursal (
                SucursalKey, CodigoSucursal, IdSucursal, Nombre,
                Provincia, Canton, Estado, FechaCarga, IdEjecucion
            )
            VALUES (
                -1, 'N/D', -1, 'No definido',
                'No definido', 'No definido', 'I', SYSDATETIME(), @IdEjecucion
            );
            SET IDENTITY_INSERT gold.DimSucursal OFF;
        END;

        MERGE gold.DimSucursal AS t
        USING (
            SELECT CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado
            FROM silver.Sucursal
            WHERE CodigoSucursal <> 'N/D'
        ) AS s
        ON t.CodigoSucursal = s.CodigoSucursal
        WHEN MATCHED AND t.SucursalKey <> -1 AND EXISTS (
            SELECT t.IdSucursal, t.Nombre, t.Provincia, t.Canton, t.Estado
            EXCEPT
            SELECT s.IdSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado
        ) THEN
            UPDATE SET
                t.IdSucursal = s.IdSucursal,
                t.Nombre     = s.Nombre,
                t.Provincia  = s.Provincia,
                t.Canton     = s.Canton,
                t.Estado     = s.Estado,
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado, FechaCarga, IdEjecucion)
            VALUES (s.CodigoSucursal, s.IdSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado, SYSDATETIME(), @IdEjecucion)
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimSucursal OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion         = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = 0,
            @Estado       = 'Exitoso',
            @Mensaje      = @Mensaje;
    END TRY
    BEGIN CATCH
        BEGIN TRY SET IDENTITY_INSERT gold.DimSucursal OFF; END TRY BEGIN CATCH END CATCH;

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
   4. gold.usp_Cargar_DimTipoTransaccion
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimTipoTransaccion
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimTipoTransaccion';
    DECLARE @IdEjecucion   INT          = NULL;
    DECLARE @Extraidos     INT          = 0;
    DECLARE @Cargados      INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Mensaje       VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'gold',
            @Proceso            = @NombreProceso,
            @Entidad            = 'DimTipoTransaccion',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.TipoTransaccion
        WHERE IdTipoTransaccion > 0;

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimTipoTransaccion WHERE TipoTransaccionKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimTipoTransaccion ON;
            INSERT INTO gold.DimTipoTransaccion (
                TipoTransaccionKey, IdTipoTransaccion, Codigo, Nombre,
                RequiereDestino, NaturalezaOrigen, NaturalezaDestino, FechaCarga, IdEjecucion
            )
            VALUES (
                -1, -1, 'N/D', 'No definido',
                0, NULL, NULL, SYSDATETIME(), @IdEjecucion
            );
            SET IDENTITY_INSERT gold.DimTipoTransaccion OFF;
        END;

        MERGE gold.DimTipoTransaccion AS t
        USING (
            SELECT
                IdTipoTransaccion,
                Codigo,
                Nombre,
                RequiereDestino,
                NaturalezaOrigen,
                NaturalezaDestino
            FROM silver.TipoTransaccion
            WHERE IdTipoTransaccion > 0
        ) AS s
        ON t.IdTipoTransaccion = s.IdTipoTransaccion
        WHEN MATCHED AND t.TipoTransaccionKey <> -1 AND EXISTS (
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
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (
                IdTipoTransaccion, Codigo, Nombre, RequiereDestino,
                NaturalezaOrigen, NaturalezaDestino, FechaCarga, IdEjecucion
            )
            VALUES (
                s.IdTipoTransaccion, s.Codigo, s.Nombre, s.RequiereDestino,
                s.NaturalezaOrigen, s.NaturalezaDestino, SYSDATETIME(), @IdEjecucion
            )
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimTipoTransaccion OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion         = @IdEjecucion,
            @Extraidos    = @Extraidos,
            @Insertados   = @Insertados,
            @Actualizados = @Actualizados,
            @Rechazados   = 0,
            @Estado       = 'Exitoso',
            @Mensaje      = @Mensaje;
    END TRY
    BEGIN CATCH
        BEGIN TRY SET IDENTITY_INSERT gold.DimTipoTransaccion OFF; END TRY BEGIN CATCH END CATCH;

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
