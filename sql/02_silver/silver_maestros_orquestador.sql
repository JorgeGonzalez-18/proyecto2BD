/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/02_silver/silver_maestros_orquestador.sql

   Proposito:
     Orquestador de la capa Silver para todos los Maestros y Catalogos
     de la Parte 3, listo para ser invocado de forma independiente o desde
     el orquestador maestro (Parte 5).
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

CREATE OR ALTER PROCEDURE silver.usp_Cargar_Maestros_Silver
    @IdEjecucionMaestra INT = NULL,
    @IncluirTipoCambio  BIT = 1,
    @ForzarFull         BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- 0. Registrar catalogo de reglas de validacion de Parte 3
    EXEC silver.usp_Registrar_Reglas_Maestros;

    -- 1. Catalogos independientes
    EXEC silver.usp_Cargar_Moneda          @IdEjecucionMaestra = @IdEjecucionMaestra;
    EXEC silver.usp_Cargar_Sucursal        @IdEjecucionMaestra = @IdEjecucionMaestra;
    EXEC silver.usp_Cargar_TipoTransaccion @IdEjecucionMaestra = @IdEjecucionMaestra;

    -- 2. Catalogo de Tipos de Cambio (opcional por parametro, activo por defecto)
    IF @IncluirTipoCambio = 1 AND OBJECT_ID(N'silver.TipoCambio', N'U') IS NOT NULL
    BEGIN
        EXEC silver.usp_Cargar_TipoCambio @IdEjecucionMaestra = @IdEjecucionMaestra;
    END;

    -- 3. Maestros operacionales en orden jerarquico (Cliente -> Cuenta -> SaldoInicialCuenta)
    EXEC silver.usp_Cargar_Cliente
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @ForzarFull         = @ForzarFull;

    EXEC silver.usp_Cargar_Cuenta
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @ForzarFull         = @ForzarFull;

    EXEC silver.usp_Cargar_SaldoInicialCuenta
        @IdEjecucionMaestra = @IdEjecucionMaestra,
        @ForzarFull         = @ForzarFull;
END;
GO
