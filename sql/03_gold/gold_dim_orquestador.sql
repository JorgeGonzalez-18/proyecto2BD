/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/03_gold/gold_dim_orquestador.sql

   Proposito:
     1. gold.usp_Cargar_Dimensiones_Gold:
        Ejecuta la carga idempotente (MERGE) de las 7 dimensiones Gold en
        estricto orden de integridad referencial:
          DimFecha -> DimMoneda -> DimSucursal -> DimTipoTransaccion
          -> DimCliente -> DimCuenta -> DimSaldoCuenta.

     2. gold.usp_Ejecutar_Parte3_Silver_Dimensiones:
        Punto de entrada vertical de la Parte 3 (Silver Maestros/Catalogos
        seguido de las 7 Dimensiones Gold) para pruebas independientes o
        integracion directa desde el orquestador maestro (Parte 5).
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

/* =========================================================================
   1. Orquestador de las 7 Dimensiones Gold
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Cargar_Dimensiones_Gold
    @IdEjecucionMaestra INT  = NULL,
    @FechaInicio        DATE = '2020-01-01',
    @FechaFin           DATE = '2027-12-31'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- 1. Dimensiones sin dependencias foraneas
    EXEC gold.usp_Cargar_DimFecha
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @FechaInicio        = @FechaInicio,
        @FechaFin           = @FechaFin;

    EXEC gold.usp_Cargar_DimMoneda
        @IdEjecucionMaestra = @IdEjecucionMaestra;

    EXEC gold.usp_Cargar_DimSucursal
        @IdEjecucionMaestra = @IdEjecucionMaestra;

    EXEC gold.usp_Cargar_DimTipoTransaccion
        @IdEjecucionMaestra = @IdEjecucionMaestra;

    EXEC gold.usp_Cargar_DimCliente
        @IdEjecucionMaestra = @IdEjecucionMaestra;

    -- 2. Dimensiones dependientes (resuelven llaves sustitutas con fallback a -1)
    EXEC gold.usp_Cargar_DimCuenta
        @IdEjecucionMaestra = @IdEjecucionMaestra;

    EXEC gold.usp_Cargar_DimSaldoCuenta
        @IdEjecucionMaestra = @IdEjecucionMaestra;
END;
GO

/* =========================================================================
   2. Punto de entrada integral Parte 3 (Silver Maestros -> Gold Dimensiones)
   ========================================================================= */
CREATE OR ALTER PROCEDURE gold.usp_Ejecutar_Parte3_Silver_Dimensiones
    @IdEjecucionMaestra INT  = NULL,
    @IncluirTipoCambio  BIT  = 1,
    @ForzarFullSilver   BIT  = 0,
    @FechaInicio        DATE = '2020-01-01',
    @FechaFin           DATE = '2027-12-31'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    EXEC silver.usp_Cargar_Maestros_Silver
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @IncluirTipoCambio  = @IncluirTipoCambio,
        @ForzarFull         = @ForzarFullSilver;

    EXEC gold.usp_Cargar_Dimensiones_Gold
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @FechaInicio        = @FechaInicio,
        @FechaFin           = @FechaFin;
END;
GO
