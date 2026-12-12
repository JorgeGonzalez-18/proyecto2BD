/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 2 (Douglas Ordonez) - 02_Bronze_SP_Maestros.sql
   Ingesta snapshot de tablas maestras desde BFN_Operacional hacia bronze:
     - bronze.Moneda
     - bronze.TipoTransaccion
     - bronze.Cliente
     - bronze.Cuenta
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE bronze.usp_Cargar_Maestros
    @IdEjecucionMaestra int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion int;
    DECLARE @TotalFilas  int = 0;

    -- 1. Abrir registro de auditoria en ctl.Auditoria
    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Cargar_Maestros',
        @Entidad            = 'bronze.Maestros',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        BEGIN TRAN;

        -- 2a. Cargar bronze.Moneda
        INSERT INTO bronze.Moneda
            (IdMoneda, CodigoISO, Nombre, EsBase, IdEjecucion)
        SELECT
            IdMoneda, CodigoISO, Nombre, EsBase, @IdEjecucion
        FROM BFN_Operacional.dbo.Moneda;
        SET @TotalFilas = @TotalFilas + @@ROWCOUNT;

        -- 2b. Cargar bronze.TipoTransaccion
        INSERT INTO bronze.TipoTransaccion
            (IdTipoTransaccion, Codigo, Nombre, RequiereDestino,
             NaturalezaOrigen, NaturalezaDestino, IdEjecucion)
        SELECT
            IdTipoTransaccion, Codigo, Nombre, RequiereDestino,
            NaturalezaOrigen, NaturalezaDestino, @IdEjecucion
        FROM BFN_Operacional.dbo.TipoTransaccion;
        SET @TotalFilas = @TotalFilas + @@ROWCOUNT;

        -- 2c. Cargar bronze.Cliente
        INSERT INTO bronze.Cliente
            (IdCliente, Identificacion, Nombre, Apellido, Correo,
             Telefono, FechaNacimiento, FechaRegistro, Estado, IdEjecucion)
        SELECT
            IdCliente, Identificacion, Nombre, Apellido, Correo,
            Telefono, FechaNacimiento, FechaRegistro, Estado, @IdEjecucion
        FROM BFN_Operacional.dbo.Cliente;
        SET @TotalFilas = @TotalFilas + @@ROWCOUNT;

        -- 2d. Cargar bronze.Cuenta
        INSERT INTO bronze.Cuenta
            (IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal,
             IdMoneda, TipoCuenta, FechaApertura, Estado, IdEjecucion)
        SELECT
            IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal,
            IdMoneda, TipoCuenta, FechaApertura, Estado, @IdEjecucion
        FROM BFN_Operacional.dbo.Cuenta;
        SET @TotalFilas = @TotalFilas + @@ROWCOUNT;

        COMMIT TRAN;

        -- 3. Cerrar auditoria como Exitoso
        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Extraidos   = @TotalFilas,
            @Insertados  = @TotalFilas,
            @Estado      = 'Exitoso',
            @Mensaje     = N'Carga snapshot de maestros completada correctamente.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;

        -- 4. Registrar el error en ctl.Auditoria y relanzar
        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO