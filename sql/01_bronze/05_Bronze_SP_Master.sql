/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 2 (Douglas Ordonez) - 05_Bronze_SP_Master.sql
   Orquestador maestro de la capa Bronze.
   Ejecuta en orden toda la ingesta hacia bronze.*:
     1. Maestros (Moneda, TipoTransaccion, Cliente, Cuenta)
     2. Archivo 02_TipoCambio.csv
     3. Archivo 03_Sucursales (.xlsx o .csv)
     4. Incremental SaldoInicialCuenta
     5. Incremental Transaccion
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE bronze.usp_Master_Bronze
    @RutaTipoCambio        nvarchar(500) = NULL,
    @RutaSucursales        nvarchar(500) = NULL,
    @DelimitadorSucursales char(1) = NULL,
    @IdEjecucionMaestra    int     = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @IdEjecucion int;

    EXEC ctl.usp_Auditoria_Inicio
        @Capa               = 'bronze',
        @Proceso            = 'bronze.usp_Master_Bronze',
        @Entidad            = 'bronze.*',
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IdEjecucion        = @IdEjecucion OUTPUT;

    BEGIN TRY
        -- 1. Maestros desde BFN_Operacional
        EXEC bronze.usp_Cargar_Maestros
            @IdEjecucionMaestra = @IdEjecucionMaestra;

        -- 2. Archivo 02_TipoCambio.csv
        EXEC bronze.usp_Cargar_TipoCambio
            @RutaArchivo        = @RutaTipoCambio,
            @IdEjecucionMaestra = @IdEjecucionMaestra;

        -- 3. Archivo 03_Sucursales (.xlsx o .csv)
        EXEC bronze.usp_Cargar_Sucursales
            @RutaArchivo        = @RutaSucursales,
            @DelimitadorCSV     = @DelimitadorSucursales,
            @IdEjecucionMaestra = @IdEjecucionMaestra;

        -- 4. Incremental SaldoInicialCuenta
        EXEC bronze.usp_Cargar_SaldoInicial
            @IdEjecucionMaestra = @IdEjecucionMaestra;

        -- 5. Incremental Transaccion
        EXEC bronze.usp_Cargar_Transaccion
            @IdEjecucionMaestra = @IdEjecucionMaestra;

        EXEC ctl.usp_Auditoria_Fin
            @IdEjecucion = @IdEjecucion,
            @Estado      = 'Exitoso',
            @Mensaje     = N'Orquestacion completa de capa Bronze finalizada correctamente.';
    END TRY
    BEGIN CATCH
        EXEC ctl.usp_Auditoria_Error @IdEjecucion = @IdEjecucion;
        THROW;
    END CATCH
END;
GO