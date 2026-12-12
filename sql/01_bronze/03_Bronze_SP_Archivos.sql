/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 2 (Douglas Ordonez) - 03_Bronze_SP_Archivos.sql
   Ingesta de archivos externos hacia la capa bronze:
     - bronze.usp_Cargar_TipoCambio  (02_TipoCambio.csv via BULK INSERT)
     - bronze.usp_Cargar_Sucursales  (03_Sucursales.xlsx via OPENROWSET
                                      o 03_Sucursales.csv via BULK INSERT)
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* =====================================================================
   1. Cargar 02_TipoCambio.csv -> bronze.TipoCambio_Archivo -> bronze.TipoCambio
   ===================================================================== */
CREATE OR ALTER PROCEDURE bronze.usp_Cargar_TipoCambio
    @RutaArchivo        nvarchar(500),
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion  int;
    DECLARE @Filas        int = 0;
    DECLARE @RutaSegura   nvarchar(1000);
    DECLARE @SqlBulk      nvarchar(max);

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Cargar_TipoCambio',
        @Entidad            = 'bronze.TipoCambio',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        IF @RutaArchivo IS NULL OR LTRIM(RTRIM(@RutaArchivo)) = N''
            THROW 51001, N'Debe indicar la ruta del archivo 02_TipoCambio.csv.', 1;

        SET @RutaSegura = REPLACE(@RutaArchivo, N'''', N'''''');

        -- 1. Vaciar tabla de aterrizaje y cargar el CSV con BULK INSERT
        TRUNCATE TABLE bronze.TipoCambio_Archivo;

        SET @SqlBulk = N'
            BULK INSERT bronze.TipoCambio_Archivo
            FROM N''' + @RutaSegura + N'''
            WITH (
                FIRSTROW        = 2,
                FIELDTERMINATOR = '';'',
                ROWTERMINATOR   = ''\n'',
                CODEPAGE        = ''65001'',
                TABLOCK
            );';
        EXEC sys.sp_executesql @SqlBulk;

        -- 2. Copiar de aterrizaje a bronze.TipoCambio agregando metadatos
        BEGIN TRAN;

        INSERT INTO bronze.TipoCambio
            (FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia, IdEjecucion)
        SELECT
            FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia, @IdEjecucion
        FROM bronze.TipoCambio_Archivo;

        SET @Filas = @@ROWCOUNT;

        COMMIT TRAN;

        -- 3. Cerrar auditoria como Exitoso
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Extraidos   = @Filas,
            @Insertados  = @Filas,
            @Estado      = 'Exitoso',
            @Mensaje     = N'Carga de 02_TipoCambio.csv completada correctamente.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO

/* =====================================================================
   2. Cargar 03_Sucursales (.xlsx o .csv) -> bronze.Sucursal_Archivo -> bronze.Sucursal
   ===================================================================== */
CREATE OR ALTER PROCEDURE bronze.usp_Cargar_Sucursales
    @RutaArchivo        nvarchar(500),
    @DelimitadorCSV     char(1) = ';',
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion  int;
    DECLARE @Filas        int = 0;
    DECLARE @RutaSegura   nvarchar(1000);
    DECLARE @SqlCarga     nvarchar(max);

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Cargar_Sucursales',
        @Entidad            = 'bronze.Sucursal',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        IF @RutaArchivo IS NULL OR LTRIM(RTRIM(@RutaArchivo)) = N''
            THROW 51002, N'Debe indicar la ruta del archivo 03_Sucursales (.xlsx o .csv).', 1;

        SET @RutaSegura = REPLACE(@RutaArchivo, N'''', N'''''');

        -- 1. Vaciar tabla de aterrizaje
        TRUNCATE TABLE bronze.Sucursal_Archivo;

        -- 2. Si es CSV usa BULK INSERT; si es XLSX usa OPENROWSET (ACE)
        IF LOWER(RIGHT(LTRIM(RTRIM(@RutaArchivo)), 4)) = N'.csv'
        BEGIN
            SET @SqlCarga = N'
                BULK INSERT bronze.Sucursal_Archivo
                FROM N''' + @RutaSegura + N'''
                WITH (
                    FIRSTROW        = 2,
                    FIELDTERMINATOR = ''' + @DelimitadorCSV + N''',
                    ROWTERMINATOR   = ''\n'',
                    CODEPAGE        = ''65001'',
                    TABLOCK
                );';
        END
        ELSE
        BEGIN
            SET @SqlCarga = N'
                INSERT INTO bronze.Sucursal_Archivo
                    (IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado)
                SELECT
                    CAST(IdSucursal     AS varchar(20)),
                    CAST(CodigoSucursal AS varchar(20)),
                    CAST(Nombre         AS varchar(150)),
                    CAST(Provincia      AS varchar(100)),
                    CAST(Canton         AS varchar(100)),
                    CAST(Estado         AS varchar(10))
                FROM OPENROWSET(
                    ''Microsoft.ACE.OLEDB.12.0'',
                    ''Excel 12.0;HDR=YES;IMEX=1;Database=' + @RutaSegura + N''',
                    ''SELECT * FROM [Sucursales$]''
                );';
        END;

        EXEC sys.sp_executesql @SqlCarga;

        -- 3. Copiar de aterrizaje a bronze.Sucursal agregando metadatos
        BEGIN TRAN;

        INSERT INTO bronze.Sucursal
            (IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado, IdEjecucion)
        SELECT
            IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado, @IdEjecucion
        FROM bronze.Sucursal_Archivo;

        SET @Filas = @@ROWCOUNT;

        COMMIT TRAN;

        -- 4. Cerrar auditoria como Exitoso
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Extraidos   = @Filas,
            @Insertados  = @Filas,
            @Estado      = 'Exitoso',
            @Mensaje     = N'Carga de 03_Sucursales completada correctamente.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO