/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/03_gold/gold_dim_entidades.sql

   Proposito:
     Garantizar miembro -1 ("No definido"), resolver llaves sustitutas
     con fallback a -1 y realizar carga idempotente mediante MERGE para las
     3 dimensiones operacionales en Gold:
       5. gold.usp_Cargar_DimCliente
       6. gold.usp_Cargar_DimCuenta       (resuelve ClienteKey, SucursalKey, MonedaKey)
       7. gold.usp_Cargar_DimSaldoCuenta  (resuelve CuentaKey, MonedaKey)
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

/* =========================================================================
   5. gold.usp_Cargar_DimCliente
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimCliente
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimCliente';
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
            @Entidad            = 'DimCliente',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.Cliente
        WHERE IdCliente > 0;

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimCliente WHERE ClienteKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimCliente ON;
            INSERT INTO gold.DimCliente (
                ClienteKey, IdCliente, Identificacion, Nombre, Apellido,
                Correo, Telefono, FechaNacimiento, FechaRegistro, Estado, FechaCarga, IdEjecucion
            )
            VALUES (
                -1, -1, 'N/D', 'No definido', 'No definido',
                NULL, NULL, NULL, NULL, 'I', SYSDATETIME(), @IdEjecucion
            );
            SET IDENTITY_INSERT gold.DimCliente OFF;
        END;

        MERGE gold.DimCliente AS t
        USING (
            SELECT
                IdCliente,
                Identificacion,
                Nombre,
                Apellido,
                Correo,
                Telefono,
                FechaNacimiento,
                FechaRegistro,
                Estado
            FROM silver.Cliente
            WHERE IdCliente > 0
        ) AS s
        ON t.IdCliente = s.IdCliente
        WHEN MATCHED AND t.ClienteKey <> -1 AND EXISTS (
            SELECT t.Identificacion, t.Nombre, t.Apellido, t.Correo, t.Telefono, t.FechaNacimiento, t.FechaRegistro, t.Estado
            EXCEPT
            SELECT s.Identificacion, s.Nombre, s.Apellido, s.Correo, s.Telefono, s.FechaNacimiento, s.FechaRegistro, s.Estado
        ) THEN
            UPDATE SET
                t.Identificacion  = s.Identificacion,
                t.Nombre          = s.Nombre,
                t.Apellido        = s.Apellido,
                t.Correo          = s.Correo,
                t.Telefono        = s.Telefono,
                t.FechaNacimiento = s.FechaNacimiento,
                t.FechaRegistro   = s.FechaRegistro,
                t.Estado          = s.Estado,
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (
                IdCliente, Identificacion, Nombre, Apellido, Correo,
                Telefono, FechaNacimiento, FechaRegistro, Estado, FechaCarga, IdEjecucion
            )
            VALUES (
                s.IdCliente, s.Identificacion, s.Nombre, s.Apellido, s.Correo,
                s.Telefono, s.FechaNacimiento, s.FechaRegistro, s.Estado, SYSDATETIME(), @IdEjecucion
            )
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimCliente OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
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
        BEGIN TRY SET IDENTITY_INSERT gold.DimCliente OFF; END TRY BEGIN CATCH END CATCH;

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
   6. gold.usp_Cargar_DimCuenta
      Requiere que DimCliente, DimSucursal y DimMoneda esten cargadas
      (o contengan su miembro -1).
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimCuenta
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimCuenta';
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
            @Entidad            = 'DimCuenta',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.Cuenta
        WHERE IdCuenta > 0;

        BEGIN TRAN;

        -- Garantizar miembros -1 de las dimensiones padre antes del miembro -1 de DimCuenta
        IF NOT EXISTS (SELECT 1 FROM gold.DimCliente WHERE ClienteKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimCliente ON;
            INSERT INTO gold.DimCliente (ClienteKey, IdCliente, Identificacion, Nombre, Apellido, Estado, FechaCarga, IdEjecucion)
            VALUES (-1, -1, 'N/D', 'No definido', 'No definido', 'I', SYSDATETIME(), @IdEjecucion);
            SET IDENTITY_INSERT gold.DimCliente OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.DimSucursal WHERE SucursalKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimSucursal ON;
            INSERT INTO gold.DimSucursal (SucursalKey, CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado, FechaCarga, IdEjecucion)
            VALUES (-1, 'N/D', -1, 'No definido', 'No definido', 'No definido', 'I', SYSDATETIME(), @IdEjecucion);
            SET IDENTITY_INSERT gold.DimSucursal OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.DimMoneda WHERE MonedaKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimMoneda ON;
            INSERT INTO gold.DimMoneda (MonedaKey, IdMoneda, CodigoISO, Nombre, EsBase, FechaCarga, IdEjecucion)
            VALUES (-1, -1, 'N/D', 'No definido', 0, SYSDATETIME(), @IdEjecucion);
            SET IDENTITY_INSERT gold.DimMoneda OFF;
        END;

        IF NOT EXISTS (SELECT 1 FROM gold.DimCuenta WHERE CuentaKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimCuenta ON;
            INSERT INTO gold.DimCuenta (
                CuentaKey, IdCuenta, NumeroCuenta, ClienteKey, SucursalKey,
                MonedaKey, TipoCuenta, FechaApertura, Estado, FechaCarga, IdEjecucion
            )
            VALUES (
                -1, -1, 'N/D', -1, -1,
                -1, 'NO DEFINIDO', NULL, 'I', SYSDATETIME(), @IdEjecucion
            );
            SET IDENTITY_INSERT gold.DimCuenta OFF;
        END;

        MERGE gold.DimCuenta AS t
        USING (
            SELECT
                c.IdCuenta,
                c.NumeroCuenta,
                ISNULL(dc.ClienteKey, -1)  AS ClienteKey,
                ISNULL(ds.SucursalKey, -1) AS SucursalKey,
                ISNULL(dm.MonedaKey, -1)   AS MonedaKey,
                c.TipoCuenta,
                c.FechaApertura,
                c.Estado
            FROM silver.Cuenta AS c
            LEFT JOIN gold.DimCliente AS dc
                ON dc.IdCliente = c.IdCliente
               AND dc.ClienteKey <> -1
            LEFT JOIN gold.DimSucursal AS ds
                ON ds.CodigoSucursal = c.CodigoSucursal
               AND ds.SucursalKey <> -1
            LEFT JOIN gold.DimMoneda AS dm
                ON dm.IdMoneda = c.IdMoneda
               AND dm.MonedaKey <> -1
            WHERE c.IdCuenta > 0
        ) AS s
        ON t.IdCuenta = s.IdCuenta
        WHEN MATCHED AND t.CuentaKey <> -1 AND EXISTS (
            SELECT t.NumeroCuenta, t.ClienteKey, t.SucursalKey, t.MonedaKey, t.TipoCuenta, t.FechaApertura, t.Estado
            EXCEPT
            SELECT s.NumeroCuenta, s.ClienteKey, s.SucursalKey, s.MonedaKey, s.TipoCuenta, s.FechaApertura, s.Estado
        ) THEN
            UPDATE SET
                t.NumeroCuenta  = s.NumeroCuenta,
                t.ClienteKey    = s.ClienteKey,
                t.SucursalKey   = s.SucursalKey,
                t.MonedaKey     = s.MonedaKey,
                t.TipoCuenta    = s.TipoCuenta,
                t.FechaApertura = s.FechaApertura,
                t.Estado        = s.Estado,
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (
                IdCuenta, NumeroCuenta, ClienteKey, SucursalKey,
                MonedaKey, TipoCuenta, FechaApertura, Estado, FechaCarga, IdEjecucion
            )
            VALUES (
                s.IdCuenta, s.NumeroCuenta, s.ClienteKey, s.SucursalKey,
                s.MonedaKey, s.TipoCuenta, s.FechaApertura, s.Estado, SYSDATETIME(), @IdEjecucion
            )
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimCuenta OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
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
        BEGIN TRY SET IDENTITY_INSERT gold.DimCliente  OFF; END TRY BEGIN CATCH END CATCH;
        BEGIN TRY SET IDENTITY_INSERT gold.DimSucursal OFF; END TRY BEGIN CATCH END CATCH;
        BEGIN TRY SET IDENTITY_INSERT gold.DimMoneda   OFF; END TRY BEGIN CATCH END CATCH;
        BEGIN TRY SET IDENTITY_INSERT gold.DimCuenta   OFF; END TRY BEGIN CATCH END CATCH;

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
   7. gold.usp_Cargar_DimSaldoCuenta
      Requiere que DimCuenta y DimMoneda esten cargadas.
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_DimSaldoCuenta
    @IdEjecucionMaestra INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso VARCHAR(120) = 'gold.usp_Cargar_DimSaldoCuenta';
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
            @Entidad            = 'DimSaldoCuenta',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        SELECT @Extraidos = COUNT(*)
        FROM silver.SaldoInicialCuenta
        WHERE IdSaldoInicial > 0;

        BEGIN TRAN;

        -- Garantizar miembro -1 ("No definido")
        IF NOT EXISTS (SELECT 1 FROM gold.DimSaldoCuenta WHERE SaldoCuentaKey = -1)
        BEGIN
            SET IDENTITY_INSERT gold.DimSaldoCuenta ON;
            INSERT INTO gold.DimSaldoCuenta (
                SaldoCuentaKey, IdSaldoInicial, CuentaKey,
                FechaSaldoInicial, SaldoInicial, MonedaKey, FechaCarga, IdEjecucion
            )
            VALUES (
                -1, -1, -1,
                '1900-01-01', 0.00, -1, SYSDATETIME(), @IdEjecucion
            );
            SET IDENTITY_INSERT gold.DimSaldoCuenta OFF;
        END;

        MERGE gold.DimSaldoCuenta AS t
        USING (
            SELECT
                si.IdSaldoInicial,
                ISNULL(dcta.CuentaKey, -1) AS CuentaKey,
                si.FechaSaldoInicial,
                si.SaldoInicial,
                ISNULL(dm.MonedaKey, -1)   AS MonedaKey
            FROM silver.SaldoInicialCuenta AS si
            LEFT JOIN gold.DimCuenta AS dcta
                ON dcta.IdCuenta = si.IdCuenta
               AND dcta.CuentaKey <> -1
            LEFT JOIN gold.DimMoneda AS dm
                ON dm.IdMoneda = si.IdMoneda
               AND dm.MonedaKey <> -1
            WHERE si.IdSaldoInicial > 0
        ) AS s
        ON t.IdSaldoInicial = s.IdSaldoInicial
        WHEN MATCHED AND t.SaldoCuentaKey <> -1 AND EXISTS (
            SELECT t.CuentaKey, t.FechaSaldoInicial, t.SaldoInicial, t.MonedaKey
            EXCEPT
            SELECT s.CuentaKey, s.FechaSaldoInicial, s.SaldoInicial, s.MonedaKey
        ) THEN
            UPDATE SET
                t.CuentaKey         = s.CuentaKey,
                t.FechaSaldoInicial = s.FechaSaldoInicial,
                t.SaldoInicial      = s.SaldoInicial,
                t.MonedaKey         = s.MonedaKey,
                t.FechaActualizacion = SYSDATETIME(),
                t.IdEjecucion        = @IdEjecucion
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (
                IdSaldoInicial, CuentaKey, FechaSaldoInicial,
                SaldoInicial, MonedaKey, FechaCarga, IdEjecucion
            )
            VALUES (
                s.IdSaldoInicial, s.CuentaKey, s.FechaSaldoInicial,
                s.SaldoInicial, s.MonedaKey, SYSDATETIME(), @IdEjecucion
            )
            OUTPUT $action INTO @Acciones (Accion);

        SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Gold DimSaldoCuenta OK: ', @Extraidos, ' leidos de Silver, ', @Cargados, ' aplicados.');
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
        BEGIN TRY SET IDENTITY_INSERT gold.DimSaldoCuenta OFF; END TRY BEGIN CATCH END CATCH;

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
