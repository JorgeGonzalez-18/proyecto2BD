/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/02_silver/silver_maestros_entidades.sql

   Proposito:
     Lectura incremental por IdIngesta (ctl.Watermark Capa='silver'),
     limpieza, homologacion, deduplicacion, validaciones de negocio con
     registro de rechazos en ctl.Errores y carga idempotente (MERGE) hacia:
       1. silver.usp_Cargar_Cliente            (bronze.Cliente -> silver.Cliente)
       2. silver.usp_Cargar_Cuenta             (bronze.Cuenta -> silver.Cuenta)
       3. silver.usp_Cargar_SaldoInicialCuenta (bronze.SaldoInicialCuenta -> silver.SaldoInicialCuenta)
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

/* =========================================================================
   1. silver.usp_Cargar_Cliente
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_Cliente
    @IdEjecucionMaestra INT = NULL,
    @ForzarFull         BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso    VARCHAR(120) = 'silver.usp_Cargar_Cliente';
    DECLARE @IdEjecucion      INT          = NULL;
    DECLARE @UltimoIdIngesta  BIGINT       = 0;
    DECLARE @MaxBronzeIngesta BIGINT       = 0;
    DECLARE @MaxLoteIngesta   BIGINT       = 0;
    DECLARE @Extraidos        INT          = 0;
    DECLARE @Cargados         INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Rechazados       INT          = 0;
    DECLARE @Mensaje          VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC silver.usp_Registrar_Reglas_Maestros;

        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'silver',
            @Proceso            = @NombreProceso,
            @Entidad            = 'Cliente',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        IF @ForzarFull = 0
        BEGIN
            EXEC ctl.usp_Watermark_Obtener
                @Capa              = 'silver',
                @Entidad           = 'Cliente',
                @UltimoId          = @UltimoIdIngesta OUTPUT;

            SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.Cliente;
            -- Si Bronze fue truncado y recargado desde 1, procesar desde 0
            IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
                SET @UltimoIdIngesta = 0;
        END;

        CREATE TABLE #StgCliente (
            IdIngesta       BIGINT       NOT NULL,
            IdClienteRaw    VARCHAR(30)  NULL,
            IdCliente       INT          NULL,
            IdentRaw        VARCHAR(40)  NULL,
            Identificacion  VARCHAR(20)  NULL,
            NombreRaw       VARCHAR(100) NULL,
            Nombre          VARCHAR(60)  NULL,
            ApellidoRaw     VARCHAR(100) NULL,
            Apellido        VARCHAR(60)  NULL,
            CorreoRaw       VARCHAR(150) NULL,
            Correo          VARCHAR(120) NULL,
            TelefonoRaw     VARCHAR(40)  NULL,
            Telefono        VARCHAR(20)  NULL,
            FechaNacRaw     VARCHAR(40)  NULL,
            FechaNacimiento DATE         NULL,
            FechaRegistro   DATETIME2    NULL,
            EstadoRaw       VARCHAR(10)  NULL,
            Estado          VARCHAR(2)   NULL,
            OrdenDup        INT          NOT NULL,
            CodigoRegla     VARCHAR(30)  NULL,
            MotivoRechazo   VARCHAR(500) NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdCliente AS VARCHAR(30)) AS IdClienteRaw,
                TRY_CONVERT(INT, b.IdCliente) AS IdCliente,
                CAST(b.Identificacion AS VARCHAR(40)) AS IdentRaw,
                NULLIF(LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Identificacion AS VARCHAR(40)), ''))), 20), '') AS Identificacion,
                CAST(b.Nombre AS VARCHAR(100)) AS NombreRaw,
                NULLIF(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Nombre AS VARCHAR(100)), '')), 60), '') AS Nombre,
                CAST(b.Apellido AS VARCHAR(100)) AS ApellidoRaw,
                NULLIF(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Apellido AS VARCHAR(100)), '')), 60), '') AS Apellido,
                CAST(b.Correo AS VARCHAR(150)) AS CorreoRaw,
                NULLIF(LEFT(LOWER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Correo AS VARCHAR(150)), ''))), 120), '') AS Correo,
                CAST(b.Telefono AS VARCHAR(40)) AS TelefonoRaw,
                NULLIF(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Telefono AS VARCHAR(40)), '')), 20), '') AS Telefono,
                CAST(b.FechaNacimiento AS VARCHAR(40)) AS FechaNacRaw,
                TRY_CONVERT(DATE, b.FechaNacimiento) AS FechaNacimiento,
                TRY_CONVERT(DATETIME2, b.FechaRegistro) AS FechaRegistro,
                CAST(b.Estado AS VARCHAR(10)) AS EstadoRaw,
                CASE
                    WHEN UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(10)), ''))) IN ('A', 'ACTIVO', '1')
                        THEN 'A'
                    WHEN UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(10)), ''))) IN ('I', 'INACTIVO', '0')
                        THEN 'I'
                    ELSE UPPER(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(10)), '')), 1))
                END AS Estado
            FROM bronze.Cliente AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.IdCliente IS NULL OR l.IdCliente <= 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.IdCliente ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgCliente (
            IdIngesta, IdClienteRaw, IdCliente, IdentRaw, Identificacion,
            NombreRaw, Nombre, ApellidoRaw, Apellido, CorreoRaw, Correo,
            TelefonoRaw, Telefono, FechaNacRaw, FechaNacimiento, FechaRegistro,
            EstadoRaw, Estado, OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdClienteRaw,
            n.IdCliente,
            n.IdentRaw,
            n.Identificacion,
            n.NombreRaw,
            n.Nombre,
            n.ApellidoRaw,
            n.Apellido,
            n.CorreoRaw,
            n.Correo,
            n.TelefonoRaw,
            n.Telefono,
            n.FechaNacRaw,
            n.FechaNacimiento,
            n.FechaRegistro,
            n.EstadoRaw,
            n.Estado,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdCliente IS NULL OR n.IdCliente <= 0
                        THEN 'CLI_ID_INVALIDO'
                    WHEN n.Identificacion IS NULL
                        THEN 'CLI_IDENT_VACIA'
                    WHEN n.Nombre IS NULL
                        THEN 'CLI_NOMBRE_VACIO'
                    WHEN n.Apellido IS NULL
                        THEN 'CLI_APELLIDO_VACIO'
                    WHEN n.FechaNacimiento IS NULL
                      OR YEAR(n.FechaNacimiento) < 1900
                      OR n.FechaNacimiento > CAST(SYSDATETIME() AS DATE)
                        THEN 'CLI_FNAC_INVALIDA'
                    WHEN n.Correo IS NULL AND n.Telefono IS NULL
                        THEN 'CLI_SIN_CONTACTO'
                    WHEN n.Correo IS NOT NULL
                     AND (CHARINDEX('@', n.Correo) <= 1 OR CHARINDEX('.', n.Correo, CHARINDEX('@', n.Correo)) = 0)
                        THEN 'CLI_CORREO_INVALIDO'
                    WHEN ISNULL(n.Estado, '') NOT IN ('A', 'I')
                        THEN 'CLI_ESTADO_INVALIDO'
                    WHEN n.OrdenDup > 1
                        THEN 'CLI_DUP_ID'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdCliente IS NULL OR n.IdCliente <= 0
                        THEN 'IdCliente nulo o menor o igual a cero'
                    WHEN n.Identificacion IS NULL
                        THEN 'Identificacion obligatoria nula o vacia'
                    WHEN n.Nombre IS NULL
                        THEN 'Nombre obligatorio del cliente nulo o vacio'
                    WHEN n.Apellido IS NULL
                        THEN 'Apellido obligatorio del cliente nulo o vacio'
                    WHEN n.FechaNacimiento IS NULL
                      OR YEAR(n.FechaNacimiento) < 1900
                      OR n.FechaNacimiento > CAST(SYSDATETIME() AS DATE)
                        THEN 'FechaNacimiento nula o fuera de rango valido'
                    WHEN n.Correo IS NULL AND n.Telefono IS NULL
                        THEN 'Cliente sin medio de contacto (Correo y Telefono nulos)'
                    WHEN n.Correo IS NOT NULL
                     AND (CHARINDEX('@', n.Correo) <= 1 OR CHARINDEX('.', n.Correo, CHARINDEX('@', n.Correo)) = 0)
                        THEN 'Formato de correo electronico invalido'
                    WHEN ISNULL(n.Estado, '') NOT IN ('A', 'I')
                        THEN 'Estado de cliente invalido (debe ser A o I)'
                    WHEN n.OrdenDup > 1
                        THEN 'IdCliente duplicado en lote Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos      = COUNT(*),
            @Rechazados     = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxLoteIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgCliente;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    ISNULL(NULLIF(IdClienteRaw, ''), CONCAT('IdIngesta:', IdIngesta)),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'Identificacion=', ISNULL(IdentRaw, N'NULL'),
                           N' | Nombre=', ISNULL(NombreRaw, N'NULL'),
                           N' | Apellido=', ISNULL(ApellidoRaw, N'NULL'),
                           N' | Correo=', ISNULL(CorreoRaw, N'NULL'),
                           N' | Telefono=', ISNULL(TelefonoRaw, N'NULL'),
                           N' | FechaNacimiento=', ISNULL(FechaNacRaw, N'NULL'),
                           N' | Estado=', ISNULL(EstadoRaw, N'NULL'))
                FROM #StgCliente
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.Cliente',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        IF @Extraidos > 0
        BEGIN
            MERGE silver.Cliente AS t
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
                    CAST(Estado AS CHAR(1)) AS Estado
                FROM #StgCliente
                WHERE CodigoRegla IS NULL
            ) AS s
            ON t.IdCliente = s.IdCliente
            WHEN MATCHED AND EXISTS (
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
                    t.FechaActualizacion      = SYSDATETIME(),
                    t.IdEjecucion     = @IdEjecucion
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (
                    IdCliente, Identificacion, Nombre, Apellido, Correo,
                    Telefono, FechaNacimiento, FechaRegistro, Estado,
                    FechaActualizacion, IdEjecucion
                )
                VALUES (
                    s.IdCliente, s.Identificacion, s.Nombre, s.Apellido, s.Correo,
                    s.Telefono, s.FechaNacimiento, s.FechaRegistro, s.Estado,
                    SYSDATETIME(), @IdEjecucion
                )
            OUTPUT $action INTO @Acciones (Accion);

            SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;
        END;

        IF @MaxLoteIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'Cliente',
                @UltimoId          = @MaxLoteIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver Cliente OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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
   2. silver.usp_Cargar_Cuenta
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_Cuenta
    @IdEjecucionMaestra INT = NULL,
    @ForzarFull         BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso    VARCHAR(120) = 'silver.usp_Cargar_Cuenta';
    DECLARE @IdEjecucion      INT          = NULL;
    DECLARE @UltimoIdIngesta  BIGINT       = 0;
    DECLARE @MaxBronzeIngesta BIGINT       = 0;
    DECLARE @MaxLoteIngesta   BIGINT       = 0;
    DECLARE @Extraidos        INT          = 0;
    DECLARE @Cargados         INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Rechazados       INT          = 0;
    DECLARE @Mensaje          VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC silver.usp_Registrar_Reglas_Maestros;

        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'silver',
            @Proceso            = @NombreProceso,
            @Entidad            = 'Cuenta',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        IF @ForzarFull = 0
        BEGIN
            EXEC ctl.usp_Watermark_Obtener
                @Capa              = 'silver',
                @Entidad           = 'Cuenta',
                @UltimoId          = @UltimoIdIngesta OUTPUT;

            SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.Cuenta;
            IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
                SET @UltimoIdIngesta = 0;
        END;

        CREATE TABLE #StgCuenta (
            IdIngesta      BIGINT       NOT NULL,
            IdCuentaRaw    VARCHAR(30)  NULL,
            IdCuenta       BIGINT       NULL,
            NumeroRaw      VARCHAR(40)  NULL,
            NumeroCuenta   VARCHAR(24)  NULL,
            IdClienteRaw   VARCHAR(30)  NULL,
            IdCliente      INT          NULL,
            SucursalRaw    VARCHAR(20)  NULL,
            CodigoSucursal VARCHAR(10)  NULL,
            IdMonedaRaw    VARCHAR(20)  NULL,
            IdMoneda       INT          NULL,
            TipoCuenta     VARCHAR(20)  NOT NULL,
            FechaApertRaw  VARCHAR(40)  NULL,
            FechaApertura  DATE         NULL,
            EstadoRaw      VARCHAR(10)  NULL,
            Estado         VARCHAR(2)   NULL,
            OrdenDup       INT          NOT NULL,
            CodigoRegla    VARCHAR(30)  NULL,
            MotivoRechazo  VARCHAR(500) NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdCuenta AS VARCHAR(30)) AS IdCuentaRaw,
                TRY_CONVERT(BIGINT, b.IdCuenta) AS IdCuenta,
                CAST(b.NumeroCuenta AS VARCHAR(40)) AS NumeroRaw,
                NULLIF(LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.NumeroCuenta AS VARCHAR(40)), ''))), 24), '') AS NumeroCuenta,
                CAST(b.IdCliente AS VARCHAR(30)) AS IdClienteRaw,
                TRY_CONVERT(INT, b.IdCliente) AS IdCliente,
                CAST(b.CodigoSucursal AS VARCHAR(20)) AS SucursalRaw,
                NULLIF(LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.CodigoSucursal AS VARCHAR(20)), ''))), 10), '') AS CodigoSucursal,
                CAST(b.IdMoneda AS VARCHAR(20)) AS IdMonedaRaw,
                TRY_CONVERT(INT, b.IdMoneda) AS IdMoneda,
                CASE
                    WHEN LEN(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.TipoCuenta AS VARCHAR(30)), ''))) = 0
                        THEN 'NO DEFINIDO'
                    ELSE LEFT(UPPER(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM CAST(b.TipoCuenta AS VARCHAR(30)))), 20)
                END AS TipoCuenta,
                CAST(b.FechaApertura AS VARCHAR(40)) AS FechaApertRaw,
                TRY_CONVERT(DATE, b.FechaApertura) AS FechaApertura,
                CAST(b.Estado AS VARCHAR(10)) AS EstadoRaw,
                UPPER(LEFT(TRIM(CHAR(9) + CHAR(10) + CHAR(13) + ' ' FROM ISNULL(CAST(b.Estado AS VARCHAR(10)), '')), 1)) AS Estado
            FROM bronze.Cuenta AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.IdCuenta IS NULL OR l.IdCuenta <= 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.IdCuenta ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgCuenta (
            IdIngesta, IdCuentaRaw, IdCuenta, NumeroRaw, NumeroCuenta,
            IdClienteRaw, IdCliente, SucursalRaw, CodigoSucursal,
            IdMonedaRaw, IdMoneda, TipoCuenta, FechaApertRaw, FechaApertura,
            EstadoRaw, Estado, OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdCuentaRaw,
            n.IdCuenta,
            n.NumeroRaw,
            n.NumeroCuenta,
            n.IdClienteRaw,
            n.IdCliente,
            n.SucursalRaw,
            n.CodigoSucursal,
            n.IdMonedaRaw,
            n.IdMoneda,
            n.TipoCuenta,
            n.FechaApertRaw,
            n.FechaApertura,
            n.EstadoRaw,
            n.Estado,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdCuenta IS NULL OR n.IdCuenta <= 0
                        THEN 'CTA_ID_INVALIDO'
                    WHEN n.NumeroCuenta IS NULL
                        THEN 'CTA_NUMERO_VACIO'
                    WHEN n.IdCliente IS NULL OR n.IdCliente <= 0
                        THEN 'CTA_CLIENTE_INVALIDO'
                    WHEN n.CodigoSucursal IS NULL
                        THEN 'CTA_SUCURSAL_VACIA'
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'CTA_MONEDA_INVALIDA'
                    WHEN n.FechaApertura IS NULL
                        THEN 'CTA_FAPERTURA_NULA'
                    WHEN ISNULL(n.Estado, '') NOT IN ('A', 'I', 'C')
                        THEN 'CTA_ESTADO_INVALIDO'
                    WHEN n.OrdenDup > 1
                        THEN 'CTA_DUP_ID'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdCuenta IS NULL OR n.IdCuenta <= 0
                        THEN 'IdCuenta nulo o menor o igual a cero'
                    WHEN n.NumeroCuenta IS NULL
                        THEN 'NumeroCuenta nulo o vacio'
                    WHEN n.IdCliente IS NULL OR n.IdCliente <= 0
                        THEN 'IdCliente nulo o menor o igual a cero en cuenta'
                    WHEN n.CodigoSucursal IS NULL
                        THEN 'CodigoSucursal nulo o vacio'
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'IdMoneda nulo o invalido'
                    WHEN n.FechaApertura IS NULL
                        THEN 'FechaApertura nula'
                    WHEN ISNULL(n.Estado, '') NOT IN ('A', 'I', 'C')
                        THEN 'Estado de cuenta invalido (debe ser A, I o C)'
                    WHEN n.OrdenDup > 1
                        THEN 'IdCuenta duplicado en lote Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos      = COUNT(*),
            @Rechazados     = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxLoteIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgCuenta;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    ISNULL(NULLIF(IdCuentaRaw, ''), CONCAT('IdIngesta:', IdIngesta)),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'NumeroCuenta=', ISNULL(NumeroRaw, N'NULL'),
                           N' | IdCliente=', ISNULL(IdClienteRaw, N'NULL'),
                           N' | Sucursal=', ISNULL(SucursalRaw, N'NULL'),
                           N' | IdMoneda=', ISNULL(IdMonedaRaw, N'NULL'),
                           N' | Estado=', ISNULL(EstadoRaw, N'NULL'))
                FROM #StgCuenta
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.Cuenta',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        IF @Extraidos > 0
        BEGIN
            MERGE silver.Cuenta AS t
            USING (
                SELECT
                    IdCuenta,
                    NumeroCuenta,
                    IdCliente,
                    CodigoSucursal,
                    IdMoneda,
                    TipoCuenta,
                    FechaApertura,
                    CAST(Estado AS CHAR(1)) AS Estado
                FROM #StgCuenta
                WHERE CodigoRegla IS NULL
            ) AS s
            ON t.IdCuenta = s.IdCuenta
            WHEN MATCHED AND EXISTS (
                SELECT t.NumeroCuenta, t.IdCliente, t.CodigoSucursal, t.IdMoneda, t.TipoCuenta, t.FechaApertura, t.Estado
                EXCEPT
                SELECT s.NumeroCuenta, s.IdCliente, s.CodigoSucursal, s.IdMoneda, s.TipoCuenta, s.FechaApertura, s.Estado
            ) THEN
                UPDATE SET
                    t.NumeroCuenta   = s.NumeroCuenta,
                    t.IdCliente      = s.IdCliente,
                    t.CodigoSucursal = s.CodigoSucursal,
                    t.IdMoneda       = s.IdMoneda,
                    t.TipoCuenta     = s.TipoCuenta,
                    t.FechaApertura  = s.FechaApertura,
                    t.Estado         = s.Estado,
                    t.FechaActualizacion     = SYSDATETIME(),
                    t.IdEjecucion    = @IdEjecucion
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (
                    IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal,
                    IdMoneda, TipoCuenta, FechaApertura, Estado,
                    FechaActualizacion, IdEjecucion
                )
                VALUES (
                    s.IdCuenta, s.NumeroCuenta, s.IdCliente, s.CodigoSucursal,
                    s.IdMoneda, s.TipoCuenta, s.FechaApertura, s.Estado,
                    SYSDATETIME(), @IdEjecucion
                )
            OUTPUT $action INTO @Acciones (Accion);

            SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;
        END;

        IF @MaxLoteIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'Cuenta',
                @UltimoId          = @MaxLoteIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver Cuenta OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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
   3. silver.usp_Cargar_SaldoInicialCuenta
   ========================================================================= */
CREATE OR ALTER PROCEDURE silver.usp_Cargar_SaldoInicialCuenta
    @IdEjecucionMaestra INT = NULL,
    @ForzarFull         BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NombreProceso    VARCHAR(120) = 'silver.usp_Cargar_SaldoInicialCuenta';
    DECLARE @IdEjecucion      INT          = NULL;
    DECLARE @UltimoIdIngesta  BIGINT       = 0;
    DECLARE @MaxBronzeIngesta BIGINT       = 0;
    DECLARE @MaxLoteIngesta   BIGINT       = 0;
    DECLARE @Extraidos        INT          = 0;
    DECLARE @Cargados         INT          = 0;
    DECLARE @Insertados       INT          = 0;
    DECLARE @Actualizados     INT          = 0;
    DECLARE @Acciones         TABLE (Accion NVARCHAR(10));
    DECLARE @Rechazados       INT          = 0;
    DECLARE @Mensaje          VARCHAR(500) = NULL;

    BEGIN TRY
        EXEC silver.usp_Registrar_Reglas_Maestros;

        EXEC ctl.usp_Auditoria_Inicio
            @Capa               = 'silver',
            @Proceso            = @NombreProceso,
            @Entidad            = 'SaldoInicialCuenta',
            @IdEjecucionMaestra = @IdEjecucionMaestra,
            @IdEjecucion        = @IdEjecucion OUTPUT;

        IF @ForzarFull = 0
        BEGIN
            EXEC ctl.usp_Watermark_Obtener
                @Capa              = 'silver',
                @Entidad           = 'SaldoInicialCuenta',
                @UltimoId          = @UltimoIdIngesta OUTPUT;

            SELECT @MaxBronzeIngesta = ISNULL(MAX(IdIngesta), 0) FROM bronze.SaldoInicialCuenta;
            IF @MaxBronzeIngesta > 0 AND @MaxBronzeIngesta < @UltimoIdIngesta
                SET @UltimoIdIngesta = 0;
        END;

        CREATE TABLE #StgSaldoInicial (
            IdIngesta          BIGINT         NOT NULL,
            IdSaldoRaw         VARCHAR(30)    NULL,
            IdSaldoInicial     BIGINT         NULL,
            IdCuentaRaw        VARCHAR(30)    NULL,
            IdCuenta           BIGINT         NULL,
            FechaSaldoRaw      VARCHAR(40)    NULL,
            FechaSaldoInicial  DATE           NULL,
            SaldoRaw           VARCHAR(40)    NULL,
            SaldoInicial       DECIMAL(18,2)  NULL,
            IdMonedaRaw        VARCHAR(20)    NULL,
            IdMoneda           INT            NULL,
            OrdenDup           INT            NOT NULL,
            CodigoRegla        VARCHAR(30)    NULL,
            MotivoRechazo      VARCHAR(500)   NULL
        );

        WITH Limpio AS (
            SELECT
                b.IdIngesta,
                CAST(b.IdSaldoInicial AS VARCHAR(30)) AS IdSaldoRaw,
                TRY_CONVERT(BIGINT, b.IdSaldoInicial) AS IdSaldoInicial,
                CAST(b.IdCuenta AS VARCHAR(30)) AS IdCuentaRaw,
                TRY_CONVERT(BIGINT, b.IdCuenta) AS IdCuenta,
                CAST(b.FechaSaldoInicial AS VARCHAR(40)) AS FechaSaldoRaw,
                TRY_CONVERT(DATE, b.FechaSaldoInicial) AS FechaSaldoInicial,
                CAST(b.SaldoInicial AS VARCHAR(40)) AS SaldoRaw,
                TRY_CONVERT(DECIMAL(18,2), b.SaldoInicial) AS SaldoInicial,
                CAST(b.IdMoneda AS VARCHAR(20)) AS IdMonedaRaw,
                TRY_CONVERT(INT, b.IdMoneda) AS IdMoneda
            FROM bronze.SaldoInicialCuenta AS b
            WHERE b.IdIngesta > @UltimoIdIngesta
        ),
        Numerado AS (
            SELECT
                l.*,
                CASE
                    WHEN l.IdSaldoInicial IS NULL OR l.IdSaldoInicial <= 0 THEN 1
                    ELSE ROW_NUMBER() OVER (PARTITION BY l.IdSaldoInicial ORDER BY l.IdIngesta DESC)
                END AS OrdenDup
            FROM Limpio AS l
        )
        INSERT INTO #StgSaldoInicial (
            IdIngesta, IdSaldoRaw, IdSaldoInicial, IdCuentaRaw, IdCuenta,
            FechaSaldoRaw, FechaSaldoInicial, SaldoRaw, SaldoInicial,
            IdMonedaRaw, IdMoneda, OrdenDup, CodigoRegla, MotivoRechazo
        )
        SELECT
            n.IdIngesta,
            n.IdSaldoRaw,
            n.IdSaldoInicial,
            n.IdCuentaRaw,
            n.IdCuenta,
            n.FechaSaldoRaw,
            n.FechaSaldoInicial,
            n.SaldoRaw,
            n.SaldoInicial,
            n.IdMonedaRaw,
            n.IdMoneda,
            n.OrdenDup,
            v.CodigoRegla,
            v.MotivoRechazo
        FROM Numerado AS n
        CROSS APPLY (
            SELECT
                CASE
                    WHEN n.IdSaldoInicial IS NULL OR n.IdSaldoInicial <= 0
                        THEN 'SAL_ID_INVALIDO'
                    WHEN n.IdCuenta IS NULL OR n.IdCuenta <= 0
                        THEN 'SAL_CUENTA_INVALIDA'
                    WHEN n.FechaSaldoInicial IS NULL
                        THEN 'SAL_FECHA_NULA'
                    WHEN n.SaldoInicial IS NULL OR n.SaldoInicial < 0
                        THEN 'SAL_MONTO_NEGATIVO'
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'SAL_MONEDA_INVALIDA'
                    WHEN n.OrdenDup > 1
                        THEN 'SAL_DUP_ID'
                    ELSE NULL
                END AS CodigoRegla,
                CASE
                    WHEN n.IdSaldoInicial IS NULL OR n.IdSaldoInicial <= 0
                        THEN 'IdSaldoInicial nulo o invalido'
                    WHEN n.IdCuenta IS NULL OR n.IdCuenta <= 0
                        THEN 'IdCuenta nulo o invalido en saldo inicial'
                    WHEN n.FechaSaldoInicial IS NULL
                        THEN 'FechaSaldoInicial nula'
                    WHEN n.SaldoInicial IS NULL OR n.SaldoInicial < 0
                        THEN 'SaldoInicial nulo o negativo'
                    WHEN n.IdMoneda IS NULL OR n.IdMoneda <= 0
                        THEN 'IdMoneda nulo o invalido en saldo inicial'
                    WHEN n.OrdenDup > 1
                        THEN 'IdSaldoInicial duplicado en lote Bronze (se conserva el mas reciente)'
                    ELSE NULL
                END AS MotivoRechazo
        ) AS v;

        SELECT
            @Extraidos      = COUNT(*),
            @Rechazados     = ISNULL(SUM(CASE WHEN CodigoRegla IS NOT NULL THEN 1 ELSE 0 END), 0),
            @MaxLoteIngesta = ISNULL(MAX(IdIngesta), 0)
        FROM #StgSaldoInicial;

        BEGIN TRAN;

        IF @Rechazados > 0
        BEGIN
            DECLARE @Llave VARCHAR(100), @Regla VARCHAR(30), @Motivo VARCHAR(500), @Dato NVARCHAR(MAX);
            DECLARE cur_err CURSOR LOCAL FAST_FORWARD FOR
                SELECT
                    ISNULL(NULLIF(IdSaldoRaw, ''), CONCAT('IdIngesta:', IdIngesta)),
                    CodigoRegla,
                    MotivoRechazo,
                    CONCAT(N'IdCuenta=', ISNULL(IdCuentaRaw, N'NULL'),
                           N' | FechaSaldoInicial=', ISNULL(FechaSaldoRaw, N'NULL'),
                           N' | SaldoInicial=', ISNULL(SaldoRaw, N'NULL'),
                           N' | IdMoneda=', ISNULL(IdMonedaRaw, N'NULL'))
                FROM #StgSaldoInicial
                WHERE CodigoRegla IS NOT NULL;

            OPEN cur_err;
            FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                EXEC ctl.usp_Error_Registrar
                    @IdEjecucion   = @IdEjecucion,
                    @Capa          = 'silver',
                    @Proceso       = @NombreProceso,
                    @TablaOrigen   = 'bronze.SaldoInicialCuenta',
                    @LlaveRegistro = @Llave,
                    @CodigoRegla   = @Regla,
                    @Motivo        = @Motivo,
                    @DatoOriginal  = @Dato;

                FETCH NEXT FROM cur_err INTO @Llave, @Regla, @Motivo, @Dato;
            END;
            CLOSE cur_err;
            DEALLOCATE cur_err;
        END;

        IF @Extraidos > 0
        BEGIN
            MERGE silver.SaldoInicialCuenta AS t
            USING (
                SELECT
                    IdSaldoInicial,
                    IdCuenta,
                    FechaSaldoInicial,
                    SaldoInicial,
                    IdMoneda
                FROM #StgSaldoInicial
                WHERE CodigoRegla IS NULL
            ) AS s
            ON t.IdSaldoInicial = s.IdSaldoInicial
            WHEN MATCHED AND EXISTS (
                SELECT t.IdCuenta, t.FechaSaldoInicial, t.SaldoInicial, t.IdMoneda
                EXCEPT
                SELECT s.IdCuenta, s.FechaSaldoInicial, s.SaldoInicial, s.IdMoneda
            ) THEN
                UPDATE SET
                    t.IdCuenta          = s.IdCuenta,
                    t.FechaSaldoInicial = s.FechaSaldoInicial,
                    t.SaldoInicial      = s.SaldoInicial,
                    t.IdMoneda          = s.IdMoneda,
                    t.FechaActualizacion        = SYSDATETIME(),
                    t.IdEjecucion       = @IdEjecucion
            WHEN NOT MATCHED BY TARGET THEN
                INSERT (
                    IdSaldoInicial, IdCuenta, FechaSaldoInicial,
                    SaldoInicial, IdMoneda, FechaActualizacion, IdEjecucion
                )
                VALUES (
                    s.IdSaldoInicial, s.IdCuenta, s.FechaSaldoInicial,
                    s.SaldoInicial, s.IdMoneda, SYSDATETIME(), @IdEjecucion
                )
            OUTPUT $action INTO @Acciones (Accion);

            SELECT @Insertados   = ISNULL(SUM(CASE WHEN Accion = N'INSERT' THEN 1 ELSE 0 END), 0),
               @Actualizados = ISNULL(SUM(CASE WHEN Accion = N'UPDATE' THEN 1 ELSE 0 END), 0)
        FROM @Acciones;
        SET @Cargados = @Insertados + @Actualizados;
        END;

        IF @MaxLoteIngesta > @UltimoIdIngesta
        BEGIN
            EXEC ctl.usp_Watermark_Actualizar
                @Capa              = 'silver',
                @Entidad           = 'SaldoInicialCuenta',
                @UltimoId          = @MaxLoteIngesta,
                @IdEjecucion       = @IdEjecucion;
        END;

        COMMIT TRAN;

        SET @Mensaje = CONCAT('Silver SaldoInicialCuenta OK: ', @Extraidos, ' leidos, ', @Cargados, ' aplicados, ', @Rechazados, ' rechazados.');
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
